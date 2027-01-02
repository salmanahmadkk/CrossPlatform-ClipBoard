import 'dart:async';
import 'dart:io';

import 'package:clip_core/clip_core.dart';
import 'package:clip_platform/clip_platform.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../app_model.dart';
import '../system_clipboard.dart';
import 'android_system.dart';
import 'messages.dart';

/// The app on an Android phone, with or without a screen.
///
/// Kotlin starts it together with the process (DartSide.kt): when the user
/// opens the app or taps "Send clipboard", and also in the background, after a
/// restart of the phone.
class AndroidPhone extends ChangeNotifier {
  AndroidPhone({
    this._system = const AndroidSystem(),
    SystemClipboard? clipboard,
  }) : _clipboard = clipboard ?? SystemClipboard();

  static const rules = SyncRules(
    // Android hands a copy from app to app in one piece of up to 1 MB, and
    // every character takes 2 bytes.
    maxCharacters: 250000,
    seesEveryCopy: false,
  );

  final AndroidSystem _system;
  final SystemClipboard _clipboard;
  final _skipped = <SetupStep>{};
  late Surroundings _surroundings;
  ServiceStatus? _shown;
  AppModel? _model;
  Object? _error;
  PhoneSetup? _setup;

  /// Null while it is starting, or if that has failed.
  AppModel? get model => _model;

  /// Why it could not start.
  Object? get error => _error;

  bool get canAddTile => _setup?.canAddTile ?? false;

  /// What the user should do next, so that everything works. Nothing makes
  /// sense before there is a paired device.
  SetupStep? get nextStep {
    final setup = _setup;
    if (setup == null || (_model?.node.peers.isEmpty ?? true)) return null;
    return SetupStep.values
        .where((step) => !setup.done.contains(step) && !_skipped.contains(step))
        .firstOrNull;
  }

  /// [port] and [address] are only for tests.
  Future<void> start({
    int port = AppIds.defaultPort,
    InternetAddress? address,
  }) async {
    try {
      final (:name, :folder, :surroundings) = await _system.start();
      _surroundings = surroundings;
      final store = DeviceStore(Directory(folder));
      final node = ClipNode(
        identity: store.loadOrCreateIdentity(name),
        store: store,
        clipboard: _clipboard,
        rules: rules,
        log: kDebugMode ? debugPrint : null,
      );
      final model = AppModel(node, watchesNetwork: false)
        ..networkChanged(hasNetwork: surroundings.hasNetwork)
        ..isDiscoverable = surroundings.isScreenOn;
      await model.start(port: port, address: address);
      _model = model..addListener(_onModelChange);
      _onModelChange();
    } on Object catch (error, stackTrace) {
      debugPrint('The app could not start: $error\n$stackTrace');
      _error = error;
    }
    notifyListeners();
    await _system.ready(_onCall);
    await refresh();
  }

  Future<Object?> _onCall(MethodCall call) async {
    switch (call.method) {
      case 'send':
        return send(
          ClipboardEvent.fromMap(call.arguments as Map<Object?, Object?>),
        );
      case 'pause':
        _model?.paused = call.arguments as bool;
      case 'surroundings':
        _onSurroundings(
          Surroundings.fromMap(call.arguments as Map<Object?, Object?>),
        );
      default:
        throw MissingPluginException(call.method);
    }
    return null;
  }

  /// Sends what is on the clipboard now, and returns what to tell the user.
  Future<String> sendClipboard() async => send(await _clipboard.look());

  /// Sends [clip] to the paired devices, and returns what to tell the user.
  Future<String> send(ClipboardEvent clip) async {
    final model = _model;
    if (model == null) return 'The app can’t start. Open it to see why.';
    if (clip.error != null) {
      return 'Android did not show the clipboard to the app. Try again.';
    }
    final report = await model.node.sendNow(SystemClipboard.toCopy(clip));
    final isLost =
        report.results.isNotEmpty &&
        report.results.every((result) => result.result == null);
    return isLost && !_surroundings.hasNetwork
        ? 'Not sent yet: this device is not on Wi-Fi'
        : describeSending(report);
  }

  void _onSurroundings(Surroundings now) {
    final before = _surroundings;
    _surroundings = now;
    final model = _model;
    if (model == null) return;
    model.isDiscoverable = now.isScreenOn;
    if (now.hasNetwork != before.hasNetwork ||
        !setEquals(now.addresses, before.addresses)) {
      model.networkChanged(hasNetwork: now.hasNetwork);
    } else if (now.isScreenOn && !before.isScreenOn) {
      // The phone may have slept for a while, and then its connections are
      // dead. This also tells the others to send what they have for it.
      model.node.reconnect();
    }
  }

  /// Keeps the background service and its notification up to date.
  void _onModelChange() {
    final model = _model!;
    final status = (
      isPaired: model.node.peers.isNotEmpty,
      isPaused: model.paused,
      title: switch (model.lastCopy?.event) {
        _ when model.paused => 'Sharing is paused',
        // Never the text itself: it would show on the lock screen.
        ClipReceived(:final device) =>
          'Text from ${device.name}, ready to paste',
        _ => 'Sharing is on',
      },
      text: model.paused
          ? 'Nothing goes out, and nothing comes in.'
          : 'Copied something? Tap here to send it.',
    );
    if (status == _shown) return;
    if (status.isPaired != _shown?.isPaired) notifyListeners();
    _shown = status;
    unawaited(_system.show(status));
  }

  /// The app is on the screen: shows how things are now.
  Future<void> refresh() {
    _model?.node.checkPeers();
    return _checkSetup();
  }

  Future<void> _checkSetup() async {
    _setup = await _system.setup();
    notifyListeners();
  }

  /// Opens Android's own question for [step].
  Future<void> ask(SetupStep step) async {
    await _system.ask(step);
    await _checkSetup();
  }

  /// Doesn't offer [step] any more, until the next start of the app.
  void skip(SetupStep step) {
    _skipped.add(step);
    notifyListeners();
  }
}
