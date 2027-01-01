import 'dart:convert';
import 'dart:io';

import 'package:clip_core/clip_core.dart';

/// Thrown for problems the user can fix; printed without a stack trace.
class ClipctlException implements Exception {
  ClipctlException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Where clipctl keeps this machine's identity and the devices it trusts.
///
/// Layout:
/// ```text
/// <home>/identity.json        name, device ID, certificate and PRIVATE KEY
/// <home>/certificate.pem      this device's certificate, to copy to peers
/// <home>/trusted/<id>.pem     certificates of trusted (paired) devices
/// ```
class DeviceStore {
  DeviceStore(this.directory);

  /// `~/.clipctl` (or `%USERPROFILE%\.clipctl` on Windows).
  factory DeviceStore.defaultLocation() {
    final home =
        Platform.environment[Platform.isWindows ? 'USERPROFILE' : 'HOME'] ??
        Directory.current.path;
    return DeviceStore(Directory(_join(home, '.clipctl')));
  }

  final Directory directory;

  File get _identityFile => File(_join(directory.path, 'identity.json'));

  /// This device's certificate, ready to copy to another machine.
  File get certificateFile => File(_join(directory.path, 'certificate.pem'));

  Directory get _trustedDirectory =>
      Directory(_join(directory.path, 'trusted'));

  bool get hasIdentity => _identityFile.existsSync();

  DeviceIdentity loadIdentity() {
    if (!hasIdentity) {
      throw ClipctlException(
        'This machine has no identity yet. Run "clipctl init" first.',
      );
    }
    return DeviceIdentity.fromJson(
      jsonDecode(_identityFile.readAsStringSync()) as Map<String, Object?>,
    );
  }

  DeviceIdentity createIdentity(String name) {
    final identity = DeviceIdentity.generate(name: name);
    directory.createSync(recursive: true);
    _identityFile.writeAsStringSync(
      const JsonEncoder.withIndent('  ').convert(identity.toJson()),
    );
    if (!Platform.isWindows) {
      // The file holds the private key: owner read/write only.
      Process.runSync('chmod', ['600', _identityFile.path]);
    }
    certificateFile.writeAsStringSync(identity.certificatePem);
    return identity;
  }

  /// Trusted devices: device ID -> certificate (PEM).
  Map<String, String> trustedCertificates() {
    if (!_trustedDirectory.existsSync()) return {};
    final result = <String, String>{};
    for (final file in _trustedDirectory.listSync().whereType<File>()) {
      if (!file.path.endsWith('.pem')) continue;
      final pem = file.readAsStringSync();
      result[deviceIdFromCertificatePem(pem)] = pem;
    }
    return result;
  }

  /// Trusts the device that owns [certificatePem]; returns its device ID.
  String trust(String certificatePem) {
    final String id;
    try {
      id = deviceIdFromCertificatePem(certificatePem);
    } on Object {
      throw ClipctlException('That file is not a valid certificate.');
    }
    if (hasIdentity && id == loadIdentity().deviceId) {
      throw ClipctlException("That's this device's own certificate.");
    }
    _trustedDirectory.createSync(recursive: true);
    File(
      _join(_trustedDirectory.path, '$id.pem'),
    ).writeAsStringSync(certificatePem);
    return id;
  }
}

String _join(String a, String b) => '$a${Platform.pathSeparator}$b';
