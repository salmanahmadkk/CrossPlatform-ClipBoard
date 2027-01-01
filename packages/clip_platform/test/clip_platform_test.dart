import 'package:clip_platform/clip_platform.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const methods = MethodChannel('clip_platform/methods');
  final calls = <MethodCall>[];

  setUp(() {
    calls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(methods, (call) async {
          calls.add(call);
          if (call.method == 'snapshot') {
            return <String, Object?>{
              'changeCount': 42,
              'formats': [
                'public.utf8-plain-text',
                'io.crossp.clipboard.clip-id',
              ],
              'fromSync': true,
              'concealed': false,
              'clipId': 'clip-1',
              'text': 'hello',
              'sourceApp': 'com.apple.TextEdit',
            };
          }
          return null;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(methods, null);
  });

  test('snapshot parses every field', () async {
    final event = await ClipPlatform().snapshot(markerFormat: 'm');
    expect(calls.single.arguments, {'markerFormat': 'm'});
    expect(event.changeCount, 42);
    expect(event.formats, hasLength(2));
    expect(event.fromSync, isTrue);
    expect(event.concealed, isFalse);
    expect(event.clipId, 'clip-1');
    expect(event.text, 'hello');
    expect(event.sourceApp, 'com.apple.TextEdit');
  });

  test('writeText sends text, marker and clip ID', () async {
    await ClipPlatform().writeText('hi', markerFormat: 'm', clipId: 'c');
    expect(calls.single.method, 'writeText');
    expect(calls.single.arguments, {
      'text': 'hi',
      'markerFormat': 'm',
      'clipId': 'c',
    });
  });

  test('a concealed event without text parses safely', () {
    final event = ClipboardEvent.fromMap(const {
      'changeCount': 1,
      'formats': ['org.nspasteboard.ConcealedType'],
      'concealed': true,
    });
    expect(event.concealed, isTrue);
    expect(event.text, isNull);
    expect(event.fromSync, isFalse);
  });

  test('an empty map gives a harmless event', () {
    final event = ClipboardEvent.fromMap(const {});
    expect(event.changeCount, 0);
    expect(event.formats, isEmpty);
  });
}
