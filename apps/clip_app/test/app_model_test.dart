// The app's model with a real device behind it. Only the clipboard and the
// discovery service are fakes.
import 'dart:async';
import 'dart:io';

import 'package:bonsoir/bonsoir.dart';
import 'package:clip_app/src/app_model.dart';
import 'package:clip_core/clip_core.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_bonsoir.dart';

void main() {
  late BonsoirPlatformInterface realBonsoir;
  late FakeBonsoir bonsoir;
  late Directory folder;
  late MemoryClipboard clipboard;
  late MemoryClipboard otherClipboard;
  late AppModel model;
  late ClipNode other;

  ClipNode newNode(String name, MemoryClipboard clipboard) {
    final store = DeviceStore(Directory('${folder.path}/$name'));
    return ClipNode(
      identity: store.loadOrCreateIdentity(name),
      store: store,
      clipboard: clipboard,
    );
  }

  setUp(() async {
    realBonsoir = BonsoirPlatformInterface.instance;
    BonsoirPlatformInterface.instance = bonsoir = FakeBonsoir();
    folder = Directory.systemTemp.createTempSync('clip_model_');
    model = AppModel(
      newNode('Test Mac', clipboard = MemoryClipboard()),
      discoveryPatience: const Duration(milliseconds: 100),
    );
    other = newNode('Test PC', otherClipboard = MemoryClipboard());
  });

  tearDown(() async {
    await model.stop();
    await other.stop();
    folder.deleteSync(recursive: true);
    BonsoirPlatformInterface.instance = realBonsoir;
  });

  /// Waits until the model has told its listeners that [condition] is true.
  Future<void> until(bool Function() condition) async {
    if (condition()) return;
    final done = Completer<void>();
    void check() {
      if (condition() && !done.isCompleted) done.complete();
    }

    model.addListener(check);
    await done.future.timeout(const Duration(seconds: 10));
    model.removeListener(check);
  }

  Future<void> send(BonsoirDiscoveryEvent event) async {
    bonsoir.discovery.events.add(event);
    await pumpEventQueue();
  }

  Future<void> start({int port = 0}) async {
    await model.start(port: port, address: InternetAddress.loopbackIPv4);
    await pumpEventQueue();
  }

  Future<void> findOneself() => send(
    BonsoirDiscoveryServiceResolvedEvent(service: bonsoir.advertised.last),
  );

  Future<void> pair() async {
    await other.start(port: 0, address: InternetAddress.loopbackIPv4);
    model.node.pairing.open();
    other.pairing.open();
    unawaited(model.node.pairing.connect([Endpoint('127.0.0.1', other.port)]));
    await until(() => model.node.pairing.state is PairingCompare);
    model.node.pairing.answer(same: true);
    other.pairing.answer(same: true);
    await until(
      () => model.node.peers.any((peer) => peer.status == .connected),
    );
  }

  test('advertises the port that the device really listens on', () async {
    final taken = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(taken.close);
    await start(port: taken.port);
    expect(bonsoir.advertised.single.port, isNot(taken.port));
    expect(bonsoir.advertised.single.port, model.node.port);
  });

  test('pairs, shares copies and remembers what happened', () async {
    await start();
    await pair();
    expect(model.lastCopy, isNull);
    final id = other.identity.deviceId;
    expect(model.lastExchangeWith(id), isNull);

    clipboard.copy('from here');
    await until(() => model.lastExchangeWith(id) != null);
    expect(model.lastCopy!.event, isA<CopyShared>());
    expect(
      model.lastExchangeWith(id)!.event,
      isA<ClipSent>().having((e) => e.result, 'result', ClipResult.applied),
    );
    expect(otherClipboard.text, 'from here');

    otherClipboard.copy('from there');
    await until(() => model.lastCopy!.event is ClipReceived);
    expect(model.lastExchangeWith(id)!.event, isA<ClipReceived>());
    expect(clipboard.text, 'from there');

    clipboard.copy('hunter2', concealed: true);
    await until(() => model.lastCopy!.event is CopyKept);
    expect(otherClipboard.text, 'from there');

    model.paused = true;
    clipboard.copy('private');
    await pumpEventQueue();
    expect((model.lastCopy!.event as CopyKept).reason, KeepReason.paused);

    model.forget(id);
    expect(model.node.peers, isEmpty);
    expect(model.lastExchangeWith(id), isNull);
  });

  test('a clip that comes too late does not count as the last copy', () async {
    await start();
    await pair();
    clipboard.copy('mine');
    await until(() => model.lastExchangeWith(other.identity.deviceId) != null);
    model.paused = true;
    otherClipboard.copy('ignored');
    await until(
      () =>
          model.lastExchangeWith(other.identity.deviceId)!.event
              is ClipReceived,
    );
    expect(model.lastCopy!.event, isA<CopyShared>());
  });

  group('discovery', () {
    test('is fine when the device sees itself', () async {
      await start();
      await findOneself();
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(model.problem, isNull);
    });

    test('without an answer is a problem, until one comes', () async {
      await start();
      await until(() => model.problem == .discovery);
      await findOneself();
      expect(model.problem, isNull);
    });

    test('stops while a phone sleeps, and starts again', () async {
      await start();
      await findOneself();
      model.isDiscoverable = false;
      await pumpEventQueue();
      expect(bonsoir.discovery.isStopped, isTrue);
      expect(bonsoir.broadcast.isStopped, isTrue);
      // A network change does not start it either.
      model.networkChanged();
      await pumpEventQueue();
      expect(bonsoir.searches, 1);
      await pair(); // The others can still connect.

      model.isDiscoverable = true;
      await pumpEventQueue();
      expect(bonsoir.searches, 2);
      expect(bonsoir.discovery.isStopped, isFalse);
      expect(bonsoir.broadcast.isStopped, isFalse);
    });

    test('of a phone without Wi-Fi is not the problem', () async {
      model.networkChanged(hasNetwork: false);
      await start();
      expect(bonsoir.searches, 1);
      expect(model.problem, SetupProblem.noNetwork);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(model.problem, SetupProblem.noNetwork);

      model.networkChanged();
      await pumpEventQueue();
      expect(bonsoir.searches, 2);
      await findOneself();
      expect(model.problem, isNull);
    });

    test('that never starts is a problem, but everything else works', () async {
      bonsoir.permission = Completer();
      await start();
      await until(() => model.problem == .discovery);
      await pair();
      // Nobody needs it while all devices are connected.
      expect(model.problem, isNull);
    });
  });
}
