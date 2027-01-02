# clip_platform

Flutter plugin that watches and writes the system clipboard for CrossPlatform ClipBoard.

| | Detect changes | Write |
|---|---|---|
| macOS | polls `NSPasteboard.changeCount` (no change event exists) | `NSPasteboardItem` + marker type |
| Windows | `AddClipboardFormatListener` → `WM_CLIPBOARDUPDATE` | `SetClipboardData` + registered marker format |
| Android | `OnPrimaryClipChangedListener`, only while the app has the input focus | `ClipData` + marker in the extras of its description, at any time |

Clips this app writes carry a private marker format (`io.crossp.clipboard.clip-id`), so the
watcher reports them with `fromSync: true` and the sync engine never echoes them back.
Content marked as sensitive by password managers is flagged `concealed` and its text is not read.

On macOS, apps copy in steps (clear, add the text, mark it as a password), and only the first step changes
`changeCount`. So the plugin reports a copy once nothing was added to it for 50 ms.

Android hides copies from an app in the background. When the app gets the focus back, the plugin reports the last
copy, unless it is older than `maxAge`. Android also says when it was made (`copiedAt`).

Tests: `flutter test` (Dart) and `cd example && flutter test integration_test -d macos` / `-d windows` / on an
Android emulator (uses the real clipboard and restores its text afterwards).
