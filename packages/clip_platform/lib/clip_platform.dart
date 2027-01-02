/// Watches and writes the system clipboard for CrossPlatform ClipBoard.
///
/// macOS: polls `NSPasteboard.changeCount` (macOS has no change event).
/// Windows: `AddClipboardFormatListener` → `WM_CLIPBOARDUPDATE` events.
/// Android: only sees changes while the app has input focus.
library;

export 'src/clip_platform.dart';
export 'src/clipboard_event.dart';
