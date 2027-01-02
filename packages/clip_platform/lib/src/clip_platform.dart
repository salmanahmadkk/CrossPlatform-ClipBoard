import 'package:flutter/services.dart';

import 'clipboard_event.dart';

/// Access to the system clipboard: change events, snapshots and writes.
class ClipPlatform {
  ClipPlatform({MethodChannel? methodChannel, EventChannel? eventChannel})
    : _methods = methodChannel ?? const MethodChannel('clip_platform/methods'),
      _events = eventChannel ?? const EventChannel('clip_platform/events');

  final MethodChannel _methods;
  final EventChannel _events;

  /// Clipboard changes. Listening starts the native watcher and cancelling
  /// stops it. Only changes after the native side starts are reported.
  ///
  /// Android hides all changes from an app without input focus. When the app
  /// gets the focus, the last one is reported, unless it is older than
  /// [maxAge].
  ///
  /// [markerFormat] is the private format that marks clips this app wrote.
  /// [pollInterval] only matters on macOS, which has no change event.
  Stream<ClipboardEvent> watch({
    required String markerFormat,
    Duration pollInterval = const Duration(milliseconds: 300),
    Duration maxAge = const Duration(minutes: 2),
  }) => _events
      .receiveBroadcastStream({
        'markerFormat': markerFormat,
        'pollIntervalMs': pollInterval.inMilliseconds,
        'maxAgeMs': maxAge.inMilliseconds,
      })
      .map((event) => ClipboardEvent.fromMap(event as Map<Object?, Object?>));

  /// Reads the current clipboard once.
  Future<ClipboardEvent> snapshot({required String markerFormat}) async {
    final map = await _methods.invokeMapMethod<Object?, Object?>('snapshot', {
      'markerFormat': markerFormat,
    });
    return ClipboardEvent.fromMap(map ?? const {});
  }

  /// Replaces the clipboard with [text], marked with [clipId] so the watcher
  /// reports the change with `fromSync: true`.
  Future<void> writeText(
    String text, {
    required String markerFormat,
    required String clipId,
  }) => _methods.invokeMethod<void>('writeText', {
    'text': text,
    'markerFormat': markerFormat,
    'clipId': clipId,
  });

  /// Replaces the clipboard with raw string values keyed by platform format
  /// name. The key `text` means the platform's plain-text format. For tests
  /// and diagnostics.
  Future<void> writeFormats(Map<String, String> formats) =>
      _methods.invokeMethod<void>('writeFormats', {'formats': formats});
}
