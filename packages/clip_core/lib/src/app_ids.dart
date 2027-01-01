/// Names and identifiers used across all apps and tools.
///
/// This is the single place to change them (for example when the product
/// gets a final name). Native projects (Xcode, Gradle, CMake) carry their own
/// copies of [appId]; `docs/PLAN.md` lists where.
abstract final class AppIds {
  /// Human-readable product name.
  static const displayName = 'CrossPlatform ClipBoard';

  /// macOS/iOS bundle ID and Android application ID.
  static const appId = 'io.crossp.clipboard';

  /// DNS-SD (Bonjour/mDNS) service type that devices advertise and browse.
  static const serviceType = '_cpclipboard._tcp';

  /// Clipboard format/pasteboard type that marks clips this app wrote itself,
  /// so the clipboard watcher can ignore them (echo prevention).
  static const clipboardMarkerFormat = '$appId.clip-id';

  /// Wire protocol version, advertised in discovery and `/v1/info`.
  static const protocolVersion = 1;

  /// Default TCP port for the device's HTTPS server. Devices advertise the
  /// port they actually use, so this only matters for "connect by IP".
  static const defaultPort = 47873;
}
