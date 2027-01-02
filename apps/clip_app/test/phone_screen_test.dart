import 'package:clip_app/src/discovery.dart';
import 'package:clip_app/src/phase0_screen.dart';
import 'package:clip_app/src/phone_checks.dart';
import 'package:clip_core/clip_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('the iPhone', () {
    var results = <Map<String, Object?>>[];

    setUp(() {
      results = [];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            PhoneChecks.channel,
            (call) async => call.method == 'results' ? results : null,
          );
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            SystemChannels.platform_views,
            (call) async => null,
          );
    });

    Future<void> pumpPhone(WidgetTester tester) => tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(platform: .iOS),
        home: Phase0Screen(
          identity: DeviceIdentity.generate(name: 'Test phone'),
          instanceName: 'cpclip-me',
          devices: Stream.value(const [
            NearbyDevice(
              instanceName: 'cpclip-me',
              addresses: ['192.0.2.2'],
              port: 47873,
              protocolVersion: 1,
            ),
            NearbyDevice(
              instanceName: 'cpclip-pc',
              addresses: ['192.0.2.3'],
              port: 47873,
              protocolVersion: 1,
            ),
          ]),
          phoneChecks: const PhoneChecks(),
        ),
      ),
    );

    testWidgets('shows itself and the devices nearby', (tester) async {
      await pumpPhone(tester);
      await tester.pump();
      expect(find.text('Test phone'), findsOneWidget);
      expect(find.text('cpclip-me (this device)'), findsOneWidget);
      expect(find.text('cpclip-pc'), findsOneWidget);
    });

    testWidgets('a clip read while the app was away shows up on return', (
      tester,
    ) async {
      await pumpPhone(tester);
      await tester.pump();
      expect(find.text('Nothing yet'), findsOneWidget);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      results = [
        {
          'trigger': 'Send Clipboard',
          'outcome': 'sensitive',
          'details': 'text/plain · 90 ms',
          'text': null,
        },
        {
          'trigger': 'Send Clipboard',
          'outcome': 'read',
          'details': 'text/plain · 210 ms',
          'text': 'an address',
        },
      ];
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();

      expect(find.text('Nothing yet'), findsNothing);
      expect(find.text('an address'), findsOneWidget);
      expect(find.text('Send Clipboard · text/plain · 210 ms'), findsOneWidget);
      expect(find.text('sensitive'), findsOneWidget);
    });

    testWidgets('a clip read while the app is on the screen shows up at once', (
      tester,
    ) async {
      await pumpPhone(tester);
      await tester.pump();
      results = [
        {
          'trigger': 'Send Clipboard',
          'outcome': '10 characters',
          'details': 'app on screen',
          'text': 'an address',
        },
      ];
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        PhoneChecks.channel.name,
        PhoneChecks.channel.codec.encodeMethodCall(const MethodCall('changed')),
        (_) {},
      );
      await tester.pump();
      expect(find.text('an address'), findsOneWidget);
    });

    testWidgets('shows the Shortcuts button', (tester) async {
      await pumpPhone(tester);
      await tester.pump();
      expect(find.byType(UiKitView), findsOneWidget);
      expect(find.textContaining('Control Center'), findsOneWidget);
    });
  });

  test('random instance names never contain the device name', () {
    final name = DeviceDiscovery.randomInstanceName();
    expect(name, matches(RegExp(r'^cpclip-[0-9a-f]{8}$')));
  });
}
