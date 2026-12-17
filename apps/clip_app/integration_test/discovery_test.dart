// Spike D: Bonjour/mDNS discovery with the real OS service.
//
// Run: `flutter test integration_test -d macos` (or `-d windows`).
// On macOS 15+ the first run shows a "find devices on your local network"
// prompt: click Allow, or discovery stays empty and the test times out.
import 'dart:io';

import 'package:clip_app/src/discovery.dart';
import 'package:clip_core/clip_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

const _permissionHint =
    'Discovery did not start. On macOS 15+ and iOS, allow Local Network '
    'access for this app (System Settings > Privacy & Security > Local '
    'Network) and run the test again.';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  Future<void> start(DeviceDiscovery discovery) => discovery.start().timeout(
    const Duration(seconds: 30),
    onTimeout: () => fail(_permissionHint),
  );

  Future<NearbyDevice> waitFor(DeviceDiscovery discovery, String name) =>
      discovery.devices
          .map((list) => list.where((d) => d.instanceName == name))
          .firstWhere((matches) => matches.isNotEmpty)
          .then((matches) => matches.first)
          .timeout(
            const Duration(seconds: 60),
            onTimeout: () => fail('Not found within 60 s. $_permissionHint'),
          );

  testWidgets('this device finds its own advertisement', (tester) async {
    final discovery = DeviceDiscovery();
    addTearDown(discovery.stop);
    final found = waitFor(discovery, discovery.instanceName);
    await start(discovery);

    final device = await found;
    expect(device.port, AppIds.defaultPort);
    expect(device.protocolVersion, AppIds.protocolVersion);
  });

  testWidgets(
    'a service registered by another process is found (macOS dns-sd)',
    (tester) async {
      final discovery = DeviceDiscovery();
      addTearDown(discovery.stop);
      final peerName = DeviceDiscovery.randomInstanceName();
      final found = waitFor(discovery, peerName);

      // `dns-sd -R` registers a service from a separate process, the way
      // another device on the network would appear.
      final peer = await Process.start('dns-sd', [
        '-R',
        peerName,
        AppIds.serviceType,
        'local',
        '4242',
        'v=1',
      ]);
      addTearDown(peer.kill);
      await start(discovery);

      final device = await found;
      expect(device.port, 4242);
      expect(device.protocolVersion, 1);
    },
    skip: !Platform.isMacOS,
  );
}
