import 'dart:async';
import 'dart:io';

import 'package:clip_core/clip_core.dart';
import 'package:flutter/foundation.dart';

import 'discovery.dart';
import 'system_clipboard.dart';

/// Something the user has to change outside the app.
enum SetupProblem {
  /// Devices on the network can't be found. On a Mac, the permission for the
  /// local network is probably missing.
  discovery,

  /// The firewall of this computer doesn't let other devices in.
  firewall,
}

/// Something that happened with a clip, and when.
typedef ClipEvent = ({DateTime time, NodeEvent event});

/// Runs this computer as a device, and tells the screen when something
/// changes.
class AppModel extends ChangeNotifier {
  AppModel(
    this.node, {
    DeviceDiscovery Function(int port)? newDiscovery,
    this.discoveryPatience = const Duration(seconds: 15),
  }) : _newDiscovery = newDiscovery ?? ((port) => DeviceDiscovery(port: port));

  /// Opens the device that lives on this computer, and starts it.
  static Future<AppModel> open() async {
    final store = DeviceStore(storageFolder());
    final node = ClipNode(
      identity: store.loadOrCreateIdentity(await _computerName()),
      store: store,
      clipboard: SystemClipboard(),
      log: kDebugMode ? debugPrint : null,
    );
    final model = AppModel(node);
    await model.start();
    return model;
  }

  final ClipNode node;
  final DeviceDiscovery Function(int port) _newDiscovery;

  /// How long to wait for our own advertisement to come back to us.
  final Duration discoveryPatience;

  late final _watcher = NetworkWatcher(onChange: _onNetworkChange);
  StreamSubscription<NodeEvent>? _events;
  DeviceDiscovery? _discovery;
  Future<void> _lastRestart = Future.value();
  Timer? _discoveryCheck;
  bool _stopped = false;
  bool _discoveryFails = false;
  final _lastExchanges = <String, ClipEvent>{};
  ClipEvent? _lastCopy;

  bool get paused => node.paused;
  set paused(bool value) {
    node.paused = value;
    notifyListeners();
  }

  /// What is on the clipboard of this computer, as far as we know: a copy made
  /// here ([CopyShared] or [CopyKept]), or one that came from another device
  /// ([ClipReceived]).
  ClipEvent? get lastCopy => _lastCopy;

  /// The last clip that went to a device or came from it.
  ClipEvent? lastExchangeWith(String deviceId) => _lastExchanges[deviceId];

  SetupProblem? get problem {
    if (node.peers.any((peer) => peer.blockedHere)) return .firewall;
    // While all devices are connected, nobody needs discovery.
    final allConnected =
        node.peers.isNotEmpty &&
        node.peers.every((peer) => peer.status == .connected);
    return _discoveryFails && !allConnected ? .discovery : null;
  }

  /// [port] and [address] are only for tests.
  Future<void> start({
    int port = AppIds.defaultPort,
    InternetAddress? address,
  }) async {
    await node.start(port: port, address: address);
    _events = node.events.listen(_onEvent);
    _watcher.start();
    unawaited(_restartDiscovery());
  }

  void forget(String deviceId) {
    _lastExchanges.remove(deviceId);
    node.forget(deviceId);
  }

  void _onEvent(NodeEvent event) {
    final now = (time: DateTime.now(), event: event);
    if (event
        case ClipSent(:final device) ||
            ClipNotSent(:final device) ||
            ClipReceived(:final device)) {
      _lastExchanges[device.id] = now;
    }
    if (event
        case CopyShared() ||
            CopyKept() ||
            ClipReceived(result: .applied || .duplicate)) {
      _lastCopy = now;
    }
    notifyListeners();
  }

  void _onNetworkChange() {
    node.reconnect();
    unawaited(_restartDiscovery());
  }

  /// Advertises this device again, with its addresses of now.
  Future<void> _restartDiscovery() =>
      // One after the other: a network change often comes in several steps.
      _lastRestart = _lastRestart.then((_) async {
        _discoveryCheck?.cancel();
        await _discovery?.stop();
        if (_stopped) return;
        final discovery = _discovery = _newDiscovery(node.port);
        // Everyone sees their own advertisement, if discovery works.
        void check() {
          _discoveryFails = !discovery.current.any(
            (device) => device.instanceName == discovery.instanceName,
          );
          notifyListeners();
        }

        discovery.devices.listen((devices) {
          node.updateNearby(devices);
          if (_discoveryFails) check();
        });
        try {
          // macOS lets it wait until the user has answered its question.
          await discovery.start().timeout(discoveryPatience);
        } on Exception catch (error) {
          debugPrint('Discovery did not start: $error');
        }
        if (!_stopped) _discoveryCheck = Timer(discoveryPatience, check);
      });

  Future<void> stop() async {
    _stopped = true;
    _watcher.stop();
    _discoveryCheck?.cancel();
    await _events?.cancel();
    await _lastRestart;
    await _discovery?.stop();
    await node.stop();
  }
}

/// Where this computer keeps its key and the paired devices.
Directory storageFolder() {
  final environment = Platform.environment;
  return Directory(
    Platform.isWindows
        ? '${environment['LOCALAPPDATA']}\\${AppIds.displayName}'
        : '${environment['HOME']}/Library/Application Support/${AppIds.appId}',
  );
}

/// The name the user gave this computer.
Future<String> _computerName() async {
  if (Platform.isMacOS) {
    // `Platform.localHostname` would be "Annas-MacBook.local".
    final result = await Process.run('scutil', ['--get', 'ComputerName']);
    final name = '${result.stdout}'.trim();
    if (result.exitCode == 0 && name.isNotEmpty) return name;
  }
  return Platform.localHostname;
}
