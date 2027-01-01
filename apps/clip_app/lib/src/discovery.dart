import 'dart:async';
import 'dart:math';

import 'package:bonsoir/bonsoir.dart';
import 'package:clip_core/clip_core.dart';

/// A device advertising CrossPlatform ClipBoard on the local network.
class NearbyDevice {
  const NearbyDevice({
    required this.instanceName,
    required this.addresses,
    required this.port,
    this.hostname,
    this.protocolVersion,
  });

  /// Random per-launch name from the advertisement (not the user's name).
  final String instanceName;
  final List<String> addresses;
  final String? hostname;
  final int port;
  final int? protocolVersion;
}

/// Advertises this device and finds others with Bonjour/mDNS (Spike D).
///
/// The advertisement holds only a random per-launch name and the protocol
/// version: never the user's device name or long-term device ID. Devices
/// learn who is who later, over TLS with pinned keys.
class DeviceDiscovery {
  DeviceDiscovery({String? instanceName, this.port = AppIds.defaultPort})
    : instanceName = instanceName ?? randomInstanceName();

  /// The name this device advertises.
  final String instanceName;

  /// The port this device advertises.
  final int port;

  final _devices = <String, NearbyDevice>{};
  final _controller = StreamController<List<NearbyDevice>>.broadcast();
  BonsoirBroadcast? _broadcast;
  BonsoirDiscovery? _discovery;
  StreamSubscription<BonsoirDiscoveryEvent>? _subscription;

  /// The current list of devices whenever it changes (this device included,
  /// which proves the advertisement works).
  ///
  /// A new listener first gets the devices found so far: on iPhone, a shortcut
  /// can start the app in the background, long before there is a screen.
  Stream<List<NearbyDevice>> get devices => Stream.multi((listener) {
    if (_devices.isNotEmpty) listener.add(current);
    final changes = _controller.stream.listen(
      listener.add,
      onDone: listener.close,
    );
    listener.onCancel = changes.cancel;
  });

  List<NearbyDevice> get current => List.unmodifiable(_devices.values);

  static String randomInstanceName() {
    final random = Random.secure();
    final hex = List.generate(
      4,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    return 'cpclip-$hex';
  }

  Future<void> start() async {
    final broadcast = BonsoirBroadcast(
      service: BonsoirService(
        name: instanceName,
        type: AppIds.serviceType,
        port: port,
        attributes: {'v': '${AppIds.protocolVersion}'},
      ),
    );
    await broadcast.initialize();
    await broadcast.start();
    _broadcast = broadcast;

    final discovery = BonsoirDiscovery(type: AppIds.serviceType);
    await discovery.initialize();
    _subscription = discovery.eventStream?.listen(
      (event) => _onEvent(event, discovery),
    );
    await discovery.start();
    _discovery = discovery;
  }

  void _onEvent(BonsoirDiscoveryEvent event, BonsoirDiscovery discovery) {
    switch (event) {
      case BonsoirDiscoveryServiceFoundEvent(:final service):
        unawaited(service.resolve(discovery.serviceResolver));
      case BonsoirDiscoveryServiceResolvedEvent(:final service) ||
          BonsoirDiscoveryServiceUpdatedEvent(:final service):
        // Port 0 means "not resolved yet". Windows and Android can send
        // "updated" before "resolved", and there's nothing to connect to yet.
        if (service.port == 0) break;
        _devices[service.name] = NearbyDevice(
          instanceName: service.name,
          addresses: service.hostAddresses,
          hostname: service.hostname,
          port: service.port,
          protocolVersion: int.tryParse(service.attributes['v'] ?? ''),
        );
        _controller.add(current);
      case BonsoirDiscoveryServiceLostEvent(:final service):
        if (_devices.remove(service.name) != null) _controller.add(current);
      default:
        break;
    }
  }

  Future<void> stop() async {
    await _subscription?.cancel();
    await _discovery?.stop();
    await _broadcast?.stop();
    await _controller.close();
  }
}
