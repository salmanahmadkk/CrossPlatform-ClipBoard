# CrossPlatform ClipBoard

Copy on one device, paste on any other: **Mac, Windows, iPhone/iPad and Android**, over your **local network only**. No cloud, no account, end-to-end encrypted.

> **Status:** early test version. **Text between Mac and Windows** is built (Phase 1, step 1). There is no installer
> yet, and phones come later. Read the **[build plan](docs/PLAN.md)**.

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

## Try it: text between a Mac and a Windows PC

You need [Flutter](https://docs.flutter.dev/get-started/install) 3.44 or newer on both, plus Xcode on the Mac and
Visual Studio 2022 with "Desktop development with C++" on the PC. Both must be in the same network.

1. Build the app on each computer:

   ```bash
   flutter pub get                       # once, at the repository root
   cd apps/clip_app
   flutter build macos --release         # Mac
   flutter build windows --release       # PC
   ```

2. Open it. The Mac app is in `build/macos/Build/Products/Release`, the Windows app in
   `build\windows\x64\runner\Release`.
   - **Mac:** allow it to find devices on your local network.
   - **Windows:** allow it in the firewall for **private networks**. Don't close that question: Windows would
     then block the app without asking again.
3. Click **Pair a device** on both, pick the other computer on one of them, and compare the code.
4. Copy text on one computer and paste it on the other.

For now, the app shares only while its window is open or minimized, and only text up to 1,000,000 characters.

## Repository

| Path | What |
|---|---|
| [`apps/clip_app`](apps/clip_app) | The Flutter app (macOS, Windows, Android, iOS) |
| [`packages/clip_core`](packages/clip_core) | Pure Dart core: device identity, encrypted transport, pairing, sync rules |
| [`packages/clip_platform`](packages/clip_platform) | Clipboard plugin: Swift (macOS), C++ (Windows) |
| [`tools/clipctl`](tools/clipctl) | Command-line device without a screen, to test the app with |
| [`docs`](docs) | [Plan](docs/PLAN.md), [protocol](docs/PROTOCOL.md), [security](docs/SECURITY.md) |

```bash
cd packages/clip_core && dart test                 # pairing, transport and sync, with several devices
cd tools/clipctl && dart run bin/clipctl.dart      # a second device for trying things out
cd apps/clip_app && flutter test                   # the app
cd apps/clip_app && flutter test integration_test/sync_test.dart -d macos   # with the real clipboard
```

Licensed under [Apache-2.0](LICENSE).
