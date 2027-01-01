// How DeviceDiscovery turns Bonjour/mDNS events into the list of devices.
// Uses a fake in place of the native service, so each platform's order of
// events can be replayed anywhere.
import 'dart:async';

import 'package:bonsoir/bonsoir.dart';
import 'package:clip_app/src/discovery.dart';
import 'package:clip_core/clip_core.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_bonsoir.dart';

void main() {
  late BonsoirPlatformInterface realBonsoir;
  late FakeBonsoir bonsoir;
  late DeviceDiscovery discovery;
  late List<List<NearbyDevice>> emitted;

  setUp(() async {
    realBonsoir = BonsoirPlatformInterface.instance;
    BonsoirPlatformInterface.instance = bonsoir = FakeBonsoir();
    discovery = DeviceDiscovery(instanceName: 'cpclip-me');
    emitted = [];
    discovery.devices.listen(emitted.add);
    await discovery.start();
  });

  tearDown(() async {
    await discovery.stop();
    BonsoirPlatformInterface.instance = realBonsoir;
  });

  /// The other device as the native side reports it. Port 0 and no addresses
  /// mean "found, but not resolved yet".
  BonsoirService pc({int port = 0, String version = '1'}) => BonsoirService(
    name: 'cpclip-pc',
    type: AppIds.serviceType,
    port: port,
    hostAddresses: port == 0 ? const [] : const ['192.168.1.3'],
    attributes: {'v': version},
  );

  Future<void> send(BonsoirDiscoveryEvent event) async {
    bonsoir.discovery.events.add(event);
    await pumpEventQueue();
  }

  test('a device is listed only once its port is known', () async {
    // Windows sends "updated" for repeated announcements, and those can
    // arrive before the service is resolved.
    await send(BonsoirDiscoveryServiceFoundEvent(service: pc()));
    expect(bonsoir.discovery.resolveRequests, ['cpclip-pc']);
    await send(BonsoirDiscoveryServiceUpdatedEvent(service: pc()));
    expect(discovery.current, isEmpty);
    expect(emitted, isEmpty);

    await send(BonsoirDiscoveryServiceResolvedEvent(service: pc(port: 47873)));
    expect(discovery.current.single.port, 47873);
    expect(discovery.current.single.addresses, ['192.168.1.3']);
    expect(emitted, hasLength(1));
  });

  test('an update after resolving refreshes the device', () async {
    await send(BonsoirDiscoveryServiceResolvedEvent(service: pc(port: 47873)));
    await send(
      BonsoirDiscoveryServiceUpdatedEvent(
        service: pc(port: 47874, version: '2'),
      ),
    );
    expect(discovery.current.single.port, 47874);
    expect(discovery.current.single.protocolVersion, 2);
  });

  test('a device that leaves is removed', () async {
    await send(BonsoirDiscoveryServiceResolvedEvent(service: pc(port: 47873)));
    await send(BonsoirDiscoveryServiceLostEvent(service: pc()));
    expect(discovery.current, isEmpty);
    expect(emitted.last, isEmpty);
  });

  test('a late listener gets the devices found so far', () async {
    // On iPhone, a shortcut can start the app in the background. The screen
    // is built when the user opens the app, long after discovery is done.
    await send(BonsoirDiscoveryServiceResolvedEvent(service: pc(port: 47873)));

    final late = <List<NearbyDevice>>[];
    discovery.devices.listen(late.add);
    await pumpEventQueue();
    expect(late.single.single.instanceName, 'cpclip-pc');

    await send(BonsoirDiscoveryServiceLostEvent(service: pc()));
    expect(late.last, isEmpty);
  });

  test(
    'nothing keeps running if it is stopped while it still starts',
    () async {
      final permission = bonsoir.permission = Completer();
      final late = DeviceDiscovery();
      final started = late.start();
      final broadcast = bonsoir.broadcast;
      final searches = bonsoir.searches;
      await late.stop();
      expect(broadcast.isStopped, isFalse);

      permission.complete();
      await started;
      expect(broadcast.isStopped, isTrue);
      expect(bonsoir.searches, searches);
    },
  );
}
