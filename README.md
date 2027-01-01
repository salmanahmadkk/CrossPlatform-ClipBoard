# CrossPlatform ClipBoard

Copy on one device, paste on any other: **Mac, Windows, iPhone/iPad and Android**, over your **local network only**. No cloud, no account, end-to-end encrypted.

> **Status:** Phase 0 (foundations and spikes) is done. Next is Phase 1: text between Mac and Windows.
> Read the **[build plan](docs/PLAN.md)** and the **[Phase 0 results](docs/spikes/PHASE-0-RESULTS.md)**.

## How it will work

1. Install the app on each device and pair it once (QR code or 6-digit code).
2. Copy text, links, images or files as usual.
3. Paste on any other device with `⌘V`, `Ctrl+V` or **Paste**.

| Platform | Your copy is sent | Paste is ready |
|---|---|---|
| Mac | automatically | automatically |
| Windows | automatically | automatically |
| Android | one tap (an Android 10+ rule) | automatically |
| iPhone / iPad | open the app, a Control Center button, Share, or a Back Tap shortcut | open the app, a Control Center button, or a Back Tap shortcut |

Built with Flutter plus small native plugins (Swift, Kotlin, C++).

## Repository

| Path | What |
|---|---|
| [`apps/clip_app`](apps/clip_app) | The Flutter app (macOS, Windows, Android, iOS) |
| [`packages/clip_core`](packages/clip_core) | Pure Dart core: app IDs, device identity, mutual TLS |
| [`packages/clip_platform`](packages/clip_platform) | Clipboard plugin: Swift (macOS), C++ (Windows) |
| [`tools/clipctl`](tools/clipctl) | Command-line "fake device" for tests and the Mac ⇄ Windows check |
| [`docs`](docs) | [Plan](docs/PLAN.md), [protocol](docs/PROTOCOL.md), [security](docs/SECURITY.md) |

```bash
flutter pub get                              # once, at the repository root (Dart pub workspace)
cd packages/clip_core && dart test           # identity + mutual TLS tests
cd apps/clip_app && flutter run -d macos     # Phase 0 diagnostics app
```

Licensed under [Apache-2.0](LICENSE).
