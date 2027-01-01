/// Core of CrossPlatform ClipBoard: device identity, pairing, secure
/// transport and sync. Pure Dart, no Flutter, so it also runs in the
/// `clipctl` command-line tool and in tests on every OS.
///
/// [ClipNode] ties it all together.
library;

export 'src/app_ids.dart';
export 'src/endpoint.dart';
export 'src/identity.dart';
export 'src/node/clip_node.dart';
export 'src/node/device_clipboard.dart';
export 'src/node/device_store.dart';
export 'src/node/messages.dart' show DeviceInfo, Fields, cleanDeviceName;
export 'src/node/nearby.dart' show NearbyDevice, PairingCandidate;
export 'src/node/network_watcher.dart';
export 'src/node/peer_link.dart' show PeerLink, PeerStatus;
export 'src/paired_device.dart';
export 'src/pairing/pairing.dart';
export 'src/sync/clip.dart';
export 'src/sync/sync_engine.dart';
export 'src/transport/connect.dart';
export 'src/transport/device_client.dart';
export 'src/transport/tls.dart';
