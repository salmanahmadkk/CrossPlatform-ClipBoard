import 'dart:async';
import 'dart:io';

import 'package:clip_core/clip_core.dart';
import 'package:flutter/foundation.dart';

import 'discovery.dart';
import 'system_clipboard.dart';

/// Something the user has to change outside the app.
enum SetupProblem {
  /// The phone is in no network that other devices could be in.
  noNetwork,

  /// Devices on the network can't be found. On a Mac, the permission for the
  /// local network is probably missing.
  discovery,

  /// Other devices can't connect to this one. On a computer, its firewall is
  /// probably in the way.
  firewall,
}

/// Something that happened with a clip, and when.
typedef ClipEvent = ({DateTime time, NodeEvent event});

/// Runs this device, and tells the screen when something changes.
class AppModel extends ChangeNotifier {
  AppModel(
    this.node, {
    DeviceDiscovery Function(int port)? newDiscovery,
    this.discoveryPatience = const Duration(seconds: 15),
    this.watchesNetwork = true,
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

  /// Whether to look for network changes. Otherwise, someone has to call
  /// [networkChanged].
  final bool watchesNetwork;

  late final _watcher = NetworkWatcher(onChange: networkChanged);
  StreamSubscription<NodeEvent>? _events;
  DeviceDiscovery? _discovery;
  Future<void> _lastRestart = Future.value();
  Timer? _discoveryCheck;
  bool _stopped = false;
  bool _isDiscoverable = true;
  bool _hasNetwork = true;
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
    // While all devices are connected, nobody needs discovery. And a phone
    // that is the hotspot of the others is not on Wi-Fi itself.
    final allConnected =
        node.peers.isNotEmpty &&
        node.peers.every((peer) => peer.status == .connected);
    if (!_hasNetwork && !allConnected) return .noNetwork;
    if (node.peers.any((peer) => peer.blockedHere)) return .firewall;
    return _discoveryFails && !allConnected ? .discovery : null;
  }

  /// Whether this device can be found, and looks for others. That needs power,
  /// so a phone stops it while its screen is off. The paired devices know each
  /// other's addresses without it.
  set isDiscoverable(bool value) {
    if (value == _isDiscoverable) return;
    _isDiscoverable = value;
    if (_events != null) unawaited(_restartDiscovery());
  }

  /// This device was asleep, or is in another network now.
  void networkChanged({bool hasNetwork = true}) {
    _hasNetwork = hasNetwork;
    notifyListeners();
    if (_events == null) return; // [start] does it all.
    node.reconnect();
    unawaited(_restartDiscovery());
  }

  /// [port] and [address] are only for tests.
  Future<void> start({
    int port = AppIds.defaultPort,
    InternetAddress? address,
  }) async {
    await node.start(port: port, address: address);
    _events = node.events.listen(_onEvent);
    if (watchesNetwork) _watcher.start();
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

  /// Advertises this device again, with its addresses of now.
  Future<void> _restartDiscovery() =>
      // One after the other: a network change often comes in several steps.
      _lastRestart = _lastRestart.then((_) async {
        _discoveryCheck?.cancel();
        await _discovery?.stop();
        _discovery = null;
        if (_stopped || !_isDiscoverable) return;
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
