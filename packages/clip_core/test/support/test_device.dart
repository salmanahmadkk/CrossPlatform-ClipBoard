import 'dart:async';
import 'dart:io';

import 'package:clip_core/clip_core.dart';
import 'package:test/test.dart';

/// A complete device for tests, with its own identity, storage, clipboard and
/// clock. It listens on this computer only.
class TestDevice {
  TestDevice(
    String name, {
    this.rules = const SyncRules(),
    DeviceIdentity? identity,
  }) : identity = identity ?? DeviceIdentity.generate(name: name),
       _folder = Directory.systemTemp.createTempSync('clip_test_');

  final DeviceIdentity identity;
  final SyncRules rules;
  final Directory _folder;
  late final store = DeviceStore(_folder);
  final clipboard = MemoryClipboard();
  final events = <NodeEvent>[];
  final log = <String>[];

  /// How far the clock of this device is off.
  Duration clockError = Duration.zero;

  ClipNode? _node;
  ClipNode get node => _node!;

  /// Everything this device put on its clipboard for others.
  Iterable<String> get received => events
      .whereType<ClipReceived>()
      .where((event) => event.result == ClipResult.applied)
      .map((event) => event.clip.text);

  PeerStatus statusOf(TestDevice other) => node.peers
      .firstWhere((peer) => peer.device.id == other.identity.deviceId)
      .status;

  Future<void> start({int port = 0}) async {
    final node = _node = newNode();
    node.events.listen(events.add);
    await node.start(port: port, address: InternetAddress.loopbackIPv4);
  }

  ClipNode newNode() => ClipNode(
    identity: identity,
    store: store,
    clipboard: clipboard,
    rules: rules,
    retryPauses: const [
      Duration(milliseconds: 20),
      Duration(milliseconds: 50),
      Duration(milliseconds: 100),
    ],
    now: () => DateTime.now().add(clockError),
    log: (message) => log.add('${DateTime.now()} $message'),
  );

  Future<void> stop() async {
    await _node?.stop();
    _node = null;
  }

  Future<void> dispose() async {
    await stop();
    _folder.deleteSync(recursive: true);
  }

  Endpoint get endpoint => Endpoint('127.0.0.1', node.port);

  /// This device as others remember it.
  PairedDevice asPaired({List<Endpoint>? at}) => PairedDevice(
    name: identity.name,
    certificatePem: identity.certificatePem,
    endpoints: at ?? [if (_node != null) endpoint],
  );

  /// Pairs without the code, as if it had been done before the last start.
  void remember(Iterable<PairedDevice> devices) =>
      store.saveDevices([...store.loadDevices(), ...devices]);
}

/// Starts devices that are all paired with each other.
Future<List<TestDevice>> startPaired(List<TestDevice> devices) async {
  for (final device in devices) {
    device.remember([
      for (final other in devices)
        if (!identical(other, device)) other.asPaired(at: const []),
    ]);
    await device.start();
  }
  // Nobody knows an address yet. One hello tells both sides.
  for (final device in devices) {
    for (final peer in device.node.peers) {
      final other = devices.firstWhere(
        (d) => d.identity.deviceId == peer.device.id,
      );
      peer.foundAt(other.endpoint);
    }
  }
  await until(
    () => devices.every(
      (device) => device.node.peers.every((peer) => peer.status == .connected),
    ),
    'all devices are connected',
    details: () => [
      for (final device in devices) ...[
        for (final peer in device.node.peers)
          '${device.identity.name} sees ${peer.device.name} as '
              '${peer.status.name}'
              '${peer.blockedHere ? ', and itself as blocked' : ''}',
        for (final line in device.log) '  $line',
      ],
    ].join('\n'),
  );
  return devices;
}

/// Waits until [condition] is true, and fails the test if it never is.
Future<void> until(
  bool Function() condition,
  String what, {
  Duration limit = const Duration(seconds: 10),
  String Function()? details,
}) async {
  final watch = Stopwatch()..start();
  while (!condition()) {
    if (watch.elapsed > limit) {
      fail(['Waited in vain until $what', ?details?.call()].join('\n'));
    }
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

/// Long enough for a clip to arrive, if it was going to.
Future<void> settle() =>
    Future<void>.delayed(const Duration(milliseconds: 250));
