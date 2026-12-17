# CrossPlatform ClipBoard

Copy on one device, paste on any other: **Mac, Windows, iPhone/iPad and Android**, over your **local network only**. No cloud, no account, end-to-end encrypted.

> **Status:** planning. Read the **[build plan](docs/PLAN.md)**.

## How it will work

1. Install the app on each device and pair it once (QR code or 6-digit code).
2. Copy text, links, images or files as usual.
3. Paste on any other device with `⌘V`, `Ctrl+V` or **Paste**.

| Platform | Your copy is sent | Paste is ready |
|---|---|---|
| Mac | automatically | automatically |
| Windows | automatically | automatically |
| Android | one tap (an Android 10+ rule) | automatically |
| iPhone / iPad | open the app, Share, or a Back Tap shortcut | open the app, or a Back Tap shortcut |

Built with Flutter plus small native plugins (Swift, Kotlin, C++).
