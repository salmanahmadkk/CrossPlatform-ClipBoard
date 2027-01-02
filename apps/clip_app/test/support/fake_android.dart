import 'dart:async';

import 'package:clip_app/src/android/android_system.dart';
import 'package:clip_core/clip_core.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Stands in for everything that Kotlin does.
class FakeAndroid {
  FakeAndroid(this.folder) {
    _messenger
      ..setMockMethodCallHandler(AndroidSystem.channel, _onCall)
      ..setMockMethodCallHandler(_clipboardMethods, _onClipboardCall)
      ..setMockStreamHandler(
        const EventChannel('clip_platform/events'),
        MockStreamHandler.inline(
          onListen: (_, sink) {
            _clipboardSink = sink;
          },
        ),
      );
  }

  static const _clipboardMethods = MethodChannel('clip_platform/methods');
  static TestDefaultBinaryMessenger get _messenger =>
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  final String folder;

  bool isScreenOn = true;
  List<String> addresses = ['192.0.2.9'];
  final done = <String>{};
  bool canAddTile = true;

  /// What Dart has asked for, apart from the clipboard.
  final calls = <String>[];

  /// The background service and its notification.
  Map<Object?, Object?>? service;
  bool isReady = false;

  /// What is on the clipboard. Null if it is empty.
  Map<String, Object?>? clip;
  MockStreamHandlerEventSink? _clipboardSink;

  void dispose() {
    _messenger
      ..setMockMethodCallHandler(AndroidSystem.channel, null)
      ..setMockMethodCallHandler(_clipboardMethods, null);
  }

  Map<String, Object?> get _surroundings => {
    'isScreenOn': isScreenOn,
    'hasNetwork': addresses.isNotEmpty,
    'addresses': addresses,
  };

  Future<Object?> _onCall(MethodCall call) async {
    switch (call.method) {
      case 'start':
        return {'name': 'Test phone', 'folder': folder, ..._surroundings};
      case 'ready':
        isReady = true;
      case 'show':
        service = call.arguments as Map<Object?, Object?>;
      case 'setup':
        return {
          for (final step in SetupStep.values)
            step.name: done.contains(step.name),
          'canAddTile': canAddTile,
        };
      case 'addTile':
        // Android answers this one after the user has.
        calls.add(call.method);
        done.add('tile');
      default:
        calls.add(call.method);
    }
    return null;
  }

  Future<Object?> _onClipboardCall(MethodCall call) async {
    switch (call.method) {
      case 'snapshot':
        return clip ?? const <String, Object?>{};
      case 'writeText':
        final arguments = call.arguments as Map<Object?, Object?>;
        clip = textClip(
          arguments['text']! as String,
          clipId: arguments['clipId']! as String,
        );
    }
    return null;
  }

  static Map<String, Object?> textClip(String text, {String? clipId}) => {
    'changeCount': DateTime.now().millisecondsSinceEpoch,
    'copiedAt': DateTime.now().millisecondsSinceEpoch,
    'formats': ['text/plain'],
    'fromSync': clipId != null,
    'clipId': clipId,
    'concealed': false,
    'text': text,
  };

  /// The user has copied [text] in another app, and opens this one.
  void copyAndOpen(String text) {
    clip = textClip(text);
    _clipboardSink!.success(clip);
  }

  /// The user taps the tile. Returns the message that Android shows.
  Future<String> tapTile() async =>
      (await _call('send', clip ?? const <String, Object?>{}))! as String;

  /// The user taps "Pause" or "Resume" in the notification.
  Future<void> pause(bool value) => _call('pause', value);

  /// The phone joined another network, or its screen went on or off.
  Future<void> change({bool? isScreenOn, List<String>? addresses}) {
    this.isScreenOn = isScreenOn ?? this.isScreenOn;
    this.addresses = addresses ?? this.addresses;
    return _call('surroundings', _surroundings);
  }

  /// Calls Dart, the way Kotlin does.
  Future<Object?> _call(String method, Object? argument) {
    assert(isReady, 'Kotlin waits until Dart is ready');
    final answer = Completer<Object?>();
    unawaited(
      _messenger.handlePlatformMessage(
        AndroidSystem.channel.name,
        AndroidSystem.channel.codec.encodeMethodCall(
          MethodCall(method, argument),
        ),
        (data) =>
            answer.complete(AndroidSystem.channel.codec.decodeEnvelope(data!)),
      ),
    );
    return answer.future;
  }
}

/// Pairs two devices that run in this program.
Future<void> pairWith(ClipNode other, ClipNode node) async {
  node.pairing.open();
  other.pairing.open();
  unawaited(node.pairing.connect([Endpoint('127.0.0.1', other.port)]));
  await waitUntil(() => node.pairing.state is PairingCompare, 'the code');
  node.pairing.answer(same: true);
  other.pairing.answer(same: true);
  await waitUntil(() => node.pairing.state is PairingDone, 'pairing is done');
  node.pairing.close();
}

Future<void> waitUntil(bool Function() condition, String what) async {
  final watch = Stopwatch()..start();
  while (!condition()) {
    if (watch.elapsed > const Duration(seconds: 10)) {
      fail('Waited in vain: $what');
    }
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}
