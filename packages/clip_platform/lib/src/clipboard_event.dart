/// One clipboard change (or snapshot) as seen by the native code.
class ClipboardEvent {
  const ClipboardEvent({
    required this.changeCount,
    required this.formats,
    required this.fromSync,
    required this.concealed,
    this.clipId,
    this.text,
    this.sourceApp,
    this.copiedAt,
    this.error,
  });

  /// Builds an event from the map the native side sends.
  factory ClipboardEvent.fromMap(Map<Object?, Object?> map) => ClipboardEvent(
    changeCount: (map['changeCount'] as num?)?.toInt() ?? 0,
    formats: [
      for (final format in map['formats'] as List<Object?>? ?? const [])
        '$format',
    ],
    fromSync: map['fromSync'] == true,
    concealed: map['concealed'] == true,
    clipId: map['clipId'] as String?,
    text: map['text'] as String?,
    sourceApp: map['sourceApp'] as String?,
    copiedAt: switch (map['copiedAt']) {
      final int time => DateTime.fromMillisecondsSinceEpoch(time),
      _ => null,
    },
    error: map['error'] as String?,
  );

  /// Counter that changes with every clipboard change: `changeCount` on
  /// macOS, the clipboard sequence number on Windows, the time of the copy on
  /// Android.
  final int changeCount;

  /// Formats on the clipboard, by platform name (UTIs on Apple platforms,
  /// format names such as `CF_UNICODETEXT` on Windows, MIME types on Android).
  final List<String> formats;

  /// True if this app wrote the clip (it carries our marker format). The sync
  /// engine ignores these, so clips never bounce back and forth.
  final bool fromSync;

  /// True if the source app marked the content as sensitive (for example a
  /// password manager). The native code then doesn't read the text at all.
  final bool concealed;

  /// The clip ID stored in our marker, when [fromSync] is true.
  final String? clipId;

  /// Plain text on the clipboard, if any and not [concealed].
  final String? text;

  /// Best guess at the app that copied: macOS bundle ID or Windows `.exe`
  /// name. Used for "excluded apps"; can be wrong or missing.
  final String? sourceApp;

  /// When the user copied it. Only Android tells.
  final DateTime? copiedAt;

  /// Set when the clipboard couldn't be read (for example `clipboard_busy`
  /// on Windows when another app holds it open, or `no_focus` on Android).
  final String? error;

  @override
  String toString() =>
      'ClipboardEvent(#$changeCount, fromSync: $fromSync, '
      'concealed: $concealed, clipId: $clipId, '
      'text: ${text == null ? null : '${text!.length} chars'}, '
      'sourceApp: $sourceApp, formats: $formats'
      '${error == null ? '' : ', error: $error'})';
}
