@TestOn('vm')
library;

import 'dart:async';
import 'dart:io';

import 'package:clipctl/clipctl.dart';
import 'package:test/test.dart';

void main() {
  late Directory tmp;

  setUp(() => tmp = Directory.systemTemp.createTempSync('clipctl_test'));
  tearDown(() => tmp.deleteSync(recursive: true));

  /// Creates a device home with an identity and returns its store.
  Future<DeviceStore> device(String name) async {
    final home = '${tmp.path}${Platform.pathSeparator}$name';
    final out = StringBuffer();
    expect(
      await runClipctl(['--home', home, 'init', '--name', name], out: out),
      0,
      reason: '$out',
    );
    return DeviceStore(Directory(home));
  }

  Future<void> trust(DeviceStore who, DeviceStore whom) async {
    final out = StringBuffer();
    final code = await runClipctl([
      '--home',
      who.directory.path,
      'trust',
      whom.certificateFile.path,
    ], out: out);
    expect(code, 0, reason: '$out');
  }

  test('init refuses to overwrite an identity without --force', () async {
    final mac = await device('mac');
    final out = StringBuffer();
    expect(
      await runClipctl(['--home', mac.directory.path, 'init'], out: out),
      1,
    );
    expect('$out', contains('already exists'));
  });

  test('trust and id list the paired device', () async {
    final mac = await device('mac');
    final pc = await device('pc');
    await trust(mac, pc);

    final out = StringBuffer();
    expect(await runClipctl(['--home', mac.directory.path, 'id'], out: out), 0);
    expect('$out', contains(pc.loadIdentity().deviceId));
  });

  test('a device cannot trust itself', () async {
    final mac = await device('mac');
    final out = StringBuffer();
    final code = await runClipctl([
      '--home',
      mac.directory.path,
      'trust',
      mac.certificateFile.path,
    ], out: out);
    expect(code, 1);
  });

  test('text sent between two paired devices arrives', () async {
    final mac = await device('mac');
    final pc = await device('pc');
    await trust(mac, pc);
    await trust(pc, mac);

    final server = await ClipServer.start(
      identity: pc.loadIdentity(),
      trusted: pc.trustedCertificates(),
      port: 0,
      address: InternetAddress.loopbackIPv4,
    );
    addTearDown(server.close);
    final received = server.clips.first;

    await sendText(
      identity: mac.loadIdentity(),
      trusted: mac.trustedCertificates(),
      host: '127.0.0.1',
      port: server.port,
      text: 'hello from Mac – ünïcödé ✓',
    );

    final clip = await received.timeout(const Duration(seconds: 5));
    expect(clip.text, 'hello from Mac – ünïcödé ✓');
    expect(clip.fromDeviceId, mac.loadIdentity().deviceId);
  });

  test('a sender the server does not trust is refused', () async {
    final pc = await device('pc');
    final intruder = await device('intruder');
    await trust(
      intruder,
      pc,
    ); // The intruder trusts the PC, not the other way round.

    final server = await ClipServer.start(
      identity: pc.loadIdentity(),
      trusted: pc.trustedCertificates(),
      port: 0,
      address: InternetAddress.loopbackIPv4,
    );
    addTearDown(server.close);
    var arrived = false;
    server.clips.listen((_) => arrived = true);

    await expectLater(
      sendText(
        identity: intruder.loadIdentity(),
        trusted: intruder.trustedCertificates(),
        host: '127.0.0.1',
        port: server.port,
        text: 'let me in',
      ),
      throwsA(anyOf(isA<IOException>(), isA<ClipctlException>())),
    );
    expect(arrived, isFalse);
  });

  test('the sender refuses a server it does not trust', () async {
    final mac = await device('mac');
    final unknown = await device('unknown');
    await trust(unknown, mac);

    final server = await ClipServer.start(
      identity: unknown.loadIdentity(),
      trusted: unknown.trustedCertificates(),
      port: 0,
      address: InternetAddress.loopbackIPv4,
    );
    addTearDown(server.close);

    await expectLater(
      sendText(
        identity: mac.loadIdentity(),
        trusted: mac.trustedCertificates(),
        host: '127.0.0.1',
        port: server.port,
        text: 'secret',
      ),
      throwsA(isA<ClipctlException>()),
    );
  });

  test('send and peek explain it when nobody answers', () async {
    final mac = await device('mac');
    final closed = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final address = '127.0.0.1:${closed.port}';
    await closed.close();

    for (final command in [
      ['peek', address],
      ['send', '--to', address, 'hello'],
    ]) {
      final out = StringBuffer();
      final code = await runClipctl([
        '--home',
        mac.directory.path,
        ...command,
      ], out: out);
      expect(code, 1);
      expect('$out', contains('No answer from $address'));
      expect('$out', contains('firewall'));
    }
  });

  group('parseHostPort', () {
    test(
      'host only',
      () => expect(parseHostPort('192.168.1.5', defaultPort: 1), (
        '192.168.1.5',
        1,
      )),
    );
    test(
      'host and port',
      () => expect(parseHostPort('pc.local:5000'), ('pc.local', 5000)),
    );
    test(
      'bracketed IPv6 with port',
      () => expect(parseHostPort('[fe80::1]:6000'), ('fe80::1', 6000)),
    );
    test(
      'bare IPv6',
      () => expect(parseHostPort('fe80::1', defaultPort: 7), ('fe80::1', 7)),
    );
    test(
      'bad port',
      () => expect(
        () => parseHostPort('pc:99999'),
        throwsA(isA<ClipctlException>()),
      ),
    );
  });
}
