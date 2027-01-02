import 'package:clip_app/src/system_clipboard.dart';
import 'package:clip_core/clip_core.dart';
import 'package:clip_platform/clip_platform.dart';
import 'package:flutter_test/flutter_test.dart';

/// Stands in for the native side.
class _FakePlatform extends ClipPlatform {
  List<ClipboardEvent> events = const [];
  List<ClipboardEvent> snapshots = [];
  String? written;

  @override
  Stream<ClipboardEvent> watch({
    required String markerFormat,
    Duration pollInterval = Duration.zero,
    Duration maxAge = Duration.zero,
  }) => Stream.fromIterable(events);

  @override
  Future<ClipboardEvent> snapshot({required String markerFormat}) async =>
      snapshots.removeAt(0);

  @override
  Future<void> writeText(
    String text, {
    required String markerFormat,
    required String clipId,
  }) async => written = '$markerFormat=$clipId: $text';
}

ClipboardEvent _event({
  List<String> formats = const ['text'],
  String? text,
  String? clipId,
  bool concealed = false,
  DateTime? copiedAt,
  String? error,
}) => ClipboardEvent(
  changeCount: 1,
  formats: formats,
  fromSync: clipId != null,
  clipId: clipId,
  concealed: concealed,
  text: text,
  copiedAt: copiedAt,
  error: error,
);

void main() {
  late _FakePlatform platform;
  setUp(() => platform = _FakePlatform());

  Future<LocalCopy> read(ClipboardEvent event) {
    platform.events = [event];
    return SystemClipboard(platform: platform, isWindows: true).copies.single;
  }

  test('text is a copy, and our own writes keep their marker', () async {
    final copy = await read(_event(text: 'hello', clipId: 'abc'));
    expect((copy.text, copy.clipId, copy.concealed), ('hello', 'abc', false));
  });

  test('the time of a copy is passed on, if the system tells it', () async {
    final time = DateTime(2027, 1, 1, 14, 32);
    final copy = await read(_event(text: 'hello', copiedAt: time));
    expect(copy.copiedAt, time);
    expect((await read(_event(text: 'hello'))).copiedAt, isNull);
  });

  test('sensitive content is passed on as such', () async {
    final copy = await read(_event(concealed: true));
    expect((copy.text, copy.concealed), (null, true));
  });

  test('a cleared clipboard is empty, an image is not text', () async {
    expect((await read(_event(formats: []))).text, '');
    expect((await read(_event(formats: ['CF_DIB']))).text, isNull);
  });

  test('the name of a copied file is not text', () async {
    for (final format in ['public.file-url', 'CF_HDROP']) {
      final copy = await read(
        _event(formats: ['text', format], text: 'photo.jpg'),
      );
      expect(copy.text, isNull);
    }
  });

  test('looks again while another program holds the clipboard', () async {
    final busy = _event(formats: [], error: 'clipboard_busy');
    platform.snapshots = [busy, busy, _event(text: 'finally')];
    expect((await read(busy)).text, 'finally');
    expect(platform.snapshots, isEmpty);
  });

  test('gives up if the clipboard stays busy', () async {
    final busy = _event(formats: [], error: 'clipboard_busy');
    platform.snapshots = List.filled(10, busy, growable: true);
    expect((await read(busy)).text, isNull);
  });

  test('writes the line ends of each system', () async {
    final clip = Clip(
      id: 'abc',
      origin: 'x',
      clock: const ClipClock(1),
      text: 'one\ntwo\r\nthree',
    );
    await SystemClipboard(platform: platform, isWindows: true).write(clip);
    expect(
      platform.written,
      '${AppIds.clipboardMarkerFormat}=abc: one\r\ntwo\r\nthree',
    );
    await SystemClipboard(platform: platform, isWindows: false).write(clip);
    expect(platform.written, endsWith(': one\ntwo\r\nthree'));
  });
}
