// Complete devices that talk to each other over real TLS connections, on this
// computer.
@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:basic_utils/basic_utils.dart';
import 'package:clip_core/clip_core.dart';
import 'package:clip_core/src/node/messages.dart';
import 'package:clip_core/src/transport/device_server.dart';
import 'package:test/test.dart';

import 'support/cable.dart';
import 'support/impostor.dart';
import 'support/test_device.dart';

void main() {
  late TestDevice mac;
  late TestDevice pc;

  setUp(() {
    mac = TestDevice('Test Mac');
    pc = TestDevice('Test PC');
    addTearDown(mac.dispose);
    addTearDown(pc.dispose);
  });

  group('two paired devices', () {
    setUp(() => startPaired([mac, pc]));

    test('a copy arrives on the other one, in both directions', () async {
      mac.clipboard.copy('from the Mac: ünïcödé 😀');
      await until(() => pc.received.isNotEmpty, 'the PC has the text');
      expect(pc.clipboard.text, 'from the Mac: ünïcödé 😀');

      pc.clipboard.copy('from the PC');
      await until(() => mac.received.isNotEmpty, 'the Mac has the text');
      expect(mac.clipboard.text, 'from the PC');

      final sent = mac.events.whereType<ClipSent>().single;
      expect(sent.device.name, 'Test PC');
      expect(sent.result, ClipResult.applied);
    });

    test('a clip does not bounce back', () async {
      mac.clipboard.copy('one');
      await until(() => pc.received.isNotEmpty, 'the PC has the text');
      await settle();
      expect(pc.events.whereType<ClipSent>(), isEmpty);
      expect(mac.events.whereType<ClipReceived>(), isEmpty);
    });

    test('of many quick copies, the last one stays', () async {
      for (var i = 0; i < 30; i++) {
        mac.clipboard.copy('copy $i');
      }
      await until(
        () => pc.clipboard.text == 'copy 29',
        'the last one is there',
      );
      await settle();
      expect(pc.clipboard.text, 'copy 29');
    });

    test('a password stays where it was copied', () async {
      mac.clipboard.copy('hunter2', concealed: true);
      await settle();
      expect(pc.events.whereType<ClipReceived>(), isEmpty);
      expect(
        mac.events.whereType<CopyKept>().single.reason,
        KeepReason.concealed,
      );
    });

    test('the longest text arrives, even if JSON must escape it', () async {
      // Each of these takes 6 bytes in JSON.
      final text = '\u0001' * mac.rules.maxCharacters;
      mac.clipboard.copy(text);
      await until(() => pc.received.isNotEmpty, 'the PC has the text');
      expect(pc.clipboard.text == text, isTrue);
    });

    test('Windows line ends become Unix line ends on the way', () async {
      pc.clipboard.copy('a\r\nb');
      await until(() => mac.received.isNotEmpty, 'the Mac has the text');
      expect(mac.clipboard.text, 'a\nb');
    });

    test('nothing is sent or applied while sync is paused', () async {
      pc.node.paused = true;
      mac.clipboard.copy('while the PC is paused');
      await until(
        () => mac.events.whereType<ClipSent>().isNotEmpty,
        'the PC has answered',
      );
      expect(mac.events.whereType<ClipSent>().single.result, ClipResult.paused);
      expect(pc.clipboard.text, isNull);

      pc.clipboard.copy('stays on the PC');
      await settle();
      expect(mac.clipboard.text, 'while the PC is paused');
    });

    test('a device that was paused stays paused after a restart', () async {
      final port = pc.node.port;
      pc.node.paused = true;
      await pc.stop();
      await pc.start(port: port);
      expect(pc.node.paused, isTrue);
      mac.clipboard.copy('while the PC is paused');
      await until(
        () => mac.events.whereType<ClipSent>().isNotEmpty,
        'the PC has answered',
      );
      expect(pc.clipboard.text, isNull);

      pc.node.paused = false;
      await pc.stop();
      await pc.start(port: port);
      expect(pc.node.paused, isFalse);
    });

    test('a device that discovery loses is asked if it is there', () async {
      NearbyDevice advert(TestDevice device) => NearbyDevice(
        instanceName: 'cpclip-${device.identity.shortId}',
        addresses: const ['127.0.0.1'],
        port: device.node.port,
      );
      mac.node.updateNearby([advert(mac), advert(pc)]);
      await settle();
      mac.events.clear();
      mac.node.updateNearby([advert(mac)]);
      await settle();
      expect(mac.events.whereType<PeersChanged>(), isNotEmpty);
      expect(mac.statusOf(pc), PeerStatus.connected);

      mac.node.updateNearby([advert(mac), advert(pc)]);
      await settle();
      await pc.stop();
      mac.node.updateNearby([advert(mac)]);
      await until(() => mac.statusOf(pc) == .offline, 'the PC is missed');
    });

    test(
      'a device that was forgotten gets nothing and can send nothing',
      () async {
        pc.node.forget(mac.identity.deviceId);
        expect(pc.store.loadDevices(), isEmpty);

        pc.clipboard.copy('not for the Mac');
        mac.clipboard.copy('not for the PC');
        await until(
          () => mac.statusOf(pc) == .notPairedThere,
          'the Mac knows that it was forgotten',
        );
        expect(pc.received, isEmpty);
        expect(mac.received, isEmpty);

        // After a restart, the PC already refuses it in the TLS handshake.
        final port = pc.node.port;
        await pc.stop();
        mac.node.reconnect();
        await until(() => mac.statusOf(pc) == .offline, 'the PC is missed');
        await pc.start(port: port);
        mac.node.reconnect();
        await until(
          () => mac.statusOf(pc) == .notPairedThere,
          'the Mac knows it again',
        );
      },
    );
  });

  test('three devices all get a copy', () async {
    final phone = TestDevice('Test phone');
    addTearDown(phone.dispose);
    await startPaired([mac, pc, phone]);

    for (final (from, text) in [(mac, 'a'), (pc, 'b'), (phone, 'c')]) {
      from.clipboard.copy(text);
      await until(
        () => [mac, pc, phone].every((d) => d.clipboard.text == text),
        'everyone has "$text"',
      );
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  });

  test('two devices from before every certificate had its own subject '
      'still work', () async {
    final devices = [
      for (final name in ['Old Mac', 'Old PC'])
        TestDevice(name, identity: _identityWithSharedSubject(name)),
    ];
    for (final device in devices) {
      addTearDown(device.dispose);
      device.store.saveIdentity(device.identity);
      expect(
        device.store.loadOrCreateIdentity('New').certificatePem,
        device.identity.certificatePem,
      );
    }
    final [oldMac, oldPc] = await startPaired(devices);
    oldMac.clipboard.copy('from the Mac');
    await until(() => oldPc.clipboard.text == 'from the Mac', 'the PC has it');
    oldPc.clipboard.copy('from the PC');
    await until(() => oldMac.clipboard.text == 'from the PC', 'the Mac has it');
  });

  for (final (name, error) in [
    ('an hour slow', const Duration(hours: -1)),
    ('a day fast', const Duration(days: 1)),
  ]) {
    test('copies work both ways when one clock is $name', () async {
      pc.clockError = error;
      await startPaired([mac, pc]);
      for (var i = 0; i < 3; i++) {
        mac.clipboard.copy('mac $i');
        await until(() => pc.clipboard.text == 'mac $i', 'the PC has it');
        pc.clipboard.copy('pc $i');
        await until(() => mac.clipboard.text == 'pc $i', 'the Mac has it');
      }
    });
  }

  group('a copy that the user sends with a button', () {
    late TestDevice phone;

    setUp(() {
      phone = TestDevice('Test phone');
      addTearDown(phone.dispose);
    });

    Future<SendReport> send(String text) =>
        phone.node.sendNow(LocalCopy(text: text));

    List<(String, ClipResult?)> resultsOf(SendReport report) => [
      for (final (:deviceName, :result, status: _) in report.results)
        (deviceName, result),
    ];

    test('reaches every paired device, and the phone knows it', () async {
      await startPaired([phone, mac, pc]);
      // The second time, the computers have the text already.
      for (final result in [ClipResult.applied, ClipResult.duplicate]) {
        final report = await send('from the phone');
        expect(report.kept, isNull);
        expect(resultsOf(report), [('Test Mac', result), ('Test PC', result)]);
      }
      expect(mac.clipboard.text, 'from the phone');
      expect(pc.clipboard.text, 'from the phone');
      await until(
        () => phone.events.whereType<ClipSent>().length == 4,
        'both times, both devices are reported',
      );
    });

    test('says which device has not got it, and goes on trying', () async {
      await startPaired([phone, mac, pc]);
      await settle(); // A hello may still be on its way.
      final port = pc.node.port;
      await pc.stop();
      final report = await send('from the phone');
      expect(resultsOf(report), [
        ('Test Mac', ClipResult.applied),
        ('Test PC', null),
      ]);
      // Maybe not yet in the report: Windows takes 2 seconds to find out that
      // nobody listens there.
      await until(() => phone.statusOf(pc) == .offline, 'the phone notices it');
      await pc.start(port: port);
      await until(() => pc.clipboard.text == 'from the phone', 'the PC has it');
    });

    test('says which device has to be paired again', () async {
      await startPaired([phone, mac, pc]);
      pc.node.forget(phone.identity.deviceId);
      final report = await send('from the phone');
      expect(report.results.last, (
        deviceName: 'Test PC',
        result: null,
        status: PeerStatus.notPairedThere,
      ));
    });

    test('does not wait long for a device that says nothing', () async {
      final silent = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(silent.close);
      silent.listen((_) {});
      await startPaired([phone, mac]);
      final lost = TestDevice('Lost PC');
      addTearDown(lost.dispose);
      await phone.stop();
      phone.remember([
        lost.asPaired(at: [Endpoint('127.0.0.1', silent.port)]),
      ]);
      await phone.start();

      final watch = Stopwatch()..start();
      final report = await phone.node.sendNow(
        const LocalCopy(text: 'from the phone'),
        grace: const Duration(milliseconds: 100),
      );
      expect(watch.elapsed, lessThan(const Duration(seconds: 1)));
      expect(resultsOf(report), [
        ('Test Mac', ClipResult.applied),
        ('Lost PC', null),
      ]);

      await mac.stop();
      watch.reset();
      final nobody = await phone.node.sendNow(
        const LocalCopy(text: 'from the phone'),
        patience: const Duration(milliseconds: 300),
      );
      expect(watch.elapsed, lessThan(const Duration(seconds: 1)));
      expect(resultsOf(nobody), [('Test Mac', null), ('Lost PC', null)]);
    });

    test('is reported as sent both times after a double tap', () async {
      await startPaired([phone, mac]);
      final reports = await Future.wait([send('twice'), send('twice')]);
      for (final report in reports) {
        expect(report.results.single.result, isNotNull);
      }
      expect(mac.clipboard.text, 'twice');
    });

    test('is reported as paused there', () async {
      await startPaired([phone, mac]);
      mac.node.paused = true;
      final report = await send('from the phone');
      expect(resultsOf(report), [('Test Mac', ClipResult.paused)]);
    });

    test('stays on the phone if it must', () async {
      await startPaired([phone, mac]);
      final report = await phone.node.sendNow(const LocalCopy(concealed: true));
      expect(report.kept, KeepReason.concealed);
      expect(report.results, isEmpty);
      await settle();
      expect(mac.events.whereType<ClipReceived>(), isEmpty);
    });

    test('goes nowhere if nothing is paired', () async {
      await phone.start();
      final report = await send('from the phone');
      expect(report.kept, isNull);
      expect(report.results, isEmpty);
    });
  });

  group('a device that is away', () {
    late int pcPort;

    setUp(() async {
      await startPaired([mac, pc]);
      pcPort = pc.node.port;
      await pc.stop();
    });

    test('gets the copy when it comes back', () async {
      mac.clipboard.copy('for later');
      await until(() => mac.statusOf(pc) == .offline, 'the PC is missed');
      await pc.start(port: pcPort);
      await until(() => pc.clipboard.text == 'for later', 'the PC has it');
    });

    test('gets it at once when it comes back at another address', () async {
      mac.clipboard.copy('for later');
      await until(() => mac.statusOf(pc) == .offline, 'the PC is missed');
      await pc.start(); // On another port. Its hello tells the Mac.
      expect(pc.node.port, isNot(pcPort));
      await until(() => pc.clipboard.text == 'for later', 'the PC has it');
      expect(mac.statusOf(pc), PeerStatus.connected);
    });

    test('does not get it if sync was paused meanwhile', () async {
      mac.clipboard.copy('changed my mind');
      await until(() => mac.statusOf(pc) == .offline, 'the PC is missed');
      mac.node.paused = true;
      mac.node.paused = false;
      await pc.start(port: pcPort);
      await until(() => mac.statusOf(pc) == .connected, 'the PC is back');
      await settle();
      expect(pc.clipboard.text, isNull);
    });

    test('does not get a copy that is too old by then', () async {
      mac.clipboard.copy('too old');
      await until(() => mac.statusOf(pc) == .offline, 'the PC is missed');
      mac.clockError = const Duration(minutes: 3); // 3 minutes go by.
      await until(
        () => mac.events.whereType<ClipNotSent>().isNotEmpty,
        'the Mac stops trying',
      );
      await pc.start(port: pcPort);
      await until(() => mac.statusOf(pc) == .connected, 'the PC is back');
      await settle();
      expect(pc.clipboard.text, isNull);
    });

    test('keeps its own newer copy', () async {
      mac.clipboard.copy('older');
      await until(() => mac.statusOf(pc) == .offline, 'the PC is missed');
      // 30 seconds later, the user copies something on the PC.
      pc.clockError = mac.clockError = const Duration(seconds: 30);
      await pc.start(port: pcPort);
      pc.clipboard.copy('newer');
      await until(() => mac.clipboard.text == 'newer', 'the Mac has it');
      await settle();
      expect(pc.clipboard.text, 'newer');
    });
  });

  test('a device is found at whichever of its addresses works', () async {
    pc.remember([mac.asPaired()]);
    await pc.start();

    final closedPort = await _closedPort();
    mac.remember([
      pc.asPaired(
        at: [
          const Endpoint('192.0.2.1', 9), // Nothing ever answers there.
          Endpoint('127.0.0.1', closedPort), // Refuses at once.
          pc.endpoint,
        ],
      ),
    ]);
    await mac.start();
    final watch = Stopwatch()..start();
    mac.clipboard.copy('found you');
    await until(() => pc.clipboard.text == 'found you', 'the PC has it');
    expect(watch.elapsed, lessThan(const Duration(seconds: 2)));

    // Next time it starts with the address that worked.
    await until(
      () => mac.store.loadDevices().single.endpoints.first == pc.endpoint,
      'the address is remembered',
    );
  });

  test('a connection that died without a word is replaced', () async {
    await pc.start();
    final cable = await Cable.to(pc.endpoint);
    addTearDown(cable.dispose);
    await pc.stop();
    pc.remember([mac.asPaired(at: const [])]);
    await pc.start(port: cable.target.port);
    mac.remember([
      pc.asPaired(at: [cable.endpoint]),
    ]);
    await mac.start();
    mac.clipboard.copy('first');
    await until(() => pc.clipboard.text == 'first', 'the PC has it');

    // Like a PC that fell asleep and woke up: the old connection looks open,
    // but nothing comes through any more.
    cable.freezeOpenConnections();
    mac.clipboard.copy('second');
    await until(() => pc.clipboard.text == 'second', 'the PC has it');

    // If we know that we were asleep, we don't even try the old one.
    cable.freezeOpenConnections();
    mac.node.reconnect();
    final watch = Stopwatch()..start();
    mac.clipboard.copy('third');
    await until(() => pc.clipboard.text == 'third', 'the PC has it');
    expect(watch.elapsed, lessThan(const Duration(seconds: 1)));
  });

  test('another device at the old address gets nothing', () async {
    final stranger = TestDevice('Stranger');
    addTearDown(stranger.dispose);
    await stranger.start();
    mac.remember([
      pc.asPaired(at: [stranger.endpoint]),
    ]);
    await mac.start();
    mac.clipboard.copy('only for the PC');
    await until(() => mac.statusOf(pc) == .offline, 'the Mac has noticed');
    await settle();
    expect(stranger.events, isEmpty);
  });

  test('a stranger that shows the certificate of a paired device '
      'gets nothing', () async {
    await startPaired([mac, pc]);
    final impostor = await Impostor.of(pc.identity, pc.endpoint);
    addTearDown(impostor.dispose);
    NearbyDevice advert(String name, int port) => NearbyDevice(
      instanceName: name,
      addresses: const ['127.0.0.1'],
      port: port,
    );
    mac.node.updateNearby([
      advert('cpclip-real', pc.node.port),
      advert('cpclip-evil', impostor.endpoint.port),
    ]);
    await settle();
    expect(mac.node.peers.single.device.endpoints, [pc.endpoint]);

    // It takes over the address of the PC, and the PC is gone.
    await pc.stop();
    mac.node.peers.single.foundAt(impostor.endpoint);
    mac.clipboard.copy('only for the PC');
    await until(() => mac.statusOf(pc) == .offline, 'the Mac has noticed');
    await settle();
    expect(impostor.requests, isEmpty);
  });

  test('a device learns that its own firewall blocks others', () async {
    await mac.start();
    mac.remember([pc.asPaired(at: const [])]);
    await mac.stop();
    await mac.start();

    // The PC tells a port that nothing listens on. That looks like a
    // firewall: the PC can reach the Mac, but the Mac can't reach the PC.
    final blocked = _RedirectedNode(pc, await _closedPort());
    pc.remember([mac.asPaired()]);
    await blocked.start(port: 0, address: InternetAddress.loopbackIPv4);
    addTearDown(blocked.stop);

    await until(() => blocked.peers.single.blockedHere, 'the PC has noticed');
    expect(blocked.peers.single.status, PeerStatus.connected);
    await until(() => mac.statusOf(pc) == .blockedThere, 'and so has the Mac');

    // The PC can still send.
    pc.clipboard.copy('this way works');
    await until(() => mac.clipboard.text == 'this way works', 'the Mac has it');
  });

  test('a device that goes away right after its hello '
      'does not count as blocked', () async {
    mac.remember([pc.asPaired(at: const [])]);
    await mac.start();
    final port = await _closedPort();
    Future<bool?> helloFromPc() => mac.node.peers.single.helloFrom(
      InternetAddress.loopbackIPv4,
      Hello(name: 'Test PC', port: port, clock: const ClipClock(1)),
    );

    // For example, it was awake only for a moment.
    expect(await Future.wait([helloFromPc(), helloFromPc()]), [false, false]);
    await settle();
    expect(mac.statusOf(pc), PeerStatus.offline);

    // The same after a sleep of the Mac, or on another network.
    mac.node.reconnect();
    expect(await helloFromPc(), isFalse);
    await settle();
    expect(mac.statusOf(pc), PeerStatus.offline);

    // But now it calls again, so it is there, and something is in the way.
    expect(await helloFromPc(), isFalse);
    await settle();
    expect(mac.statusOf(pc), PeerStatus.blockedThere);
  });

  test('one slow connection does not count as a firewall', () async {
    final port = await _closedPort();
    final cable = await Cable.to(Endpoint('127.0.0.1', port));
    addTearDown(cable.dispose);
    mac.remember([pc.asPaired(at: const [])]);
    await mac.start();
    pc.remember([mac.asPaired()]);
    final slow = _RedirectedNode(pc, cable.endpoint.port);
    addTearDown(slow.stop);
    final seen = <PeerStatus>{};
    mac.node.events.listen((_) => seen.add(mac.statusOf(pc)));
    cable.holdNext(const Duration(seconds: 3));
    await slow.start(port: port, address: InternetAddress.loopbackIPv4);

    await until(
      () => mac.log.any((line) => line.contains('Could not connect back')),
      'it is too slow',
    );
    await until(
      () => mac.statusOf(pc) == .connected && !slow.peers.single.blockedHere,
      'both know better',
    );
    await settle();
    expect(mac.statusOf(pc), PeerStatus.connected);
    expect(slow.peers.single.blockedHere, isFalse);
    expect(seen, isNot(contains(PeerStatus.blockedThere)));
  });

  test('a device that has just got through is not blocked, '
      'even if it says so', () async {
    final toPc = DeviceClient(
      context: clientSecurityContext(mac.identity),
      endpoints: () => [pc.endpoint],
      accept: (id) => id == pc.identity.deviceId,
    );
    addTearDown(toPc.close);
    // The Mac takes its time to answer. Its own hello overtakes the answer.
    late final DeviceServer slowMac;
    slowMac = await DeviceServer.start(
      identity: mac.identity,
      trustedCertificates: [pc.identity.certificatePem],
      isPaired: (_) => true,
      port: 0,
      address: InternetAddress.loopbackIPv4,
      routes: {
        'POST /v1/hello': Route((_) async {
          const clock = ClipClock(1);
          await toPc.post(
            '/v1/hello',
            () => Hello(
              name: 'Test Mac',
              port: slowMac.port,
              clock: clock,
            ).toJson(),
          );
          return Reply(
            const HelloReply(
              name: 'Test Mac',
              clock: clock,
              reachable: false,
            ).toJson(),
          );
        }),
      },
    );
    addTearDown(slowMac.close);
    pc.remember([
      mac.asPaired(at: [Endpoint('127.0.0.1', slowMac.port)]),
    ]);
    await pc.start();
    await until(() => pc.statusOf(mac) == .connected, 'the Mac is there');
    await settle();
    expect(pc.node.peers.single.blockedHere, isFalse);
  });

  test('two devices that call from unreachable addresses '
      'do not call each other forever', () async {
    final closedPort = await _closedPort();
    // Each knows an address of the other that works.
    final ports = [await _closedPort(), await _closedPort()];
    mac.remember([
      pc.asPaired(at: [Endpoint('127.0.0.1', ports[1])]),
    ]);
    pc.remember([
      mac.asPaired(at: [Endpoint('127.0.0.1', ports[0])]),
    ]);
    final nodes = [
      for (final device in [mac, pc]) _RedirectedNode(device, closedPort),
    ];
    var changes = 0;
    for (final (i, node) in nodes.indexed) {
      addTearDown(node.stop);
      node.events.listen((_) => changes++);
      await node.start(port: ports[i], address: InternetAddress.loopbackIPv4);
    }
    await until(
      () => nodes.every((node) => node.peers.single.status == .connected),
      'both are connected',
    );
    changes = 0;
    await Future<void>.delayed(const Duration(seconds: 3));
    expect(changes, lessThan(10));
  });

  test('a late failure does not hide a device that is back', () async {
    // The Mac is still waiting at an old address of the PC.
    final silent = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(silent.close);
    final waiting = Completer<void>();
    silent.listen((_) {
      if (!waiting.isCompleted) waiting.complete();
    });
    mac.remember([
      pc.asPaired(at: [Endpoint('127.0.0.1', silent.port)]),
    ]);
    await mac.start();
    await waiting.future;

    pc.remember([mac.asPaired()]);
    await pc.start();
    await until(() => mac.statusOf(pc) == .connected, 'the PC is back');
    final seen = <PeerStatus>{};
    mac.node.events.listen((_) => seen.add(mac.statusOf(pc)));
    await Future<void>.delayed(const Duration(seconds: 4));
    expect(seen, isNot(contains(PeerStatus.offline)));
  });

  test(
    'a Mac that may not use the local network blames nobody else',
    () async {
      mac.remember([pc.asPaired(at: const [])]);
      await mac.start();
      // macOS says "no route to host" at once, like for this address.
      final reachable = await mac.node.peers.single.helloFrom(
        InternetAddress('0.0.0.1'),
        const Hello(name: 'Test PC', port: 47873, clock: ClipClock(1)),
      );
      expect(reachable, isNull);
      expect(mac.statusOf(pc), PeerStatus.offline);
    },
    testOn: 'mac-os',
  );

  group('strangers', () {
    setUp(() async {
      await startPaired([mac, pc]);
    });

    Future<(int, String)> post(
      String path,
      Object? body, {
      SecurityContext? context,
    }) async {
      final client = HttpClient(context: context ?? anonymousSecurityContext())
        ..badCertificateCallback = (_, _, _) => true;
      try {
        final request = await client.postUrl(
          Uri.parse('https://127.0.0.1:${mac.node.port}$path'),
        );
        request.write(body is String ? body : jsonEncode(body));
        final response = await request.close();
        return (
          response.statusCode,
          await response.transform(utf8.decoder).join(),
        );
      } finally {
        client.close(force: true);
      }
    }

    final clip = {
      'id': '0' * 32,
      'origin': 'a' * 64,
      'clock': {'wall': 1, 'counter': 0},
      'ageMs': 0,
      'items': [
        {'type': 'text/plain', 'inline': 'let me in'},
      ],
    };

    test('without a certificate are refused', () async {
      for (final path in ['/v1/clips', '/v1/hello']) {
        expect(await post(path, clip), (403, '{"error":"not_paired"}'));
      }
      expect(mac.clipboard.text, isNull);
    });

    test('with an unknown certificate do not get through TLS', () async {
      final stranger = DeviceIdentity.generate(name: 'Stranger');
      await expectLater(
        post('/v1/clips', clip, context: clientSecurityContext(stranger)),
        throwsA(isA<IOException>()),
      );
      expect(mac.clipboard.text, isNull);
    });

    test('with the certificate of a paired device behind their own '
        'do not get through TLS either', () async {
      final stranger = DeviceIdentity.generate(name: 'Stranger');
      await expectLater(
        post(
          '/v1/clips',
          {...clip, 'origin': pc.identity.deviceId},
          context: Impostor.contextFor(stranger, pretendingToBe: pc.identity),
        ),
        throwsA(isA<IOException>()),
      );
      expect(mac.clipboard.text, isNull);
    });

    test('can not finish a request that they began before they were '
        'removed', () async {
      final client = HttpClient(context: clientSecurityContext(pc.identity))
        ..badCertificateCallback = (_, _, _) => true;
      addTearDown(() => client.close(force: true));
      final body = jsonEncode({...clip, 'origin': pc.identity.deviceId});
      final request = await client.postUrl(
        Uri.parse('https://127.0.0.1:${mac.node.port}/v1/clips'),
      );
      request
        ..contentLength = body.length
        ..write(body.substring(0, 20));
      await request.flush();
      await settle();
      mac.node.forget(pc.identity.deviceId);
      request.write(body.substring(20));
      final response = await request.close();
      expect(response.statusCode, 403);
      expect(await utf8.decodeStream(response), '{"error":"not_paired"}');
      expect(mac.clipboard.text, isNull);
    });

    test('can not pair while pairing is closed, or learn the name', () async {
      for (final path in ['start', 'reveal', 'answer']) {
        final (status, body) = await post('/v1/pair/$path', {
          'certificate': '',
          'name': 'x',
          'port': 1,
          'commitment': 'a' * 64,
          'session': 'a' * 32,
          'nonce': 'a' * 64,
          'answer': 'same',
        });
        expect((path, status, body), (path, 403, '{"error":"pairing_closed"}'));
      }
      final client = DeviceClient(
        context: anonymousSecurityContext(),
        endpoints: () => [mac.endpoint],
        accept: (_) => true,
      );
      addTearDown(client.close);
      final info = DeviceInfo.fromJson(await client.get('/v1/info'));
      expect(info.deviceId, mac.identity.deviceId);
      expect(info.pairing, isFalse);
      expect(info.name, isNull);
    });

    test('a paired device that sends nonsense gets an error', () async {
      final context = clientSecurityContext(pc.identity);
      final own = {...clip, 'origin': pc.identity.deviceId};
      for (final (what, body) in <(String, Object?)>[
        ('no JSON', 'hello'),
        ('no object', [1, 2]),
        ('nothing in it', <String, Object?>{}),
        ('a clip from someone else', clip),
        ('a bad ID', {...own, 'id': '../../etc/passwd'}),
        (
          'a bad clock',
          {
            ...own,
            'clock': {'wall': -1, 'counter': 0},
          },
        ),
        ('a negative age', {...own, 'ageMs': -5}),
        ('items that are no list', {...own, 'items': 'text'}),
      ]) {
        final (status, _) = await post('/v1/clips', body, context: context);
        expect((what, status), (what, 400));
      }
      expect(mac.clipboard.text, isNull);

      // And what a newer version might send is fine.
      final (status, body) = await post('/v1/clips', {
        ...own,
        'future': true,
        'items': [
          {'type': 'image/png', 'size': 5, 'sha256': 'x'},
        ],
      }, context: context);
      expect((status, body), (200, '{"result":"unsupported"}'));
    });

    test('a request that is too big is refused', () async {
      final tooBig = 'x' * (6 * mac.rules.maxCharacters + 2000);
      int? status;
      try {
        (status, _) = await post(
          '/v1/clips',
          tooBig,
          context: clientSecurityContext(pc.identity),
        );
      } on IOException {
        // The server may hang up before it has read all of it.
      }
      expect(status, anyOf(isNull, 413));
      expect(mac.clipboard.text, isNull);
    });
  });

  test('the log never contains what was copied', () async {
    await startPaired([mac, pc]);
    mac.clipboard.copy('hunter2');
    await until(() => pc.received.isNotEmpty, 'the PC has the text');
    await pc.stop();
    mac.clipboard.copy('hunter2 again');
    await settle();
    expect('${mac.log}${pc.log}', isNot(contains('hunter2')));
  });
}

/// An identity as the first test versions made them.
DeviceIdentity _identityWithSharedSubject(String name) {
  final pair = CryptoUtils.generateEcKeyPair(curve: 'prime256v1');
  final privateKey = pair.privateKey as ECPrivateKey;
  return DeviceIdentity(
    name: name,
    certificatePem: X509Utils.generateSelfSignedCertificate(
      privateKey,
      X509Utils.generateEccCsrPem(
        const {'CN': 'CrossPlatform ClipBoard device'},
        privateKey,
        pair.publicKey as ECPublicKey,
      ),
      825,
      notBefore: DateTime.now().toUtc().subtract(const Duration(days: 1)),
    ),
    privateKeyPem: CryptoUtils.encodeEcPrivateKeyToPem(privateKey),
  );
}

/// A port that nothing listens on.
Future<int> _closedPort() async {
  final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final port = socket.port;
  await socket.close();
  return port;
}

/// Tells others to connect to another port than the one it listens on.
class _RedirectedNode extends ClipNode {
  _RedirectedNode(TestDevice device, this._shownPort)
    : super(
        identity: device.identity,
        store: device.store,
        clipboard: device.clipboard,
      );

  final int _shownPort;

  @override
  int get port => _shownPort;
}
