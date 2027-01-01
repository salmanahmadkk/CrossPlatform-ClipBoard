// Pairing by comparing a 6-digit code, over real TLS connections on this
// computer.
@TestOn('vm')
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:basic_utils/basic_utils.dart';
import 'package:clip_core/clip_core.dart';
import 'package:clip_core/src/node/messages.dart';
import 'package:clip_core/src/pairing/pairing_code.dart';
import 'package:clip_core/src/transport/certificate.dart';
import 'package:clip_core/src/transport/device_server.dart';
import 'package:fake_async/fake_async.dart';
import 'package:test/test.dart';

import 'support/cable.dart';
import 'support/impostor.dart';
import 'support/test_device.dart';

void main() {
  late TestDevice mac;
  late TestDevice pc;

  setUp(() async {
    mac = TestDevice('Test Mac');
    pc = TestDevice('Test PC');
    addTearDown(mac.dispose);
    addTearDown(pc.dispose);
    await mac.start();
    await pc.start();
  });

  PairingCompare compareOn(TestDevice device) =>
      device.node.pairing.state as PairingCompare;

  Future<void> bothShowACode(TestDevice a, TestDevice b) => until(
    () => [a, b].every((d) => d.node.pairing.state is PairingCompare),
    'both devices show a code',
  );

  PairingProblem? problemOn(TestDevice device) =>
      switch (device.node.pairing.state) {
        PairingFailed(:final problem) => problem,
        PairingOpen(:final problem) => problem,
        _ => null,
      };

  /// Both users open pairing, and the PC is picked on the Mac.
  Future<void> start() async {
    mac.node.pairing.open();
    pc.node.pairing.open();
    unawaited(mac.node.pairing.connect([pc.endpoint]));
    await bothShowACode(mac, pc);
  }

  test('both devices show the same code, and then they are paired', () async {
    await start();
    expect(compareOn(mac).code, matches(RegExp(r'^\d{6}$')));
    expect(compareOn(mac).code, compareOn(pc).code);
    expect(compareOn(mac).deviceName, 'Test PC');
    expect(compareOn(pc).deviceName, 'Test Mac');

    mac.node.pairing.answer(same: true);
    expect(compareOn(mac).confirmedHere, isTrue);
    await settle();
    expect(mac.node.peers, isEmpty, reason: 'one yes is not enough');
    expect(pc.node.peers, isEmpty);

    pc.node.pairing.answer(same: true);
    await until(
      () =>
          [mac, pc].every((device) => device.node.pairing.state is PairingDone),
      'pairing is done on both',
    );
    expect(mac.store.loadDevices().single.id, pc.identity.deviceId);
    expect(pc.store.loadDevices().single.id, mac.identity.deviceId);

    // And now it works, in both directions.
    await until(
      () => mac.statusOf(pc) == .connected && pc.statusOf(mac) == .connected,
      'both are connected',
    );
    mac.clipboard.copy('hello PC');
    await until(() => pc.clipboard.text == 'hello PC', 'the PC has it');
    pc.clipboard.copy('hello Mac');
    await until(() => mac.clipboard.text == 'hello Mac', 'the Mac has it');
  });

  test('it also works if the other device says yes first', () async {
    await start();
    pc.node.pairing.answer(same: true);
    await settle();
    mac.node.pairing.answer(same: true);
    await until(
      () => mac.node.peers.isNotEmpty && pc.node.peers.isNotEmpty,
      'they are paired',
    );
  });

  for (final macSaysNo in [true, false]) {
    test('"different" on the ${macSaysNo ? 'first' : 'second'} device '
        'ends it on both', () async {
      await start();
      final (no, yes) = macSaysNo ? (mac, pc) : (pc, mac);
      yes.node.pairing.answer(same: true);
      no.node.pairing.answer(same: false);
      await until(() => problemOn(yes) != null, 'the other one has heard it');
      expect(problemOn(no), PairingProblem.cancelledHere);
      expect(problemOn(yes), PairingProblem.cancelledThere);
      expect(mac.node.peers, isEmpty);
      expect(pc.node.peers, isEmpty);
    });
  }

  for (final macCloses in [true, false]) {
    test('closing it on the ${macCloses ? 'first' : 'second'} device '
        'counts as no', () async {
      await start();
      final (closes, other) = macCloses ? (mac, pc) : (pc, mac);
      closes.node.pairing.close();
      await until(() => problemOn(other) != null, 'the other one has heard it');
      expect(problemOn(other), PairingProblem.cancelledThere);
    });
  }

  test('closing it right after "done" does not undo it', () async {
    await start();
    mac.node.pairing.answer(same: true);
    await settle();
    pc.node.pairing.answer(same: true);
    pc.node.pairing.close();
    await until(() => mac.node.peers.isNotEmpty, 'the Mac knows it too');
  });

  group('problems before the code', () {
    Future<PairingProblem?> tryIt(Endpoint endpoint) async {
      mac.node.pairing.open();
      await mac.node.pairing.connect([endpoint]);
      expect(mac.node.pairing.isOpen, isTrue, reason: 'can try again');
      return problemOn(mac);
    }

    test('pairing is not open on the other device', () async {
      expect(await tryIt(pc.endpoint), PairingProblem.notOpenThere);
    });

    test('nothing answers', () async {
      final port = pc.node.port;
      await pc.stop();
      expect(
        await tryIt(Endpoint('127.0.0.1', port)),
        PairingProblem.unreachable,
      );
    });

    test('it is our own address', () async {
      expect(await tryIt(mac.endpoint), PairingProblem.thisDevice);
    });

    test('the other device is busy with someone else', () async {
      final tablet = TestDevice('Test tablet');
      addTearDown(tablet.dispose);
      await tablet.start();
      tablet.node.pairing.open();
      pc.node.pairing.open();
      unawaited(tablet.node.pairing.connect([pc.endpoint]));
      await bothShowACode(tablet, pc);
      expect(await tryIt(pc.endpoint), PairingProblem.busyThere);
    });
  });

  test('both users pick the other device at the same moment', () async {
    for (var i = 0; i < 5; i++) {
      mac.node.pairing.open();
      pc.node.pairing.open();
      unawaited(mac.node.pairing.connect([pc.endpoint]));
      unawaited(pc.node.pairing.connect([mac.endpoint]));
      await bothShowACode(mac, pc);
      await settle();
      expect(compareOn(mac).code, compareOn(pc).code);
      mac.node.pairing.close();
      pc.node.pairing.close();
    }
  });

  test(
    'a device nearby shows up by name while pairing is open there',
    () async {
      List<String> names() =>
          mac.node.candidates.map((candidate) => candidate.name).toList();

      NearbyDevice advert(TestDevice device) => NearbyDevice(
        instanceName: 'cpclip-${device.identity.shortId}',
        addresses: const ['127.0.0.1'],
        port: device.node.port,
      );
      mac.node.updateNearby([advert(mac), advert(pc)]);
      mac.node.pairing.open();
      await settle();
      expect(names(), isEmpty);

      pc.node.pairing.open();
      await until(() => names().isNotEmpty, 'the PC shows up');
      expect(names(), ['Test PC']);

      unawaited(mac.node.pairing.connect(mac.node.candidates.single.endpoints));
      await bothShowACode(mac, pc);
      expect(names(), isEmpty, reason: 'no longer needed');
    },
  );

  test('an attacker in the middle makes the codes differ', () async {
    // The attacker shows its own key to both, and passes on their names.
    // It may be anything in between, so it gets two complete devices.
    final key = DeviceIdentity.generate(name: 'Attacker');
    DeviceIdentity pretendToBe(String name) => DeviceIdentity(
      name: name,
      certificatePem: key.certificatePem,
      privateKeyPem: key.privateKeyPem,
    );
    final asPc = TestDevice('', identity: pretendToBe('Test PC'));
    final asMac = TestDevice('', identity: pretendToBe('Test Mac'));
    addTearDown(asPc.dispose);
    addTearDown(asMac.dispose);
    await asPc.start();
    await asMac.start();

    for (final device in [mac, pc, asPc, asMac]) {
      device.node.pairing.open();
    }
    unawaited(mac.node.pairing.connect([asPc.endpoint]));
    unawaited(asMac.node.pairing.connect([pc.endpoint]));
    await bothShowACode(mac, pc);
    expect(compareOn(mac).deviceName, 'Test PC');
    expect(compareOn(pc).deviceName, 'Test Mac');
    expect(compareOn(mac).code, isNot(compareOn(pc).code));
  });

  test('an attacker in the middle can not hide behind the certificate of '
      'the other device', () async {
    // Otherwise it could simply pass on every message.
    final impostor = await Impostor.of(pc.identity, pc.endpoint);
    addTearDown(impostor.dispose);
    mac.node.pairing.open();
    pc.node.pairing.open();
    unawaited(mac.node.pairing.connect([impostor.endpoint]));
    await until(
      () => mac.node.pairing.state is! PairingOpen || problemOn(mac) != null,
      'the Mac has made up its mind',
    );
    expect(impostor.requests, isNotEmpty);
    expect(mac.node.pairing.state, isA<PairingOpen>(), reason: 'no code');
    expect(pc.node.pairing.state, isA<PairingOpen>(), reason: 'no code');
  });

  group('a device that cheats', () {
    late DeviceClient client;
    final cheater = DeviceIdentity.generate(name: 'Cheater');
    final nonce = '1' * 64;

    setUp(() {
      client = DeviceClient(
        context: anonymousSecurityContext(),
        endpoints: () => [pc.endpoint],
        accept: (_) => true,
      );
      addTearDown(client.close);
      pc.node.pairing.open();
    });

    Future<PairStarted> start({Uint8List? certificate, String? name}) async =>
        PairStarted.fromJson(
          await client.post(
            '/v1/pair/start',
            () => PairStart(
              certificate: certificate ?? derFromPem(cheater.certificatePem),
              name: name ?? 'Cheater',
              port: 1,
              commitment: pairingCommitment(
                initiatorId: cheater.deviceId,
                responderId: pc.identity.deviceId,
                initiatorNonce: nonce,
              ),
            ).toJson(),
          ),
        );

    Future<void> reveal(String session, String nonce) => client.post(
      '/v1/pair/reveal',
      () => PairReveal(session: session, nonce: nonce).toJson(),
    );

    final isRefused = throwsA(isA<DeviceRefused>());

    test('can not change its nonce after seeing ours', () async {
      final started = await start();
      await expectLater(reveal(started.session, '2' * 64), isRefused);
      expect(pc.node.pairing.isOpen, isTrue, reason: 'no code is shown');
      // And it gets no second guess.
      await expectLater(reveal(started.session, nonce), isRefused);
    });

    test('can not say "same" for the user on the other device', () async {
      final started = await start();
      await reveal(started.session, nonce);
      final reply = PairAnswer.fromJson(
        await client.post(
          '/v1/pair/answer',
          () => PairAnswer(session: started.session, answer: .same).toJson(),
        ),
        isReply: true,
      );
      expect(reply.answer, CodeAnswer.waiting);
      expect(pc.node.peers, isEmpty);
    });

    test('can not replace the code that the user is comparing', () async {
      // The user picks a device that takes its time.
      final answer = Completer<void>();
      var asked = false;
      final slow = DeviceIdentity.generate(name: 'Slow device');
      final slowPairing = Pairing(
        identity: slow,
        ownPort: () => 1,
        onPaired: (_) {},
      )..open();
      addTearDown(slowPairing.dispose);
      final server = await DeviceServer.start(
        identity: slow,
        trustedCertificates: const [],
        isPaired: (_) => false,
        port: 0,
        address: InternetAddress.loopbackIPv4,
        routes: {
          'POST /v1/pair/start': Route((call) async {
            asked = true;
            await answer.future;
            return slowPairing.onStart(call);
          }, forEveryone: true),
          'POST /v1/pair/reveal': Route(
            slowPairing.onReveal,
            forEveryone: true,
          ),
        },
      );
      addTearDown(server.close);
      final started = await start();
      unawaited(pc.node.pairing.connect([Endpoint('127.0.0.1', server.port)]));
      await until(() => asked, 'the slow device is asked');

      // Meanwhile, another device gets its code on the screen.
      await reveal(started.session, nonce);
      final code = compareOn(pc).code;
      answer.complete();
      await settle();
      expect(compareOn(pc).code, code);
      expect(compareOn(pc).deviceName, 'Cheater');
    });

    test('can not use something else as its certificate', () async {
      final der = derFromPem(cheater.certificatePem);
      final rsa = CryptoUtils.generateRSAKeyPair();
      final rsaCertificate = X509Utils.generateSelfSignedCertificate(
        rsa.privateKey as RSAPrivateKey,
        X509Utils.generateRsaCsrPem(
          const {'CN': 'x'},
          rsa.privateKey as RSAPrivateKey,
          rsa.publicKey as RSAPublicKey,
        ),
        10,
      );
      for (final (what, bytes) in [
        ('nothing', Uint8List(0)),
        ('random bytes', Uint8List.fromList(List.generate(300, (i) => i))),
        ('half a certificate', der.sublist(0, der.length ~/ 2)),
        ('two certificates', Uint8List.fromList([...der, ...der])),
        ('another kind of key', derFromPem(rsaCertificate)),
        ('our own certificate', derFromPem(pc.identity.certificatePem)),
      ]) {
        await expectLater(start(certificate: bytes), isRefused, reason: what);
      }
    });

    test('can not send a name that looks like something else', () async {
      final started = await start(
        name: ' My\nMac \u202e${'\u200b' * 5}${'x' * 100}',
      );
      await reveal(started.session, nonce);
      expect(compareOn(pc).deviceName, 'My Mac ${'x' * 33}');
    });

    test('can not keep asking', () async {
      for (var i = 0; i < Pairing.maxRequests; i++) {
        await start();
      }
      await expectLater(start(), isRefused);
      expect(problemOn(pc), PairingProblem.tooManyRequests);
    });
  });

  test('pairing ends by itself', () async {
    final pairing = Pairing(
      identity: mac.identity,
      ownPort: () => 1,
      onPaired: (_) {},
      openFor: const Duration(milliseconds: 50),
    );
    addTearDown(pairing.dispose);
    pairing.open();
    await until(() => pairing.state is PairingFailed, 'the time is up');
    expect((pairing.state as PairingFailed).problem, PairingProblem.timedOut);
  });

  test('there are 10 minutes to pick a device, and 2 to compare the code', () {
    fakeAsync((time) {
      final pairing = Pairing(
        identity: pc.identity,
        ownPort: () => 1,
        onPaired: (_) {},
      )..open();
      time.elapse(const Duration(minutes: 9, seconds: 59));
      expect(pairing.isOpen, isTrue);

      // The user picks it on the other device at the last moment.
      Call call(Map<String, Object?> body) => Call(
        deviceId: null,
        from: InternetAddress.loopbackIPv4,
        body: Fields(body),
      );
      final nonce = '1' * 64;
      final started = PairStarted.fromJson(
        Fields(
          pairing
              .onStart(
                call(
                  PairStart(
                    certificate: derFromPem(mac.identity.certificatePem),
                    name: 'Test Mac',
                    port: 1,
                    commitment: pairingCommitment(
                      initiatorId: mac.identity.deviceId,
                      responderId: pc.identity.deviceId,
                      initiatorNonce: nonce,
                    ),
                  ).toJson(),
                ),
              )
              .body,
        ),
      );
      final session = started.session;
      pairing.onReveal(
        call(PairReveal(session: session, nonce: nonce).toJson()),
      );
      final isWaiting = PairAnswer(session: session, answer: .waiting);
      for (var seconds = 0; seconds < 120; seconds += 5) {
        expect(pairing.state, isA<PairingCompare>());
        pairing.onAnswer(call(isWaiting.toJson()));
        time.elapse(const Duration(seconds: 5));
      }
      expect(
        pairing.state,
        isA<PairingFailed>().having(
          (state) => state.problem,
          'problem',
          PairingProblem.timedOut,
        ),
      );
    });
  });

  // Worked out with a few lines of Python, see docs/PROTOCOL.md.
  test('the code is what the protocol says', () {
    final a = 'aa' * 32;
    final b = 'bb' * 32;
    final nonceA = '01' * 32;
    expect(
      pairingCommitment(initiatorId: a, responderId: b, initiatorNonce: nonceA),
      '982cbb33a1e4f53fbe7cb36095377d1b2049529f11a7806cb4762ef921648187',
    );
    String code(String nonceB) => pairingCode(
      initiatorId: a,
      responderId: b,
      initiatorNonce: nonceA,
      responderNonce: nonceB,
    );
    expect(code('02' * 32), '185107');
    expect(code('6'.padLeft(64, '0')), '009038');
  });

  test('a short network problem while comparing changes nothing', () async {
    final cable = await Cable.to(pc.endpoint);
    addTearDown(cable.dispose);
    mac.node.pairing.open();
    pc.node.pairing.open();
    unawaited(mac.node.pairing.connect([cable.endpoint]));
    await bothShowACode(mac, pc);
    final problems = <PairingFailed>[];
    for (final device in [mac, pc]) {
      device.node.pairing.changes.listen((state) {
        if (state is PairingFailed) problems.add(state);
      });
    }

    cable.unplug();
    mac.node.pairing.answer(same: true);
    pc.node.pairing.answer(same: true);
    await settle();
    expect(mac.node.peers, isEmpty);
    cable.plugIn();
    await until(
      () => mac.node.peers.isNotEmpty && pc.node.peers.isNotEmpty,
      'they are paired',
    );
    expect(problems, isEmpty);
  });
}
