import 'package:clip_app/src/app_model.dart';
import 'package:clip_app/src/desktop/home_view.dart';
import 'package:clip_app/src/views/device_sheets.dart';
import 'package:clip_app/src/views/sheets.dart';
import 'package:clip_core/clip_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

final _pc = PairedDevice(
  name: 'Test PC',
  certificatePem: DeviceIdentity.generate(name: 'Test PC').certificatePem,
);

Clip _clip(String text) => Clip(
  id: Clip.newId(),
  origin: _pc.id,
  clock: const ClipClock(1),
  text: text,
);

ClipEvent _at1432(NodeEvent event) =>
    (time: DateTime(2027, 1, 1, 14, 32), event: event);

void main() {
  final actions = <String>[];
  setUp(actions.clear);

  Future<void> show(
    WidgetTester tester, {
    bool paused = false,
    List<DeviceRow> devices = const [],
    ClipEvent? lastCopy,
    SetupProblem? problem,
    TargetPlatform platform = .macOS,
  }) => tester.pumpWidget(
    MaterialApp(
      theme: sheetTheme(.light).copyWith(platform: platform),
      home: Scaffold(
        body: HomeView(
          deviceName: 'Test Mac',
          paused: paused,
          devices: devices,
          lastCopy: lastCopy,
          problem: problem,
          onPause: (value) => actions.add('pause $value'),
          onPair: () => actions.add('pair'),
          onRemove: (id) => actions.add('remove $id'),
        ),
      ),
    ),
  );

  DeviceRow row(PeerStatus status, [NodeEvent? event]) => DeviceRow(
    id: 'pc',
    name: 'Test PC',
    status: status,
    lastExchange: event == null ? null : _at1432(event),
  );

  testWidgets('starts with an invitation to pair', (tester) async {
    await show(tester);
    expect(find.text('Test Mac'), findsOneWidget);
    expect(find.text('No other device yet'), findsOneWidget);
    await tester.tap(find.text('Pair a device'));
    expect(actions, ['pair']);
  });

  testWidgets('can pause and resume', (tester) async {
    await show(tester);
    expect(find.text('Sharing is on'), findsOneWidget);
    await tester.tap(find.text('Pause'));
    await show(tester, paused: true);
    expect(find.text('Sharing is paused'), findsOneWidget);
    await tester.tap(find.text('Resume'));
    expect(actions, ['pause true', 'pause false']);
  });

  testWidgets('removes a device only after asking', (tester) async {
    await show(tester, devices: [row(.connected)]);
    Future<void> chooseRemove() async {
      await tester.tap(find.byTooltip('More about Test PC'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove device'));
      await tester.pumpAndSettle();
      expect(find.text('Remove Test PC?'), findsOneWidget);
    }

    await chooseRemove();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(actions, isEmpty);

    await chooseRemove();
    await tester.tap(find.widgetWithText(FilledButton, 'Remove device'));
    await tester.pumpAndSettle();
    expect(actions, ['remove pc']);
  });

  testWidgets('says what is on the clipboard, but never shows it', (
    tester,
  ) async {
    final secret = _clip('hunter2');
    for (final (event, line) in <(NodeEvent, String)>[
      (CopyShared(secret), '7 characters, copied here at 2:32 PM.'),
      (CopyShared(_clip('😀')), '1 character, copied here at 2:32 PM.'),
      (
        ClipReceived(_pc, secret, .applied),
        '7 characters, copied on Test PC at 2:32 PM. Paste with ⌘V.',
      ),
      (
        const CopyKept(.concealed),
        'Your last copy stays here: the app you copied from marked it as '
            'private.',
      ),
      (
        const CopyKept(.noText),
        'Your last copy stays here: only text can be shared for now.',
      ),
      (const CopyKept(.empty), 'The clipboard is empty.'),
    ]) {
      await show(tester, lastCopy: _at1432(event));
      expect(find.text(line), findsOneWidget);
      expect(find.textContaining('hunter2'), findsNothing);
    }
    await show(
      tester,
      lastCopy: _at1432(ClipReceived(_pc, secret, .applied)),
      platform: .windows,
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Paste with Ctrl+V.'), findsOneWidget);
  });

  testWidgets('says how each device is doing', (tester) async {
    final clip = _clip('hello');
    for (final (device, label, line) in [
      (row(.connecting), 'Connecting', 'Nothing shared yet.'),
      (row(.connected), 'Connected', 'Nothing shared yet.'),
      (
        row(.connected, ClipSent(_pc, clip, .applied)),
        'Connected',
        'Got 5 characters from here at 2:32 PM.',
      ),
      (
        row(.connected, ClipReceived(_pc, clip, .applied)),
        'Connected',
        'Sent 5 characters here at 2:32 PM.',
      ),
      (
        row(.connected, ClipSent(_pc, clip, .paused)),
        'Connected',
        'Did not take your copy at 2:32 PM: sharing is paused there.',
      ),
      (row(.offline), 'Not reachable', 'Is it on, and in the same network?'),
      (row(.blockedThere), 'Blocked', 'firewall is probably in the way'),
      (row(.notPairedThere), 'Not paired there', 'Pair the two again'),
    ]) {
      await show(tester, devices: [device]);
      expect(find.text(label), findsOneWidget);
      expect(find.textContaining(line), findsOneWidget);
    }
  });

  testWidgets('explains what to change in the system settings', (tester) async {
    for (final (problem, platform, hint) in const [
      (SetupProblem.firewall, TargetPlatform.windows, 'Windows Security'),
      (SetupProblem.firewall, TargetPlatform.macOS, 'then Firewall'),
      (SetupProblem.discovery, TargetPlatform.windows, 'set to Private'),
      (SetupProblem.discovery, TargetPlatform.macOS, 'Local Network'),
    ]) {
      await show(tester, problem: problem, platform: platform);
      await tester.pumpAndSettle();
      expect(find.textContaining(hint), findsOneWidget);
    }
  });

  testWidgets('fits into a small window with large text', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 480);
    tester.platformDispatcher.textScaleFactorTestValue = 1.6;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    await show(
      tester,
      devices: [
        for (var i = 0; i < 7; i++)
          DeviceRow(
            id: '$i',
            name: 'A device with a rather long name $i',
            status: .notPairedThere,
          ),
      ],
    );
    // A layout that doesn't fit would have thrown.
    await tester.scrollUntilVisible(find.text('Pair a device'), 200);
  });
}
