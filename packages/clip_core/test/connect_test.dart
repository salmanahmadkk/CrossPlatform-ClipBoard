@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:clip_core/clip_core.dart';
import 'package:clip_core/src/transport/certificate.dart';
import 'package:test/test.dart';

void main() {
  // Dart only asks about the last certificate that a server shows, and a
  // server can show any it likes. Only the first one belongs to its key.
  group('a server that shows more than one certificate', () {
    final victim = DeviceIdentity.generate(name: 'Victim');
    final attacker = DeviceIdentity.generate(name: 'Attacker');
    final third = DeviceIdentity.generate(name: 'Third');

    Future<Endpoint> show(List<DeviceIdentity> chain) async {
      final server = await SecureServerSocket.bind(
        InternetAddress.loopbackIPv4,
        0,
        SecurityContext(withTrustedRoots: false)
          ..useCertificateChainBytes(
            utf8.encode(chain.map((c) => c.certificatePem).join('\n')),
          )
          ..usePrivateKeyBytes(utf8.encode(chain.first.privateKeyPem)),
      );
      server.listen((socket) => socket.destroy(), onError: (_) {});
      addTearDown(server.close);
      return Endpoint('127.0.0.1', server.port);
    }

    for (final (name, chain) in [
      ('two', [attacker, victim]),
      ('three', [attacker, third, victim]),
      ('three in another order', [attacker, victim, third]),
    ]) {
      test('is not taken for another device: $name', () async {
        final endpoint = await show(chain);
        await expectLater(
          connectToFirst(
            [endpoint],
            context: anonymousSecurityContext(),
            accept: (id) => id == victim.deviceId,
          ),
          throwsA(isA<DeviceUnreachable>()),
        );

        final connection = await connectToFirst(
          [endpoint],
          context: anonymousSecurityContext(),
          accept: (_) => true,
        );
        connection.socket.destroy();
        expect(connection.deviceId, attacker.deviceId);
        expect(connection.certificate, derFromPem(attacker.certificatePem));
      });
    }
  });
}
