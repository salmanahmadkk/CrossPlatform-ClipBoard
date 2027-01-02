import 'dart:async';
import 'dart:io';

import 'package:bonsoir/bonsoir.dart';
import 'package:clip_app/src/android/android_app.dart';
import 'package:clip_app/src/android/android_phone.dart';
import 'package:clip_app/src/android/android_system.dart';
import 'package:clip_app/src/android/phone_home_view.dart';
import 'package:clip_app/src/app_model.dart';
import 'package:clip_app/src/views/device_sheets.dart';
import 'package:clip_app/src/views/sheets.dart';
import 'package:clip_core/clip_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_android.dart';
import 'support/fake_bonsoir.dart';

const _mac = DeviceRow(id: 'mac', name: 'Test Mac', status: .connected);

void main() {
  final actions = <String>[];
  setUp(actions.clear);

  Future<void> show(
    WidgetTester tester, {
    List<DeviceRow> devices = const [_mac],
    bool paused = false,
    ClipEvent? lastCopy,
    SetupProblem? problem,
    SetupStep? nextStep,
    bool canAddTile = true,
    Completer<String>? answer,
  }) => tester.pumpWidget(
    MaterialApp(
      theme: sheetTheme(.light).copyWith(platform: .android),
      home: Scaffold(
        body: PhoneHomeView(
          deviceName: 'Test phone',
          paused: paused,
          devices: devices,
          lastCopy: lastCopy,
          problem: problem,
          nextStep: nextStep,
          canAddTile: canAddTile,
          onPause: (value) => actions.add('pause $value'),
          onPair: () => actions.add('pair'),
          onRemove: (id) => actions.add('remove $id'),
          onSend: () {
            actions.add('send');
            return answer!.future;
          },
          onAsk: (step) => actions.add('ask ${step.name}'),
          onSkip: (step) => actions.add('skip ${step.name}'),
        ),
      ),
    ),
  );

  testWidgets('starts with an invitation to pair, and nothing else', (
    tester,
  ) async {
    await show(tester, devices: const []);
    expect(find.text('No other device yet'), findsOneWidget);
    expect(find.text('Send clipboard'), findsNothing);
    expect(find.text('To send from here'), findsNothing);
    await tester.tap(find.text('Pair a device'));
    expect(actions, ['pair']);
  });

  testWidgets('sends the clipboard, and says what became of it', (
    tester,
  ) async {
    final answer = Completer<String>();
    await show(tester, answer: answer);
    await tester.tap(find.text('Send clipboard'));
    await tester.pump();
    // A second tap must not send it twice.
    await tester.tap(find.text('Send clipboard'), warnIfMissed: false);
    expect(actions, ['send']);

    answer.complete('Sent to Test Mac');
    await tester.pumpAndSettle();
    expect(find.text('Sent to Test Mac'), findsOneWidget);
    await tester.pump(const Duration(seconds: 9));
    expect(find.text('Sent to Test Mac'), findsNothing);
  });

  testWidgets('can not send while sharing is paused', (tester) async {
    await show(tester, paused: true);
    expect(find.text('Send clipboard'), findsNothing);
    await tester.tap(find.text('Resume'));
    expect(actions, ['pause false']);
  });

  testWidgets('says how to paste on a phone', (tester) async {
    final pc = PairedDevice(
      name: 'Test PC',
      certificatePem: DeviceIdentity.generate(name: 'Test PC').certificatePem,
    );
    final clip = Clip(
      id: Clip.newId(),
      origin: pc.id,
      clock: const ClipClock(1),
      text: 'hunter2',
    );
    await show(
      tester,
      lastCopy: (
        time: DateTime(2027, 1, 1, 14, 32),
        event: ClipReceived(pc, clip, .applied),
      ),
    );
    expect(
      find.text(
        '7 characters, copied on Test PC at 2:32 PM. Long-press in a text '
        'field, then tap Paste.',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('hunter2'), findsNothing);
  });

  testWidgets('goes through the setup step by step', (tester) async {
    for (final (step, button) in const [
      (SetupStep.notifications, 'Allow notifications'),
      (SetupStep.background, 'Allow it'),
      (SetupStep.tile, 'Add the tile'),
    ]) {
      await show(tester, nextStep: step);
      await tester.tap(find.widgetWithText(FilledButton, button));
      await tester.tap(find.text('Not now'));
      expect(actions, ['ask ${step.name}', 'skip ${step.name}']);
      actions.clear();
    }
  });

  testWidgets('before Android 13, explains how to add the tile', (
    tester,
  ) async {
    await show(tester, nextStep: .tile, canAddTile: false);
    expect(find.textContaining('Tap the pencil'), findsOneWidget);
    expect(find.text('Add the tile'), findsNothing);
    await tester.tap(find.text('Done'));
    expect(actions, ['skip tile']);
  });

  testWidgets('explains problems with the network', (tester) async {
    for (final (problem, hint) in const [
      (SetupProblem.noNetwork, 'not on Wi-Fi'),
      (SetupProblem.firewall, 'VPN'),
      (SetupProblem.discovery, 'guest Wi-Fi'),
    ]) {
      await show(tester, problem: problem);
      expect(find.textContaining(hint), findsOneWidget);
    }
  });

  testWidgets('fits on a small phone with large text', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 480);
    tester.platformDispatcher.textScaleFactorTestValue = 1.8;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    await show(
      tester,
      answer: Completer()
        ..complete('Sent to Test Mac. Not yet: Test PC does not answer'),
      nextStep: .notifications,
      problem: .discovery,
      devices: [
        for (var i = 0; i < 3; i++)
          DeviceRow(
            id: '$i',
            name: 'A device with a rather long name $i',
            status: .notPairedThere,
          ),
      ],
    );
    // A layout that doesn't fit would have thrown.
    await tester.scrollUntilVisible(find.text('Send clipboard'), 200);
    await tester.ensureVisible(find.text('Send clipboard'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Send clipboard'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Not yet: Test PC'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('To paste here'), 200);
    await tester.pump(const Duration(seconds: 9));
  });

  testWidgets('every button is large enough for a finger', (tester) async {
    final semantics = tester.ensureSemantics();
    await show(tester, nextStep: .notifications);
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    semantics.dispose();
  });

  group('the app', () {
    late BonsoirPlatformInterface realBonsoir;
    late Directory folder;
    late FakeAndroid android;
    late AndroidPhone phone;

    setUp(() {
      realBonsoir = BonsoirPlatformInterface.instance;
      BonsoirPlatformInterface.instance = FakeBonsoir();
      folder = Directory.systemTemp.createTempSync('clip_phone_app_');
      android = FakeAndroid('${folder.path}/phone');
      phone = AndroidPhone();
    });

    tearDown(() {
      android.dispose();
      folder.deleteSync(recursive: true);
      BonsoirPlatformInterface.instance = realBonsoir;
    });

    /// Real connections need real time.
    Future<void> start(WidgetTester tester) => tester.runAsync(
      () => phone.start(port: 0, address: InternetAddress.loopbackIPv4),
    );

    Future<void> settle(WidgetTester tester) async {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
    }

    Future<void> stop(WidgetTester tester) =>
        tester.runAsync(() => phone.model!.stop());

    testWidgets('goes back from pairing with the back button', (tester) async {
      await tester.pumpWidget(AndroidApp(phone));
      await start(tester);
      await tester.pump();
      expect(find.text('Test phone'), findsOneWidget);

      await tester.tap(find.text('Pair a device'));
      await settle(tester);
      expect(find.text('Looking for devices'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await settle(tester);
      expect(find.text('Looking for devices'), findsNothing);
      expect(phone.model!.node.pairing.state, isA<PairingClosed>());
      await stop(tester);
    });

    testWidgets('draws nothing before there is a screen', (tester) async {
      // Forgets the colors from the tests before.
      SystemChrome.handleAppLifecycleStateChanged(.detached);
      final styles = <Object?>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'SystemChrome.setSystemUIOverlayStyle') {
            styles.add(call.arguments);
          }
          return null;
        },
      );
      tester.view.physicalSize = Size.zero;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(AndroidApp(phone));
      await start(tester);
      await tester.pump();
      expect(find.byType(MaterialApp), findsNothing);
      expect(styles, isEmpty);

      tester.view.reset();
      await tester.pump();
      await tester.pump();
      expect(find.text('Test phone'), findsOneWidget);
      // Dark icons on our light background.
      expect(
        styles.last,
        containsPair('statusBarIconBrightness', 'Brightness.dark'),
      );
      await stop(tester);
    });

    testWidgets('asks Android again when it comes back', (tester) async {
      await tester.pumpWidget(AndroidApp(phone));
      await start(tester);
      expect(phone.canAddTile, isTrue);
      android.canAddTile = false;
      tester.binding
        ..handleAppLifecycleStateChanged(.inactive)
        ..handleAppLifecycleStateChanged(.resumed);
      await tester.pump();
      expect(phone.canAddTile, isFalse);
      await stop(tester);
    });

    testWidgets('says why it can not start', (tester) async {
      File('${folder.path}/phone').writeAsStringSync('not a folder');
      await tester.pumpWidget(AndroidApp(phone));
      await start(tester);
      await tester.pump();
      expect(find.text('The app can’t start'), findsOneWidget);
    });
  });
}
