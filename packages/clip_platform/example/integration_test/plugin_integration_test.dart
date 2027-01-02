// The native clipboard watcher and writer, tested against the real system
// clipboard.
//
// Run: `flutter test integration_test -d macos` (or `-d windows`, or an Android
// emulator). The test overwrites the clipboard and restores its text at the
// end.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:clip_platform/clip_platform.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

const marker = 'io.crossp.clipboard.clip-id';

/// A format that password managers add to say "don't record this".
final concealedFormat = Platform.isWindows
    ? 'ExcludeClipboardContentFromMonitorProcessing'
    : Platform.isAndroid
    ? 'android.content.extra.IS_SENSITIVE'
    : 'org.nspasteboard.ConcealedType';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  final clipboard = ClipPlatform();
  String? savedText;

  setUpAll(() async {
    savedText = (await clipboard.snapshot(markerFormat: marker)).text;
  });

  tearDownAll(() async {
    final text = savedText;
    if (text != null) await Clipboard.setData(ClipboardData(text: text));
  });

  /// Starts watching, waits until the native side is listening, runs
  /// [action], then returns the first event after that which matches [where].
  Future<ClipboardEvent> changeAndWait(
    Future<void> Function() action,
    bool Function(ClipboardEvent) where,
  ) async {
    final completer = Completer<ClipboardEvent>();
    var hasStarted = false;
    final subscription = clipboard
        .watch(
          markerFormat: marker,
          pollInterval: const Duration(milliseconds: 100),
        )
        .listen((event) {
          if (hasStarted && where(event) && !completer.isCompleted) {
            completer.complete(event);
          }
        });
    try {
      await Future<void>.delayed(const Duration(milliseconds: 500));
      hasStarted = true;
      await action();
      return await completer.future.timeout(const Duration(seconds: 5));
    } finally {
      await subscription.cancel();
    }
  }

  String unique(String prefix) =>
      '$prefix-${DateTime.now().microsecondsSinceEpoch}';

  testWidgets('a copy made by another app is detected and not marked as ours', (
    tester,
  ) async {
    final value = unique('external');
    final event = await changeAndWait(
      () => Clipboard.setData(ClipboardData(text: value)),
      (e) => e.text == value,
    );
    expect(event.fromSync, isFalse);
    expect(event.concealed, isFalse);
    expect(event.clipId, isNull);
    expect(event.formats, isNotEmpty);
  });

  testWidgets('our own write carries the marker and clip ID', (tester) async {
    final value = unique('synced');
    final event = await changeAndWait(
      () => clipboard.writeText(value, markerFormat: marker, clipId: 'clip-42'),
      (e) => e.text == value,
    );
    expect(event.fromSync, isTrue);
    expect(event.clipId, 'clip-42');

    final snapshot = await clipboard.snapshot(markerFormat: marker);
    expect(snapshot.text, value);
    expect(snapshot.fromSync, isTrue);
  });

  testWidgets('concealed content is flagged and its text is not read', (
    tester,
  ) async {
    final event = await changeAndWait(
      () => clipboard.writeFormats({'text': 'hunter2', concealedFormat: ''}),
      (e) => e.concealed,
    );
    expect(event.text, isNull);
  });

  testWidgets(
    'Android tells when a copy was made, and hides it after a while',
    (tester) async {
      final before = DateTime.now();
      final value = unique('external');
      final event = await changeAndWait(
        () => Clipboard.setData(ClipboardData(text: value)),
        (e) => e.text == value,
      );
      final delay = event.copiedAt!.difference(before);
      expect(delay, greaterThanOrEqualTo(Duration.zero));
      expect(delay, lessThan(const Duration(seconds: 2)));

      /// What a watcher reports that starts [pause] after a copy.
      Future<List<String?>> reportedAfter(Duration pause) async {
        await Clipboard.setData(ClipboardData(text: unique('before')));
        await Future<void>.delayed(pause);
        final events = <String?>[];
        final subscription = clipboard
            .watch(markerFormat: marker, maxAge: const Duration(seconds: 1))
            .listen((event) => events.add(event.text));
        await Future<void>.delayed(const Duration(milliseconds: 300));
        await subscription.cancel();
        return events;
      }

      expect(await reportedAfter(Duration.zero), [startsWith('before')]);
      expect(await reportedAfter(const Duration(milliseconds: 1200)), isEmpty);
    },
    skip: !Platform.isAndroid,
  );

  // Many Mac apps copy in steps: they clear the clipboard, add the text, and
  // mark it as a password at the very end. macOS only counts the first step.
  group('an app that copies in steps', () {
    /// Lets another program do [steps]. Each one takes a moment.
    Future<void> copyInSteps(
      List<(String format, String value)> steps, {
      required Duration pause,
      int times = 1,
    }) async {
      final seconds = pause.inMilliseconds / 1000;
      final result = await Process.run('osascript', [
        '-l',
        'JavaScript',
        '-e',
        '''
ObjC.import('AppKit');
const board = \$.NSPasteboard.generalPasteboard;
for (let i = 0; i < $times; i++) {
  board.clearContents;
  for (const [format, value] of ${jsonEncode([
          for (final (format, value) in steps) [format, value],
        ])}) {
    delay($seconds);
    board.setStringForType(value, format);
  }
  delay(0.17);
}
''',
      ]);
      if (result.exitCode != 0) fail('${result.stderr}');
    }

    testWidgets('a cleared clipboard is reported, but not at once', (
      tester,
    ) async {
      await Clipboard.setData(ClipboardData(text: unique('external')));
      final watch = Stopwatch()..start();
      await changeAndWait(() async {
        watch.reset();
        await copyInSteps([], pause: Duration.zero);
      }, (e) => e.formats.isEmpty);
      expect(watch.elapsed, greaterThan(const Duration(milliseconds: 900)));
    });

    testWidgets('its text is not missed', (tester) async {
      final value = unique('external');
      await changeAndWait(
        () => copyInSteps([
          ('public.utf8-plain-text', value),
        ], pause: const Duration(milliseconds: 300)),
        (e) => e.text == value,
      );
    });

    testWidgets('its passwords are never read', (tester) async {
      final events = <ClipboardEvent>[];
      final subscription = clipboard
          .watch(
            markerFormat: marker,
            pollInterval: const Duration(milliseconds: 100),
          )
          .listen(events.add);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      // The second time, the text comes late.
      for (final late in [false, true]) {
        await copyInSteps(
          [
            if (late) ('io.crossp.clipboard.test', ''),
            ('public.utf8-plain-text', 'hunter2'),
            (concealedFormat, ''),
          ],
          pause: Duration(milliseconds: late ? 35 : 15),
          times: 20,
        );
      }
      await Future<void>.delayed(const Duration(milliseconds: 300));
      await subscription.cancel();

      expect(events.where((e) => e.concealed), isNotEmpty);
      expect(events.where((e) => e.text != null), isEmpty);
    });
  }, skip: !Platform.isMacOS);

  testWidgets('another app copying the same text again is still reported', (
    tester,
  ) async {
    final value = unique('twice');
    await Clipboard.setData(ClipboardData(text: value));
    final event = await changeAndWait(
      () => Clipboard.setData(ClipboardData(text: value)),
      (e) => e.text == value,
    );
    expect(event.fromSync, isFalse);
  });
}
