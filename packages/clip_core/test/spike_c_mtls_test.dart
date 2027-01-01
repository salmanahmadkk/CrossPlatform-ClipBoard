// Spike C: can Dart's TLS stack do mutual TLS with self-signed device
// certificates and key pinning, on every OS we ship to?
//
// Hard requirements are normal `expect`s. Behaviour that may differ between
// operating systems is recorded and printed as `SPIKE-C <os> <probe>=<result>`
// lines at the end, so runs on macOS, Windows and Linux can be compared.
@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:clip_core/clip_core.dart';
import 'package:test/test.dart';

final _observed = <String, String>{};

/// What happened when a client tried to talk to the test server.
enum Outcome {
  /// TLS succeeded and the server identified the client as a paired device.
  acceptedAsPaired,

  /// TLS succeeded but the app layer refused (unknown or missing certificate).
  refusedByApp,

  /// The TLS handshake failed.
  rejectedByTls,

  /// The TLS library refused to load the certificate at all.
  certificateUnusable,
}

void main() {
  late DeviceIdentity server;
  late DeviceIdentity pairedClient;
  late DeviceIdentity stranger;

  setUpAll(() {
    server = DeviceIdentity.generate(name: 'server');
    pairedClient = DeviceIdentity.generate(name: 'paired client');
    stranger = DeviceIdentity.generate(name: 'stranger');
  });

  tearDownAll(() {
    for (final entry in _observed.entries) {
      // Printed on purpose: this is the spike's result log.
      print('SPIKE-C ${Platform.operatingSystem} ${entry.key}=${entry.value}');
    }
  });

  /// Starts a server that answers 200 + the client's device ID for paired
  /// clients, and 403 for anyone else (unknown or no certificate).
  Future<HttpServer> startServer(
    SecurityContext context,
    Set<String> pairedIds,
  ) async {
    final http = await HttpServer.bindSecure(
      InternetAddress.loopbackIPv4,
      0,
      context,
      requestClientCertificate: true,
    );
    http.listen((request) async {
      final id = clientDeviceId(request);
      final paired = id != null && pairedIds.contains(id);
      request.response
        ..statusCode = paired ? HttpStatus.ok : HttpStatus.forbidden
        ..write(id ?? 'no-certificate');
      await request.response.close();
    });
    return http;
  }

  Future<Outcome> call(HttpServer http, HttpClient client) async {
    try {
      final request = await client.getUrl(
        Uri.parse('https://127.0.0.1:${http.port}/v1/info'),
      );
      final response = await request.close();
      final body = await response.transform(utf8.decoder).join();
      if (response.statusCode == HttpStatus.ok) {
        expect(body, matches(RegExp(r'^[0-9a-f]{64}$')));
        return Outcome.acceptedAsPaired;
      }
      return Outcome.refusedByApp;
    } on IOException {
      return Outcome.rejectedByTls;
    } finally {
      client.close(force: true);
    }
  }

  HttpClient clientFor(DeviceIdentity me, {String? expectServer}) =>
      pinnedHttpClient(me, serverDeviceId: expectServer ?? server.deviceId);

  test('a paired client is accepted and identified by its key', () async {
    final http = await startServer(
      serverSecurityContext(
        server,
        trustedPeerCertificates: [pairedClient.certificatePem],
      ),
      {pairedClient.deviceId},
    );
    addTearDown(() => http.close(force: true));

    expect(await call(http, clientFor(pairedClient)), Outcome.acceptedAsPaired);
  });

  test(
    'a stranger with its own self-signed certificate never gets in',
    () async {
      final http = await startServer(
        serverSecurityContext(
          server,
          trustedPeerCertificates: [pairedClient.certificatePem],
        ),
        {pairedClient.deviceId},
      );
      addTearDown(() => http.close(force: true));

      final outcome = await call(http, clientFor(stranger));
      _observed['untrusted_client_cert'] = outcome.name;
      expect(outcome, isNot(Outcome.acceptedAsPaired));
    },
  );

  test('a client without a certificate never gets in', () async {
    final http = await startServer(
      serverSecurityContext(
        server,
        trustedPeerCertificates: [pairedClient.certificatePem],
      ),
      {pairedClient.deviceId},
    );
    addTearDown(() => http.close(force: true));

    final noCertificate =
        HttpClient(context: SecurityContext(withTrustedRoots: false))
          ..badCertificateCallback = (certificate, host, port) =>
              deviceIdFromCertificateDer(certificate.der) == server.deviceId;
    final outcome = await call(http, noCertificate);
    _observed['client_without_cert'] = outcome.name;
    expect(outcome, isNot(Outcome.acceptedAsPaired));
  });

  test(
    'the client refuses a server whose key does not match the pin',
    () async {
      final http = await startServer(
        serverSecurityContext(
          stranger, // A different device answers at the expected address.
          trustedPeerCertificates: [pairedClient.certificatePem],
        ),
        {pairedClient.deviceId},
      );
      addTearDown(() => http.close(force: true));

      expect(await call(http, clientFor(pairedClient)), Outcome.rejectedByTls);
    },
  );

  test('probe: trusting a new peer while the server is running', () async {
    final context = serverSecurityContext(server); // Trusts nobody yet.
    final paired = <String>{};
    final http = await startServer(context, paired);
    addTearDown(() => http.close(force: true));

    // Pairing completes: trust the new peer without restarting the server.
    context.setTrustedCertificatesBytes(
      utf8.encode(pairedClient.certificatePem),
    );
    paired.add(pairedClient.deviceId);

    final outcome = await call(http, clientFor(pairedClient));
    _observed['trust_added_after_bind'] = outcome.name;
  });

  for (final profile in [
    CertificateProfile.standard,
    CertificateProfile.longLived,
    CertificateProfile.withUsages,
  ]) {
    test('probe: client certificate profile ${profile.name}', () async {
      final client = DeviceIdentity.generate(name: 'client', profile: profile);
      Outcome outcome;
      try {
        final http = await startServer(
          serverSecurityContext(
            server,
            trustedPeerCertificates: [client.certificatePem],
          ),
          {client.deviceId},
        );
        addTearDown(() => http.close(force: true));
        outcome = await call(http, clientFor(client));
      } on TlsException {
        outcome = Outcome.certificateUnusable;
      }
      _observed['profile_${profile.name}'] = outcome.name;
      if (profile == CertificateProfile.standard) {
        expect(outcome, Outcome.acceptedAsPaired);
      }
    });
  }

  test('peekServerDeviceId passes on the error when nobody answers', () async {
    final closed = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = closed.port;
    await closed.close();

    await expectLater(
      peekServerDeviceId('127.0.0.1', port),
      throwsA(isA<SocketException>()),
    );
  });

  test('peekServerDeviceId reads the key without sending data', () async {
    final http = await startServer(serverSecurityContext(server), {});
    addTearDown(() => http.close(force: true));

    expect(await peekServerDeviceId('127.0.0.1', http.port), server.deviceId);
  });
}
