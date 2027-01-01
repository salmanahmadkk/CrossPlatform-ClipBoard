// Spike D: Bonjour/mDNS discovery with the real OS service.
//
// Run: `flutter test integration_test -d macos` (or `-d windows`).
// On macOS 15+ the first run shows a "find devices on your local network"
// prompt: click Allow, or discovery stays empty and the test times out.
import 'dart:io';

import 'package:clip_app/src/discovery.dart';
import 'package:clip_core/clip_core.dart';
import 'package:flutter/foundation.dart';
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

  Future<NearbyDevice> waitFor(
    DeviceDiscovery discovery,
    String name, {
    Duration limit = const Duration(seconds: 60),
  }) => discovery.devices
      .map((list) => list.where((d) => d.instanceName == name))
      .firstWhere((matches) => matches.isNotEmpty)
      .then((matches) => matches.first)
      .timeout(
        limit,
        onTimeout: () =>
            fail('Not found within ${limit.inSeconds} s. $_permissionHint'),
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

  // Cross-device check, skipped unless PEER is set. Start it on two devices on
  // the same network at about the same time, each with the other one's name:
  //   flutter test integration_test -d macos \
  //     --dart-define=ME=cpclip-mac --dart-define=PEER=cpclip-pc
  //   flutter test integration_test -d windows \
  //     --dart-define=ME=cpclip-pc --dart-define=PEER=cpclip-mac
  const me = String.fromEnvironment('ME');
  const peer = String.fromEnvironment('PEER');
  testWidgets('another device on this network is found', (tester) async {
    final discovery = DeviceDiscovery(instanceName: me.isEmpty ? null : me);
    addTearDown(discovery.stop);
    // The other device may still be building its app.
    final found = waitFor(discovery, peer, limit: const Duration(minutes: 8));
    await start(discovery);

    final device = await found;
    debugPrint(
      'CROSS-DEVICE ${Platform.operatingSystem}: found $peer at '
      '${device.addresses.join(', ')} port ${device.port}',
    );
    expect(device.port, AppIds.defaultPort);
    expect(device.addresses, isNotEmpty);
    // Stay visible long enough for the other device to find this one.
    await Future<void>.delayed(const Duration(seconds: 30));
  }, skip: peer.isEmpty);
}
