# CrossPlatform ClipBoard

Copy on one device, paste on any other: **Mac, Windows, iPhone/iPad and Android**, over your **local network only**. No cloud, no account, end-to-end encrypted.

> **Status:** early test version. **Text between Mac, Windows and Android** works. There is no installer yet, and
> images, files and the iPhone come later. Read the **[build plan](docs/PLAN.md)**.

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

## Try it: text between a Mac, a Windows PC and an Android phone

You need [Flutter](https://docs.flutter.dev/get-started/install) 3.44 or newer, plus Xcode for the Mac app, Visual
Studio 2022 with "Desktop development with C++" for the Windows app, and Android Studio for the Android app. All
devices must be in the same network.

1. Build the app:

   ```bash
   flutter pub get                       # once, at the repository root
   cd apps/clip_app
   flutter build macos --release         # on a Mac
   flutter build windows --release       # on a PC
   flutter build apk --release           # for Android 10 or newer
   ```

2. Open it on each device.
   - **Mac:** it is in `build/macos/Build/Products/Release`. Allow it to find devices on your local network.
   - **Windows:** it is in `build\windows\x64\runner\Release`. Allow it in the firewall for **private networks**.
     Don't close that question: Windows would then block the app without asking again.
   - **Android:** copy `build/app/outputs/flutter-apk/app-release.apk` to the phone and open it there, or run
     `adb install` with it.
3. Choose **Pair a device** on two devices, pick the other one on one of them, and compare the code. With three
   devices, pair every two of them: a device sends its copies only to the ones it is paired with.
4. Copy text on one device and paste it on another.
   - The phone gets copies by itself, even while the app is closed.
   - **To send from the phone,** copy the text, swipe down, and tap the app's notification. The tile **Send
     clipboard** in the Quick Settings does the same, and so does opening the app. Android doesn't let an app see
     the clipboard in the background, so it takes this one tap.

For now, the app on a computer shares only while its window is open or minimized. Only text is shared: up to
1,000,000 characters between computers, and up to 250,000 with a phone.

## Repository

| Path | What |
|---|---|
| [`apps/clip_app`](apps/clip_app) | The Flutter app (macOS, Windows, Android, iOS) |
| [`packages/clip_core`](packages/clip_core) | Pure Dart core: device identity, encrypted transport, pairing, sync rules |
| [`packages/clip_platform`](packages/clip_platform) | Clipboard plugin: Swift (macOS), C++ (Windows), Kotlin (Android) |
| [`tools/clipctl`](tools/clipctl) | Command-line device without a screen, to test the app with |
| [`docs`](docs) | [Plan](docs/PLAN.md), [protocol](docs/PROTOCOL.md), [security](docs/SECURITY.md) |

```bash
cd packages/clip_core && dart test                 # pairing, transport and sync, with several devices
cd tools/clipctl && dart run bin/clipctl.dart      # a second device for trying things out
cd apps/clip_app && flutter test                   # the app
cd apps/clip_app && flutter test integration_test/sync_test.dart -d macos   # with the real clipboard
```

Licensed under [Apache-2.0](LICENSE).
