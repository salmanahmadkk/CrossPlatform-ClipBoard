import 'package:clip_app/src/discovery.dart';
import 'package:clip_app/src/phase0_screen.dart';
import 'package:clip_app/src/phone_checks.dart';
import 'package:clip_core/clip_core.dart';
import 'package:clip_platform/clip_platform.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('shows this device, nearby devices and clipboard events', (
    tester,
  ) async {
    final identity = DeviceIdentity.generate(name: 'Test Mac');
    await tester.pumpWidget(
      MaterialApp(
        home: Phase0Screen(
          identity: identity,
          instanceName: 'cpclip-me',
          devices: Stream.value(const [
            NearbyDevice(
              instanceName: 'cpclip-me',
              addresses: ['192.168.1.2'],
              port: 47873,
              protocolVersion: 1,
            ),
            NearbyDevice(
              instanceName: 'cpclip-pc',
              addresses: ['192.168.1.3'],
              port: 47873,
              protocolVersion: 1,
            ),
          ]),
          clipboardEvents: Stream.value(const [
            ClipboardEvent(
              changeCount: 1,
              formats: ['public.utf8-plain-text'],
              fromSync: false,
              concealed: false,
              text: 'copied text',
            ),
            ClipboardEvent(
              changeCount: 2,
              formats: ['org.nspasteboard.ConcealedType'],
              fromSync: false,
              concealed: true,
            ),
          ]),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Test Mac'), findsOneWidget);
    expect(find.textContaining(identity.shortId), findsOneWidget);
    expect(find.text('cpclip-me (this device)'), findsOneWidget);
    expect(find.text('cpclip-pc'), findsOneWidget);
    expect(find.text('copied text'), findsOneWidget);
    expect(find.text('(concealed: not read)'), findsOneWidget);
  });

  group('on a phone', () {
    final calls = <String>[];
    var results = <Map<String, Object?>>[];

    setUp(() {
      calls.clear();
      results = [];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(PhoneChecks.channel, (call) async {
            calls.add(call.method);
            return switch (call.method) {
              'results' => results,
              'addTile' => true,
              _ => null,
            };
          });
    });

    Future<void> pumpPhone(WidgetTester tester, TargetPlatform platform) =>
        tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(platform: platform),
            home: Phase0Screen(
              identity: DeviceIdentity.generate(name: 'Test phone'),
              instanceName: 'cpclip-me',
              devices: const Stream.empty(),
              phoneChecks: const PhoneChecks(),
            ),
          ),
        );

    testWidgets('a clip read while the app was away shows up on return', (
      tester,
    ) async {
      await pumpPhone(tester, TargetPlatform.android);
      await tester.pump();
      expect(find.text('Nothing yet'), findsOneWidget);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      results = [
        {
          'trigger': 'tile',
          'outcome': 'sensitive',
          'details': 'text/plain · 90 ms',
          'text': null,
        },
        {
          'trigger': 'tile',
          'outcome': 'read',
          'details': 'text/plain · 210 ms',
          'text': 'an address',
        },
      ];
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();

      expect(find.text('Nothing yet'), findsNothing);
      expect(find.text('an address'), findsOneWidget);
      expect(find.text('tile · text/plain · 210 ms'), findsOneWidget);
      expect(find.text('sensitive'), findsOneWidget);
    });

    testWidgets('the Android buttons reach the native side', (tester) async {
      await pumpPhone(tester, TargetPlatform.android);
      await tester.tap(find.text('Add the tile'));
      await tester.tap(find.text('Show the notification'));
      expect(calls, containsAll(['addTile', 'showNotification']));
    });

    testWidgets('a clip read while the app is on the screen shows up at once', (
      tester,
    ) async {
      await pumpPhone(tester, TargetPlatform.android);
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

    testWidgets('iPhone shows the Shortcuts button instead of the tile', (
      tester,
    ) async {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform_views,
        (call) async => null,
      );
      await pumpPhone(tester, TargetPlatform.iOS);
      await tester.pump();
      expect(find.byType(UiKitView), findsOneWidget);
      expect(find.text('Add the tile'), findsNothing);
      expect(find.textContaining('Control Center'), findsOneWidget);
    });
  });

  test('random instance names never contain the device name', () {
    final name = DeviceDiscovery.randomInstanceName();
    expect(name, matches(RegExp(r'^cpclip-[0-9a-f]{8}$')));
  });
}
