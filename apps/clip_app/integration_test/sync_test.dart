// The app's model with the real clipboard of this device, paired with a second
// device that lives inside the test. test/desktop_app_test.dart does the same
// through the window.
//
// Run: `flutter test integration_test/sync_test.dart -d macos` (or `-d windows`,
// or an Android emulator: afterwards, the app is gone there). The test
// overwrites the clipboard and restores its text at the end.
import 'dart:async';
import 'dart:io';

import 'package:clip_app/src/android/android_phone.dart';
import 'package:clip_app/src/app_model.dart';
import 'package:clip_app/src/system_clipboard.dart';
import 'package:clip_core/clip_core.dart';
import 'package:clip_platform/clip_platform.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

/// A format that password managers add to say "don't record this".
final concealedFormat = Platform.isWindows
    ? 'ExcludeClipboardContentFromMonitorProcessing'
    : Platform.isAndroid
    ? 'android.content.extra.IS_SENSITIVE'
    : 'org.nspasteboard.ConcealedType';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  final rules = Platform.isAndroid ? AndroidPhone.rules : const SyncRules();

  late Directory folder;
  late MemoryClipboard otherClipboard;
  late ClipNode other;
  late AppModel model;
  int received = 0;
  String? savedText;

  ClipNode newNode(String name, DeviceClipboard clipboard) {
    final store = DeviceStore(
      Directory('${folder.path}${Platform.pathSeparator}$name'),
    );
    return ClipNode(
      identity: store.loadOrCreateIdentity(name),
      store: store,
      clipboard: clipboard,
      rules: rules,
    );
  }

  /// On Windows, another program can have the clipboard open for a moment.
  Future<T> patiently<T>(Future<T> Function() useClipboard) async {
    for (var tries = 1; ; tries++) {
      try {
        return await useClipboard();
      } on PlatformException {
        if (tries == 50) rethrow;
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    }
  }

  Future<String?> clipboardText() => patiently(
    () async => (await Clipboard.getData(Clipboard.kTextPlain))?.text,
  );

  Future<void> copyHere(String text) =>
      patiently(() => Clipboard.setData(ClipboardData(text: text)));

  Future<Duration> waitFor(
    FutureOr<bool> Function() condition,
    String what,
  ) async {
    final watch = Stopwatch()..start();
    while (!await condition()) {
      if (watch.elapsed > const Duration(seconds: 10)) {
        fail('Waited in vain: $what');
      }
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
    return watch.elapsed;
  }

  setUpAll(() async {
    savedText = await clipboardText();
    folder = Directory.systemTemp.createTempSync('clip_sync_');
    other = newNode('Other device', otherClipboard = MemoryClipboard());
    // Only counted: the user may copy something while the test runs.
    other.events.listen((event) {
      if (event is ClipReceived) received++;
    });
    await other.start(port: 0, address: InternetAddress.loopbackIPv4);
    model = AppModel(newNode('This device', SystemClipboard()));
    await model.start(port: 0, address: InternetAddress.loopbackIPv4);

    final pairing = model.node.pairing..open();
    other.pairing.open();
    unawaited(pairing.connect([Endpoint('127.0.0.1', other.port)]));
    await waitFor(() => pairing.state is PairingCompare, 'the code');
    expect(
      (pairing.state as PairingCompare).code,
      (other.pairing.state as PairingCompare).code,
    );
    pairing.answer(same: true);
    other.pairing.answer(same: true);
    await waitFor(() => pairing.state is PairingDone, 'pairing is done');
  });

  tearDownAll(() async {
    await model.stop();
    await other.stop();
    folder.deleteSync(recursive: true);
    if (savedText case final text?) await copyHere(text);
  });

  // These are widget tests because Android gives no focus to an app that hasn't
  // drawn anything, and without focus it can't see the clipboard.

  String words(int i) => 'clip-test-$i-${DateTime.now().microsecond}';

  void report(String direction, List<Duration> delays) {
    final ms = [for (final delay in delays) delay.inMilliseconds]..sort();
    final median = ms[ms.length ~/ 2];
    debugPrint(
      'DELAY ${Platform.operatingSystem} $direction: median $median ms, '
      'longest ${ms.last} ms, n=${ms.length}',
    );
    expect(median, lessThan(300));
  }

  testWidgets('copies get to the other device, and only once', (_) async {
    final delays = <Duration>[];
    final before = received;
    for (var i = 0; i < 20; i++) {
      final text = words(i);
      await copyHere(text);
      delays.add(await waitFor(() => otherClipboard.text == text, 'copy $i'));
      // Not always at the same moment between two looks at the clipboard.
      await Future<void>.delayed(Duration(milliseconds: 37 * i % 200));
    }
    report('from this device', delays);
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect(received - before, 20);
  });

  testWidgets('copies from the other device can be pasted, and stay', (
    _,
  ) async {
    final delays = <Duration>[];
    final before = received;
    for (var i = 0; i < 20; i++) {
      final text = words(i);
      otherClipboard.copy(text);
      delays.add(
        await waitFor(
          () async => await clipboardText() == text,
          'copy $i on the clipboard of this device',
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    report('to this device', delays);
    // Nothing bounces back.
    await Future<void>.delayed(const Duration(seconds: 1));
    expect(received - before, 0);
  });

  testWidgets('long and unusual text arrives unchanged', (_) async {
    for (final text in [
      'ünïcödé 😀 \t tab\nsecond line\n',
      'x' * rules.maxCharacters,
    ]) {
      await copyHere(text);
      final there = await waitFor(
        () => otherClipboard.text == text,
        '${text.length} characters',
      );
      // Something else in between, or it would already be there.
      await copyHere(words(0));
      await waitFor(() => otherClipboard.text != text, 'the next copy');

      otherClipboard.copy(text);
      final expected = Platform.isWindows
          ? text.replaceAll('\n', '\r\n')
          : text;
      final back = await waitFor(
        () async => await clipboardText() == expected,
        '${text.length} characters on the way back',
      );
      debugPrint(
        'DELAY ${Platform.operatingSystem} ${text.length} characters: '
        '${there.inMilliseconds} ms there, ${back.inMilliseconds} ms back',
      );
    }
  });

  testWidgets('a password stays here', (_) async {
    final before = received;
    await ClipPlatform().writeFormats({'text': 'hunter2', concealedFormat: ''});
    await waitFor(
      () => model.lastCopy?.event is CopyKept,
      'the app has noticed the copy',
    );
    expect((model.lastCopy!.event as CopyKept).reason, KeepReason.concealed);
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect(received, before);
  });
}
