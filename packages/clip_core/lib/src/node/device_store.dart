import 'dart:convert';
import 'dart:io';

import '../identity.dart';
import '../paired_device.dart';

/// What a device remembers between launches, in three files:
///
/// ```text
/// <directory>/identity.json   name, certificate and PRIVATE KEY
/// <directory>/devices.json    the paired devices
/// <directory>/settings.json   whether sharing is paused
/// ```
///
/// Only the user's own account can read them. docs/SECURITY.md, section 5,
/// has the plan for the key.
class DeviceStore {
  DeviceStore(this.directory);

  final Directory directory;

  File get _identityFile => _file('identity.json');
  File get _devicesFile => _file('devices.json');
  File get _settingsFile => _file('settings.json');

  File _file(String name) =>
      File('${directory.path}${Platform.pathSeparator}$name');

  /// Null if this device has no identity yet.
  DeviceIdentity? loadIdentity() {
    final json = _read(_identityFile);
    return json == null
        ? null
        : DeviceIdentity.fromJson(json as Map<String, Object?>);
  }

  /// The saved identity, or a new one called [name] that is saved right away.
  DeviceIdentity loadOrCreateIdentity(String name) {
    final saved = loadIdentity();
    if (saved != null) return saved;
    final created = DeviceIdentity.generate(name: name);
    saveIdentity(created);
    return created;
  }

  void saveIdentity(DeviceIdentity identity) {
    directory.createSync(recursive: true);
    // On Windows and on phones, the folder is private already.
    if (Platform.isMacOS || Platform.isLinux) {
      Process.runSync('chmod', ['700', directory.path]);
    }
    _write(_identityFile, identity.toJson());
  }

  List<PairedDevice> loadDevices() => [
    for (final device in _read(_devicesFile) as List<Object?>? ?? const [])
      PairedDevice.fromJson(device! as Map<String, Object?>),
  ];

  void saveDevices(Iterable<PairedDevice> devices) =>
      _write(_devicesFile, [for (final device in devices) device.toJson()]);

  bool loadPaused() => switch (_read(_settingsFile)) {
    {'paused': final bool paused} => paused,
    _ => false,
  };

  void savePaused(bool paused) => _write(_settingsFile, {'paused': paused});

  static Object? _read(File file) =>
      file.existsSync() ? jsonDecode(file.readAsStringSync()) : null;

  static void _write(File file, Object json) {
    // Written next to it and then renamed, so that a crash can't leave half
    // a file behind.
    File('${file.path}.new')
      ..writeAsStringSync(
        const JsonEncoder.withIndent('  ').convert(json),
        flush: true,
      )
      ..renameSync(file.path);
  }
}
