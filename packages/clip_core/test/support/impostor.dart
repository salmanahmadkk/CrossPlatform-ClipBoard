import 'dart:convert';
import 'dart:io';

import 'package:clip_core/clip_core.dart';

/// A computer that wants to be taken for another device.
///
/// It has its own key, and shows the other device's certificate behind its
/// own. That one is no secret: everyone who connects to a device gets it.
class Impostor {
  Impostor._(this.identity, this._server, this._victim) {
    _server.listen(_answer, onError: (_) {});
  }

  /// Starts one that passes itself off as the device at [victim].
  static Future<Impostor> of(DeviceIdentity device, Endpoint victim) async {
    final identity = DeviceIdentity.generate(name: 'Impostor');
    final server = await HttpServer.bindSecure(
      InternetAddress.loopbackIPv4,
      0,
      contextFor(identity, pretendingToBe: device),
    );
    return Impostor._(identity, server, victim);
  }

  static SecurityContext contextFor(
    DeviceIdentity own, {
    required DeviceIdentity pretendingToBe,
  }) => SecurityContext(withTrustedRoots: false)
    ..useCertificateChainBytes(
      utf8.encode('${own.certificatePem}\n${pretendingToBe.certificatePem}'),
    )
    ..usePrivateKeyBytes(utf8.encode(own.privateKeyPem));

  final DeviceIdentity identity;
  final HttpServer _server;
  final Endpoint _victim;

  /// What others told it, like `POST /v1/clips {...}`.
  final requests = <String>[];

  Endpoint get endpoint => Endpoint('127.0.0.1', _server.port);

  /// Asks the real device what to say.
  Future<void> _answer(HttpRequest request) async {
    final body = await utf8.decodeStream(request);
    requests.add('${request.method} ${request.uri.path} $body');
    final client = HttpClient(context: anonymousSecurityContext())
      ..badCertificateCallback = (_, _, _) => true;
    try {
      final asked = await client.openUrl(
        request.method,
        Uri.parse('https://$_victim${request.uri.path}'),
      );
      asked.write(body);
      final answer = await asked.close();
      request.response.statusCode = answer.statusCode;
      await request.response.addStream(answer);
      await request.response.close();
    } finally {
      client.close(force: true);
    }
  }

  Future<void> dispose() => _server.close(force: true);
}
