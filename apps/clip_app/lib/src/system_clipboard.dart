import 'dart:io';

import 'package:clip_core/clip_core.dart';
import 'package:clip_platform/clip_platform.dart';

/// The real clipboard of this device.
class SystemClipboard implements DeviceClipboard {
  SystemClipboard({ClipPlatform? platform, bool? isWindows})
    : _platform = platform ?? ClipPlatform(),
      _isWindows = isWindows ?? Platform.isWindows;

  final ClipPlatform _platform;
  final bool _isWindows;

  /// Files on the clipboard. macOS adds their names as text, but nobody wants
  /// to paste those on another computer.
  static const _fileFormats = {
    'public.file-url',
    'NSFilenamesPboardType',
    'CF_HDROP',
    'FileGroupDescriptorW',
  };

  @override
  late final Stream<LocalCopy> copies = _platform
      .watch(
        markerFormat: AppIds.clipboardMarkerFormat,
        pollInterval: const Duration(milliseconds: 150),
      )
      .asyncMap(_read);

  Future<LocalCopy> _read(ClipboardEvent event) async {
    // On Windows, another program may still hold the clipboard.
    for (var i = 0; event.error != null && i < 10; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
      event = await _platform.snapshot(
        markerFormat: AppIds.clipboardMarkerFormat,
      );
    }
    return toCopy(event);
  }

  /// What [event] means for the other devices.
  static LocalCopy toCopy(ClipboardEvent event) {
    final isCleared = event.formats.isEmpty && event.error == null;
    return LocalCopy(
      text: isCleared
          ? ''
          : event.formats.any(_fileFormats.contains)
          ? null
          : event.text,
      clipId: event.clipId,
      concealed: event.concealed,
      copiedAt: event.copiedAt,
    );
  }

  /// What is on the clipboard now.
  Future<ClipboardEvent> look() =>
      _platform.snapshot(markerFormat: AppIds.clipboardMarkerFormat);

  @override
  Future<void> write(Clip clip) => _platform.writeText(
    _isWindows
        ? clip.text.replaceAll('\r\n', '\n').replaceAll('\n', '\r\n')
        : clip.text,
    markerFormat: AppIds.clipboardMarkerFormat,
    clipId: clip.id,
  );
}
