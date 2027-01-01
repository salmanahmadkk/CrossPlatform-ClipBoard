import 'package:clip_app/src/desktop/pairing_view.dart';
import 'package:clip_app/src/desktop/sheets.dart';
import 'package:clip_core/clip_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final actions = <String>[];
  setUp(actions.clear);

  Future<void> show(
    WidgetTester tester,
    PairingState state, {
    List<PairingCandidate> candidates = const [],
    TargetPlatform platform = .macOS,
  }) => tester.pumpWidget(
    MaterialApp(
      theme: sheetTheme(.light).copyWith(platform: platform),
      home: Scaffold(
        body: PairingView(
          computerName: 'Test Mac',
          state: state,
          candidates: candidates,
          ownAddresses: const [
            Endpoint('192.0.2.1', AppIds.defaultPort),
            Endpoint('198.51.100.1', 5000),
          ],
          onConnect: (endpoints) => actions.add('connect $endpoints'),
          onAnswer: (same) => actions.add('same $same'),
          onOpen: () => actions.add('open'),
          onClose: () => actions.add('close'),
        ),
      ),
    ),
  );

  testWidgets('offers the devices that are ready to pair', (tester) async {
    await show(tester, const PairingOpen());
    expect(find.text('Looking for devices'), findsOneWidget);
    expect(find.textContaining('“Test Mac”'), findsOneWidget);

    await show(
      tester,
      const PairingOpen(),
      candidates: const [
        PairingCandidate(
          deviceId: 'pc',
          name: 'Test PC',
          endpoints: [Endpoint('192.0.2.2', 47873)],
        ),
      ],
    );
    expect(find.text('Looking for devices'), findsNothing);
    expect(find.text('Test PC'), findsOneWidget);
    await tester.tap(find.text('Pair'));
    expect(actions, ['connect [192.0.2.2:47873]']);
  });

  testWidgets('takes an address by hand', (tester) async {
    await show(tester, const PairingOpen());
    await tester.tap(find.text('It doesn’t show up'));
    await tester.pump();
    expect(
      find.textContaining('192.0.2.1 or 198.51.100.1:5000'),
      findsOneWidget,
    );

    await tester.enterText(find.byType(TextField), 'my pc');
    await tester.tap(find.text('Pair'));
    await tester.pump();
    expect(find.textContaining('looks like 192.168.1.20'), findsOneWidget);
    expect(actions, isEmpty);

    await tester.enterText(find.byType(TextField), ' 192.0.2.7 ');
    await tester.testTextInput.receiveAction(.done);
    await tester.pump();
    expect(actions, ['connect [192.0.2.7:${AppIds.defaultPort}]']);
    expect(find.textContaining('looks like'), findsNothing);
  });

  testWidgets('shows the code and passes on the answer', (tester) async {
    await show(
      tester,
      const PairingCompare(deviceName: 'Test PC', code: '009038'),
    );
    expect(find.text('009 038'), findsOneWidget);
    expect(find.textContaining('“Test PC”'), findsOneWidget);
    await tester.tap(find.text('Yes, same code'));
    await tester.tap(find.text('No, cancel'));
    expect(actions, ['same true', 'same false']);
  });

  testWidgets('after "yes", waits for the other device', (tester) async {
    await show(
      tester,
      const PairingCompare(
        deviceName: 'Test PC',
        code: '482913',
        confirmedHere: true,
      ),
    );
    expect(find.text('482 913'), findsOneWidget);
    expect(find.text('Yes, same code'), findsNothing);
    expect(find.textContaining('on “Test PC” too'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    expect(actions, ['same false']);
  });

  testWidgets('says when it is done', (tester) async {
    final pc = PairedDevice(
      name: 'Test PC',
      certificatePem: DeviceIdentity.generate(name: 'Test PC').certificatePem,
    );
    await show(tester, PairingDone(pc));
    expect(find.text('Paired with Test PC'), findsOneWidget);
    await tester.tap(find.text('Done'));
    expect(actions, ['close']);
  });

  testWidgets('explains every problem and lets the user try again', (
    tester,
  ) async {
    final explanations = <String>{};
    for (final problem in PairingProblem.values) {
      await show(tester, PairingFailed(problem));
      final texts = tester
          .widgetList<Text>(find.byType(Text))
          .map((text) => text.data!)
          .toList();
      expect(texts.first, 'Not paired');
      explanations.add(texts[1]);
    }
    expect(explanations, hasLength(PairingProblem.values.length));
    // Picking a device and comparing the code have different time limits.
    expect(explanations, isNot(contains(contains('minutes'))));
    await tester.tap(find.text('Try again'));
    await tester.tap(find.text('Close'));
    expect(actions, ['open', 'close']);
  });

  testWidgets('a problem before the code does not end pairing', (tester) async {
    await show(tester, const PairingOpen(problem: .unreachable));
    expect(find.textContaining('Local Network'), findsOneWidget);
    expect(find.text('Looking for devices'), findsOneWidget);

    await show(
      tester,
      const PairingOpen(problem: .unreachable),
      platform: .windows,
    );
    await tester.pump(const Duration(seconds: 1));
    expect(find.textContaining('does not answer'), findsOneWidget);
    expect(find.textContaining('Local Network'), findsNothing);
  });
}
