# CrossPlatform ClipBoard: Build Plan

> **Goal:** copy anything (text, links, images, files) on one device and paste it on any other device with the normal paste: `⌘V` on Mac, `Ctrl+V` on Windows, long-press → **Paste** on iPhone and Android.
> It works like Apple's Universal Clipboard, but across **Mac, Windows, iPhone/iPad and Android**, and **only on your local network**. No cloud, no account, end-to-end encrypted.

| | |
|---|---|
| **Status** | v0.4 (2 Jan 2027): text works between a real Mac, a real Windows PC and a real Android phone (step 1 of Phase 1 and of Phase 3). Next: the tests with sleep and a Wi-Fi change, then the menu bar and the tray |
| **Tech stack** | Flutter (Dart) + small native plugins (Swift, Kotlin, C++) |
| **First milestone** | Mac ⇄ Windows text sync |
| **Distribution** | Open source, direct downloads |

---

## TL;DR

- One Flutter app runs on every device. It **watches the clipboard**. When you copy something, it **sends it over your local network** to **your own paired devices** only, encrypted, and they **put it on their clipboards**, ready to paste.
- Devices **find each other automatically** (Bonjour/mDNS). You **pair each new device once** with a QR code or a 6-digit code, like Bluetooth. Paired devices form a **device group**, which takes the place of "signed in to the same Apple Account".
- **Mac and Windows can be fully automatic.** **Android** receives automatically, but sending takes **one tap**, because Android 10+ blocks background apps from reading the clipboard. **iPhone/iPad** apps can't touch the clipboard in the background at all, so iPhone syncs **when the app opens** (also with one tap in Control Center), through a **one-gesture Shortcut** (Back Tap / Action Button), and through a **Share extension**. These limits apply to every third-party app. Only features built into the OS get around them. See [section 3](#3-platform-reality-check-read-this-first).
- **Build order:** Mac ⇄ Windows text → rich text & images → Android → iPhone → files → hardening & v1.0.
- **Rough effort** for one full-time developer: **4–6 weeks** to the first Mac ⇄ Windows demo and **5–7 months** to v1.0 on all four platforms.

---

## 1. Decisions so far

| # | Decision | Choice | Why |
|---|---|---|---|
| D1 | Tech stack | **Flutter + native plugins.** Dart for UI, networking and sync. Swift (macOS/iOS), Kotlin (Android) and C++ (Windows) only where the OS requires native code | One codebase on all four platforms. Fits your Flutter + Swift experience. LocalSend, a Flutter app for local-network file sharing, already works this way |
| D2 | First milestone | **Mac ⇄ Windows, text only** | Both desktops let an app detect every copy automatically. This is the quickest way to prove discovery, pairing, encryption and sync |
| D3 | Distribution | **Open source, direct downloads**: GitHub Releases (notarized DMG, signed Windows installer, APK), F-Droid | Your choice. iPhone still needs a decision, see [Q2](#14-open-questions) |
| D4 | Network scope | **Same local network only**: Wi-Fi or Ethernet on the same router. No relay server, no internet needed | Requirement |
| D5 | Trust model | **Pair once → device group.** Everything is end-to-end encrypted (TLS 1.3, pinned device keys) | Takes the place of Apple's "same Apple Account" |
| D6 | Default behavior | **Automatic.** The latest copy on any device becomes the clipboard on all the others. Each device can be switched on/off, and there is a global **Pause** | Same feel as Apple |
| D7 | Name and IDs | **CrossPlatform ClipBoard**, app ID `io.crossp.clipboard`, mDNS `_cpclipboard._tcp`, clipboard marker `io.crossp.clipboard.clip-id`, default port `47873`. All in `packages/clip_core/lib/src/app_ids.dart` | Decided 18 Dec 2026 |
| D8 | License | **Apache-2.0** | Permissive, with a patent grant |
| D9 | macOS App Sandbox | **Off.** Hardened Runtime + notarization instead | Direct distribution, and a sandboxed app can't read files copied in Finder in the background |
| D10 | Plugin structure | **One multi-platform plugin** (`clip_platform`) instead of a federated plugin | Simpler. Nobody else will add platform implementations |
| D11 | Transport security | **Standard mutual TLS 1.3**: paired certificates are the only trust anchors, clients pin the server's key. Device ID = SHA-256 of the public key | Spike C passed on macOS and Windows; strangers are rejected during the TLS handshake |
| D12 | Tests and builds | **Run locally.** Tests, lint and debug builds run on the developer's machine before every push. GitHub Actions is only for signed release builds, started by hand | Project rule |
| D13 | Sync | **The device you copied on sends to all its paired devices.** Nobody passes on the clips of others. Every clip says how long ago it was copied, so the clocks of the devices needn't agree | Simple, and one device being away doesn't stop the others |
| D14 | Pairing computers | **Both users compare a 6-digit code.** Commitment first, then the random numbers: 1 chance in 100,000 for an attacker each time you open pairing | No camera needed, nothing to type |

---

## 2. How it should feel

### User stories

1. *I copy a paragraph on my Mac, press `Ctrl+V` on my Windows PC, and it's there.* (automatic)
2. *I copy a screenshot on Windows and paste it into Slack on my Mac.* (automatic)
3. *I copy a link on my Mac, pick up my Android phone and paste it in WhatsApp.* (automatic: the phone receives in the background)
4. *I copy an address on Android, tap the "Send clipboard" tile, and paste it on my PC.* (one tap)
5. *I copy text on my Mac, double-tap the back of my iPhone, and paste it in Notes.* (one gesture)
6. *I copy a file in Explorer and paste it in Finder.* (Phase 5)
7. *My password manager copies a password, and it is never sent anywhere.*

### Behavior rules

- **Latest copy wins** on every device in the group.
- **Small things are pushed instantly**: text, links, small images. **Big things** (large images, files) are **announced instantly and downloaded when needed**, or downloaded ahead of time up to a size limit you set.
- **Old clips never overwrite your clipboard automatically.** If a device was asleep or offline, clips older than 2 minutes go to its history instead (configurable). If you ask for the latest clip yourself (opening the iPhone app, "Get Latest Clip"), you get the newest one regardless of age.
- **Sensitive copies are never sent.** This covers passwords and other items that password managers or the OS mark as "concealed".
- **Pause** sync anytime from the menu bar, tray or notification.
- **Works alongside Apple's Universal Clipboard and Windows clipboard sync.** Duplicates are dropped by content hash.

---

## 3. Platform reality check (read this first)

Apple's Universal Clipboard is part of the operating system, so it can do things third-party apps can't. This is what each OS allows an app like ours:

| Platform | Notice a copy automatically (send) | Put a clip on the clipboard automatically (receive) | Our approach |
|---|---|---|---|
| **macOS** | ✅ Yes. Poll `NSPasteboard.changeCount`. macOS has no "clipboard changed" event | ✅ Yes | Menu-bar app, starts at login, fully automatic |
| **Windows** | ✅ Yes. `AddClipboardFormatListener` → `WM_CLIPBOARDUPDATE` event | ✅ Yes | Tray app, starts at login, fully automatic |
| **Android 10+** | ⚠️ **Not in the background.** Only the app on screen or the default keyboard can read the clipboard | ✅ Yes. A foreground service can write the clipboard while in the background | Receives automatically. Sends with **one tap**: Quick Settings tile, notification button, Share, text-selection menu. Optional "power mode" |
| **iPhone / iPad** | ❌ **No.** Only the app on the screen can read the clipboard | ⚠️ Only while our app is on the screen, or through a Shortcut | Syncs **when the app opens**. **Control Center buttons** that open it. **One-gesture Shortcuts** (Back Tap, Action Button). **Share extension** |

What to know per platform:

- **macOS:** in macOS 15.4, Apple added pasteboard-privacy APIs (`NSPasteboard.accessBehavior` and "detect" methods) and previewed an alert for apps that read the clipboard without a paste action. In macOS 26 the alert appears to be opt-in. Apple has said it's coming, so we design for it: check `accessBehavior`, use the detect APIs, and if the alert ships, ask the user once to set our app to **Always Allow**.
- **Android:** background clipboard reading has been blocked since Android 10. Android 12+ shows a toast when an app reads it. On **Android 17**, apps that target API 37 also need the new runtime permission **`ACCESS_LOCAL_NETWORK`** (in the "Nearby devices" group) to reach devices on the LAN.
- **iPhone:** reading the clipboard from code shows an "Allow Paste" prompt unless the user sets **Settings › [App] › Paste from Other Apps › Allow**. Apple's `UIPasteControl` paste button never prompts, and `changeCount` / `hasStrings`-style checks don't prompt either. While our app is in the background, a real iPhone ignores both reading and writing, without an error or a prompt. The simulator allows it, so clipboard features always need a test on a real iPhone. iOS suspends background apps, so they can't keep network connections open, and getting a push without the internet needs a special entitlement (see [Later ideas](#later-ideas)). The practical answer is Shortcuts: the system Shortcuts app reads and writes the clipboard, and our app only sends or returns the data.
- **Networks:** on some Wi-Fi networks devices can't see each other: guest networks, networks with "client/AP isolation", and some office and mesh setups. The fallbacks are UDP announcements, connecting by IP or QR code, and remembering each device's last address.

---

## 4. Architecture

### 4.1 Big picture

```mermaid
flowchart LR
  subgraph MAC["Mac (menu-bar app)"]
    direction TB
    MW["Clipboard watcher<br/>Swift plugin"] --> ME["Sync engine<br/>clip_core (Dart)"]
    ME --> MWR["Clipboard writer<br/>Swift plugin"]
    MD["Discovery<br/>Bonjour"] --> ME
    ME --- MH[("History<br/>SQLite")]
  end
  subgraph WIN["Windows PC (tray app)"]
    direction TB
    WW["Clipboard listener<br/>C++ plugin"] --> WE["Sync engine<br/>clip_core (Dart)"]
    WE --> WWR["Clipboard writer<br/>C++ plugin"]
    WD["Discovery<br/>mDNS"] --> WE
    WE --- WH[("History<br/>SQLite")]
  end
  subgraph DROID["Android phone"]
    AE["Sync engine in a<br/>foreground service"]
  end
  subgraph IOS["iPhone / iPad"]
    IE["App, Share extension,<br/>Shortcuts actions"]
  end
  ME <-->|"HTTPS · TLS 1.3 · pinned keys<br/>local network only"| WE
  ME <--> AE
  WE <--> AE
  IE <--> ME
  IE <--> WE
```

### 4.2 Layers

| Layer | Where | What it does |
|---|---|---|
| **App** (`apps/clip_app`) | Flutter, all platforms | Onboarding and permissions, device list, pairing (QR / code), history, settings, menu bar / tray (desktop), persistent notification (Android) |
| **Core** (`packages/clip_core`) | Pure Dart, no Flutter | Device identity and keys, discovery API, pairing, HTTPS server + client, **sync engine** (ordering, de-duplication, echo prevention, expiry, size policy), transfers, history DB. Runs in a background isolate so the UI never stutters |
| **Platform** (`packages/clip_platform`) | Federated plugin: Swift / C++ / Kotlin | Watches the clipboard, reads/writes formats, marks our own writes, detects sensitive content, background-service hooks, start at login |
| **iOS extras** (`packages/ClipLite` + Swift targets) | Swift | A small client (send, fetch latest) for the Share extension and Shortcuts actions, where Flutter can't run |
| **Tools** (`tools/clipctl`) | Dart CLI | A "fake device" for automated tests and debugging. Also runs on Linux |

Each device has **one owner of the sync engine**: the app process on desktop, the foreground service on Android, and the app (while open) on iPhone.

### 4.3 What happens when you copy

```mermaid
sequenceDiagram
    autonumber
    actor You
    participant Mac as Mac app
    participant Win as Windows app
    You->>Mac: ⌘C (copy text)
    Mac->>Mac: watcher sees the change, reads all formats, checks filters
    Mac->>Win: POST /v1/clips (metadata + text inline)
    Win->>Win: verify sender, drop duplicates and old clips
    Win->>Win: write to the clipboard with a "came from sync" marker
    Win-->>Mac: 200 OK
    You->>Win: Ctrl+V
    Note over Win: Pastes the Mac text, target under 300 ms after the copy
    Note over Mac,Win: Large images and files push only metadata, bytes are fetched with GET /v1/clips/ID/items/N
```

**Echo prevention:** when a device writes a received clip, it adds a private marker: a custom pasteboard type on Apple platforms, a registered clipboard format on Windows, and `ClipDescription` label/extras on Android. It also remembers the content hash. Its watcher ignores changes that carry the marker, so clips never bounce back and forth.

---

## 5. Discovery, transport & protocol

### 5.1 Finding devices

1. **Bonjour / mDNS (primary):** each device advertises `_cpclipboard._tcp` with its port and the protocol version. Who it is, others find out over TLS. The `bonsoir` Flutter plugin uses each OS's own service: Bonjour on Apple, `NsdManager` on Android, the WinDNS API on Windows.
2. **UDP multicast announcements (fallback, desktop + Android):** similar to LocalSend's discovery, for networks where mDNS is unreliable. iOS needs a special Apple entitlement for raw multicast, so the iPhone uses Bonjour only.
3. **Manual:** "Add device by IP", and QR codes that contain the addresses. Every device remembers its peers' last addresses and checks them again after network changes and sleep/wake. A device can have several addresses (Ethernet and Wi-Fi), so try them all.
4. **Privacy:** the advertisement contains a random name that changes on every launch. Names are exchanged only over encrypted connections, between paired devices or while you have pairing open.

### 5.2 Transport

- Every device runs a small **HTTPS server** and is also a **client**, the same model LocalSend uses. Push = `POST` to each online peer. Keep-alive connections keep it fast.
- On first launch each device creates its own **ECDSA P-256 key and self-signed certificate**, stored in the OS secure store (Keychain, Android Keystore, Windows DPAPI/Credential Manager via `flutter_secure_storage`). **Device ID = SHA-256 of the public key.**
- **TLS 1.3 with mutual authentication and pinned keys.** A device accepts connections only from keys it has paired with. No certificate authorities, no "trust on first use".
  - ✅ **Spike C confirmed** on macOS and Windows that Dart's TLS server accepts a self-signed client certificate once it is added as trusted, and rejects all others. The planned fallback (signing a challenge at the application level) isn't needed.
- Metadata is JSON, data is binary. Downloads support **HTTP Range**, so they can resume.

### 5.3 API v1 (overview; `docs/PROTOCOL.md` has the details)

| Method | Path | Who can call it | Purpose |
|---|---|---|---|
| GET | `/v1/info` | anyone | Protocol version, capabilities, device ID |
| POST | `/v1/pair/*` | anyone, **only while pairing mode is open** | Pairing handshake ([section 6](#6-pairing--security)) |
| POST | `/v1/hello` | paired devices | "I'm here": exchange names and clocks, and check that both can reach each other |
| POST | `/v1/clips` | paired devices | Push a new clip: metadata, with small data inline |
| GET | `/v1/clips/latest` | paired devices | The newest clip this device knows (used by iPhone "Get Latest Clip") |
| GET | `/v1/clips/{id}/items/{n}` | paired devices | Download one representation or file (Range supported) |
| POST | `/v1/group` | paired devices | Group changes: device added, removed, renamed |

Example clip announcement, as planned for Phase 2. Phase 1 sends only the first item:

```json
{
  "id": "5f0c1a8e9b7d4c62a1e03b58d7f6c294",
  "origin": "9b4b2840…",
  "clock": { "wall": 1766052151123, "counter": 0 },
  "ageMs": 12,
  "items": [
    { "type": "text/plain", "size": 14, "sha256": "…", "inline": "Hello from Mac" },
    { "type": "text/html", "size": 21, "sha256": "…", "inline": "<b>Hello</b> from Mac" },
    { "type": "image/png", "size": 2481920, "sha256": "…" },
    { "type": "file", "name": "report.pdf", "mime": "application/pdf", "size": 18300000, "sha256": "…" }
  ]
}
```

Rules:

- **Inline** up to 256 KB. Larger items are fetched by URL. By default they are **prefetched** up to 20 MB; anything bigger is downloaded **on paste or on demand**.
- **Ordering:** the latest copy wins. The **time since the copy** decides, and for copies within 2 seconds a **hybrid logical clock** (wall time + counter, device ID breaks ties). So it doesn't matter if the clocks of the devices differ.
- **De-duplication:** if the content matches what's already on the clipboard, do nothing.
- **Expiry:** clips older than 2 minutes are not applied automatically. They go to history (from Phase 2 on).
- **Versioning:** `/v1/` paths, a capabilities list in `/v1/info`, and unknown fields are ignored, so newer apps keep working with older ones.

---

## 6. Pairing & security

### 6.1 Pairing (once per device)

**A. QR code (phone ↔ any device with a screen): the main method**

```mermaid
sequenceDiagram
    participant D as Desktop (shows the QR code)
    participant P as Phone (scans it)
    D->>D: you click "Add device", a one-time secret S is created (valid 2 minutes)
    D-->>P: QR code with addresses, port, the desktop's key fingerprint, and S
    P->>D: TLS connect and check the desktop key matches the fingerprint from the QR
    P->>D: pairing request with the phone's certificate and a proof of S
    D->>D: check the proof and save the phone as trusted
    D-->>P: group list (all trusted devices)
    D->>D: tell the other devices in the group about the new phone
```

An attacker on the same Wi-Fi can't get in the middle without seeing your screen.

**B. 6-digit code (desktop ↔ desktop, no camera)**

Both devices connect and exchange certificates, then run a short commit-reveal of random numbers, which stops an attacker from trying many keys until the codes match. Each device then shows a **6-digit code** computed from both keys and both random numbers, and you confirm on both screens that the codes match. Bluetooth's "numeric comparison" pairing works the same way.
*(A PAKE such as SPAKE2 or CPace, where you type the code into the other device, could come later, but only with a well-reviewed library. We don't write our own crypto.)*

**Device group:** when a new device pairs with any member, it receives the group list, and the other members learn about it through a signed "member added" message. **Four devices need three pairings, not six.** Removing a device on any member removes it everywhere.

### 6.2 Security rules

- End-to-end encryption on the LAN. Nothing ever leaves your network.
- Unpaired devices can only call `/v1/info`, plus `/v1/pair/*` while you have **pairing mode** open. Pairing mode closes after 10 minutes and is rate-limited.
- **Sensitive clips are never sent:**
  - macOS: `org.nspasteboard.ConcealedType`, `org.nspasteboard.TransientType`, `org.nspasteboard.AutoGeneratedType` (the nspasteboard.org conventions that password managers use)
  - Windows: `ExcludeClipboardContentFromMonitorProcessing`, `CanIncludeInClipboardHistory = 0`, `Clipboard Viewer Ignore`
  - Android 13+: `ClipDescription.EXTRA_IS_SENSITIVE`
  - Desktop: a list of excluded apps you choose (e.g., your password manager), checked against the frontmost app at the moment of the copy
- **Incoming files are untrusted.** File names are cleaned: no `..`, no absolute paths, no reserved Windows names, no control characters. Size and SHA-256 are checked. Files are saved to the app's cache folder and never opened or run automatically.
- **Limits** on clip size, concurrent transfers and request rate. The message parser is fuzz-tested.
- **History stays on the device.** Short retention by default (50 items / 24 h), a "Clear history" button, and an option to turn history off.
- No analytics or telemetry.
- `docs/SECURITY.md` (Phase 0) holds the threat model: a stranger on the same café or office Wi-Fi, a malicious app on the same device, a lost or stolen device.

---

## 7. Content types & format mapping

Each clip carries **several representations** (for example HTML + plain text), so every receiving app picks the best one it understands.

| What | macOS | Windows | iOS | Android |
|---|---|---|---|---|
| Plain text | `public.utf8-plain-text` | `CF_UNICODETEXT` | `public.plain-text` | `text/plain` |
| Rich text | `public.html`, `public.rtf` | `HTML Format` (CF_HTML header), `Rich Text Format` | `public.html`, `public.rtf` | `text/html` (RTF → plain text) |
| Link | `public.url` + text | text + `UniformResourceLocatorW` | `public.url` | text / `text/uri-list` |
| Image | `public.png`, `public.tiff` (convert to PNG) | `CF_DIBV5` + `PNG` | `public.png` / `public.jpeg` | `content://` URI (`image/png`) |
| Files | `public.file-url` | `CF_HDROP`, or virtual files (`FileGroupDescriptorW` + `FileContents`) | file items | `content://` URIs (FileProvider) |

The `super_clipboard` plugin does most of the reading and writing. It supports macOS, Windows, iOS, Android and Linux, plus lazy "virtual files" on macOS, iOS and Windows. Our own `clip_platform` plugin handles change watching, markers, sensitive flags and Windows quirks.

---

## 8. Files (Phase 5)

- Copy files in Finder or Explorer → names and sizes are announced at once → bytes move only when needed.
- **Windows receiving: virtual files.** Explorer pulls the bytes when you paste and shows its own progress window. Fallback: download first, then `CF_HDROP`.
- **macOS receiving:** files up to the prefetch limit are downloaded to a cache folder and put on the pasteboard as file URLs. Bigger ones show a "Downloading 3 files from PC…" notification and can be pasted when done.
- **Android:** files are saved in app storage and put on the clipboard as `FileProvider` `content://` URIs. There's also **Save to Downloads**.
- **iPhone:** file items go on the pasteboard while the app is open, plus **Save to Files**. Files are sent with the Share extension.
- Transfers are chunked, resumable (HTTP Range) and SHA-256-verified. Folders are sent as a list of files with relative paths.

---

## 9. Per-platform implementation

### macOS (menu-bar app)

- **Watcher:** a Swift timer checks `NSPasteboard.general.changeCount` every 150 ms, and reads a copy once nothing was added to it for 50 ms: many apps copy in steps, and mark a password last. `ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason:)` keeps App Nap from slowing the timer down.
- **Writer:** `clearContents()`, then every representation plus our marker type. Large data uses lazy providers (`NSPasteboardItemDataProvider`).
- `LSUIElement = YES` (menu bar only, no Dock icon). Start at login with `SMAppService.mainApp` (macOS 13+), e.g. through `launch_at_startup`.
- Info.plist: `NSLocalNetworkUsageDescription` and `NSBonjourServices`. macOS 15+ asks the user for Local Network permission.
- Advertise again and reconnect after sleep/wake and network changes.
- Ship as a Developer ID-signed, **notarized DMG** (needs an Apple Developer account). Auto-update with Sparkle (`auto_updater` plugin). Optional Homebrew cask.

### Windows (tray app)

- **Watcher:** a hidden message-only window + `AddClipboardFormatListener` → `WM_CLIPBOARDUPDATE`. Event-driven, no polling.
- `OpenClipboard` fails while another app holds the clipboard, so retry with backoff.
- **Writer:** every format plus our registered marker format. Large items use **delayed rendering** (`SetClipboardData(format, NULL)` + `WM_RENDERFORMAT`). Files use **virtual files** (OLE `IDataObject`).
- No taskbar button, lives in the tray (`tray_manager`, `window_manager`). Starts at login through the `HKCU\…\Run` key (`launch_at_startup`).
- **Firewall:** the first time the app listens on a port, Windows Defender Firewall asks for permission. The installer adds an inbound rule for **Private networks only**. If the user closes the prompt without allowing the app, Windows adds *block* rules: the PC can still send but never receives, and nothing says so (seen in Phase 0). The app has to notice this and show how to fix it.
- Ship a signed installer (MSIX or Inno Setup/NSIS) on GitHub Releases and winget. Signing options: SignPath Foundation (free for open-source projects) or a regular code-signing certificate. Auto-update with WinSparkle (`auto_updater`).

### Android

- **Foreground service** (type `connectedDevice`, our own small Kotlin class) with a notification: a tap on it sends the clipboard, and it has a button to pause. There is one Flutter engine for the whole process, with the same Dart code as on the computers. The service keeps it running, and the activity only shows its screen. Don't use the `dataSync` type: for apps targeting Android 15+, it is limited to 6 hours per 24 hours.
- **Receive:** `ClipboardManager.setPrimaryClip()` works from the background, so receiving is fully automatic. On Android 14+ also set `ClipDescription.EXTRA_IS_REMOTE_DEVICE`. Android 13+ shows its own "copied" preview, so we don't add our own toast.
- **Send** (Android 10+ blocks background reads). Each way says on the screen which devices have got it:
  1. Opening the app sends what was copied in the last 2 minutes. It also has a button for anything older.
  2. A tap on the **notification** or on a **Quick Settings tile** opens an invisible activity. It gets focus for a split second, reads the clipboard, sends it and closes. Not only the button in the notification: Samsung phones (One UI 8) hide that until another tap, and put a new tile at the very end.
  3. A **Share target**: text for now, images and files later.
  4. A **text-selection menu** entry, "Send to my devices" (`ACTION_PROCESS_TEXT`). Samsung phones (One UI 8) hide it until the user turns it on in that menu: ⋮ → "Manage apps".
  5. *Optional power mode (experimental):* fully automatic sending by watching the system log. It needs a one-time `READ_LOGS` grant through ADB or Shizuku. KDE Connect does this. It can break after Android updates, so it stays off by default.
- **Permissions:** notifications (13+) and an exemption from battery optimization, which the app asks for after pairing. Later: `ACCESS_LOCAL_NETWORK` (17+, when targeting API 37) and the camera (for QR). Starts on boot and after an update.
- **Discovery runs only while the screen is on,** because it keeps the Wi-Fi radio busy (multicast lock). Paired devices still reach the phone at the address they know, and the phone tells them when it changes.
- **Limits:** Android hands a copy from app to app in one piece of at most 1 MB, so a phone takes and sends texts up to 250,000 characters. And it can't see copies made in other apps, so a copy from another device that arrives late (at most 2 minutes) can replace something newer that was copied on the phone.
- Ship APKs on GitHub Releases, F-Droid and Obtainium. No Google Play Services needed.

### iPhone / iPad

- **The Flutter app:** pairing (scan a QR code), devices, history, settings. **When opened**, it fetches the newest clip from the group and puts it on the clipboard. If something new was copied on the phone, it sends that instead (with `UIPasteControl`, or after the user sets "Paste from Other Apps → Allow").
- **`ClipLite` Swift package:** a small second implementation of "send" and "fetch latest" with the same protocol. Keys are shared through a Keychain access group and the device list through an App Group container. This is needed because Flutter can't run inside extensions or background Shortcuts actions.
- **Buttons for Control Center and the Action Button** (iOS 18+): "Send Clipboard" and "Receive Clipboard". The user only has to add them. Each tap opens our app, because iOS lets only the app on the screen use the clipboard. Both work on a real iPhone (Spike E).
- **App Intents (Shortcuts actions):** "Send to My Devices" (input: text, image or file) and "Get Latest Clip" (returns it). The app comes with two ready-made Shortcuts:
  - **Send Clipboard** = *Get Clipboard* → *Send to My Devices*
  - **Receive Clipboard** = *Get Latest Clip* → *Copy to Clipboard*

  Onboarding shows how to put them on **Back Tap** (Settings › Accessibility › Touch › Back Tap) or the **Action Button**. Here the Shortcuts app uses the clipboard and ours stays in the background, so the user stays in the app they are in. Still to check on a real iPhone.
- **Share extension:** share text, photos or files from any app, and they land on your other devices' clipboards.
- Info.plist: `NSLocalNetworkUsageDescription`, `NSBonjourServices` (`_cpclipboard._tcp`), `NSCameraUsageDescription`. No raw multicast, which would need an Apple entitlement.
- The same app runs on iPad.

### Linux (later, optional)

Flutter supports Linux, and clipboard watching works on X11. On Wayland, background clipboard access needs the "data-control" protocol, which not every desktop supports. Treat Linux as best-effort after v1.0.

---

## 10. Repository layout & key packages

```text
CrossPlatform-ClipBoard/
├── apps/
│   └── clip_app/                    # the Flutter app: macOS, Windows, Android, iOS (Linux later)
│       ├── lib/                     # the screens, clipboard, Bonjour discovery. Mac and Windows:
│       │                            #   src/desktop, Android: src/android, all of them: src/views
│       │                            #   (the iPhone still shows the Phase 0 test screen)
│       ├── integration_test/        # discovery, and sync with the real clipboard
│       └── macos/  windows/  android/  ios/
├── packages/
│   ├── clip_core/                   # pure Dart: identity, TLS transport, pairing, sync engine
│   │                                #   (later: transfers, history)
│   ├── clip_platform/               # Flutter plugin: clipboard watch/write, markers, sensitive flags
│   │   ├── macos/                   # Swift: changeCount polling, NSPasteboardItem writes
│   │   ├── windows/                 # C++: AddClipboardFormatListener, registered marker format
│   │   ├── android/                 # Kotlin: reads while the app has the focus, writes at any time
│   │   └── example/                 # demo app + integration tests (Spikes A and B)
│   └── ClipLite/                    # (Phase 4) Swift client for iOS extensions
├── tools/
│   └── clipctl/                     # Dart CLI "fake device": pairs, sends and receives like the app
└── docs/
    ├── PLAN.md  PROTOCOL.md  SECURITY.md
    └── spikes/PHASE-0-RESULTS.md
```

Use **Dart pub workspaces** (built into Dart 3.6+) for the monorepo.

| Need | Package (check the latest versions at setup) |
|---|---|
| Rich clipboard read/write, virtual files | `super_clipboard` |
| mDNS / Bonjour discovery | `bonsoir` |
| Menu bar / tray, windows | `tray_manager`, `window_manager` |
| Start at login | `launch_at_startup` |
| Secure key storage | `flutter_secure_storage` |
| Crypto (SHA-256, HMAC, ECDSA) | `cryptography`, `pointycastle` |
| Self-signed X.509 certificates | `basic_utils` |
| QR show / scan | `qr_flutter`, `mobile_scanner` |
| History database | `drift` (SQLite) |
| Android foreground service | none, a small Kotlin service of our own |
| Desktop auto-update | `auto_updater` (Sparkle / WinSparkle) |
| Notifications | `flutter_local_notifications` |
| Network change events | `connectivity_plus` |

---

## 11. Roadmap

Rough estimates for **one full-time developer** (roughly double them for part-time). Every phase ends with a demo you can try.

### Phase 0: Foundations & spikes (1–2 weeks)

- [x] Pick the product name, bundle IDs, mDNS service name and license (D7, D8).
- [x] Monorepo scaffold (pub workspace) and lints. Tests, lint and debug builds run locally before every push (D12).
- [x] **Spike A (macOS):** Swift `changeCount` watcher + writer with marker → events in Dart.
- [x] **Spike B (Windows):** C++ `AddClipboardFormatListener` + writer with marker → events in Dart.
- [x] **Spike C (the riskiest one):** Dart HTTPS server and client with self-signed certificates and **mutual TLS with pinning** between the Mac and the Windows PC. If the server can't accept self-signed client certificates, switch to the signed-challenge fallback ([5.2](#52-transport)).
- [x] **Spike D:** `bonsoir` discovery between Mac, Windows, Android and iPhone on your home router. Check the Windows Firewall prompt.
- [x] **Spike E (de-risk mobile early):** Android tile → invisible activity → clipboard read. iOS Shortcut chains *Get Clipboard → our App Intent* and *our intent → Copy to Clipboard*. One tap works on a real Android phone and a real iPhone. On iPhone it's a Control Center button that opens our app. The Shortcut chains still need a test on a real iPhone, which moved to Phase 4.
- [x] Write `docs/PROTOCOL.md` v0 and `docs/SECURITY.md`.
- Results: [`docs/spikes/PHASE-0-RESULTS.md`](spikes/PHASE-0-RESULTS.md). Spikes A, B and C pass on Mac and Windows. Real messages go both ways between the Mac and the PC over mutual TLS. The Mac and the PC, a real Android phone and a real iPhone find each other. One tap is enough to use the clipboard on both phones.

**Exit:** a Mac and a Windows PC exchange a message securely (✅ 31 Dec 2026), and every spike result is written down (✅ 1 Jan 2027).

### Phase 1: MVP, Mac ⇄ Windows text (3–4 weeks)

**Step 1: it works.** One window on each computer.

- [x] `clip_core`: HTTPS transport, `/v1/info`, `/v1/hello`, `/v1/clips`, sync engine (clock, de-dup, echo prevention, expiry), connecting again after sleep/wake and network changes.
- [x] Pairing v1: 6-digit code comparison (desktop ↔ desktop).
- [x] `clip_platform` for macOS and Windows: text read/write, watcher, marker, sensitive-content flags (since Phase 0).
- [x] The app on Mac and Windows: pair, devices and how they are doing, Pause, remove a device.
- [x] `clipctl` fake device + automated two-device tests, also with the real app and the real clipboard.
- [x] Notice when a firewall blocks the app from receiving, and say how to allow it.
- [x] An independent review of pairing, transport and sync. It found one serious hole (a stranger could pass itself off as a paired device), which is fixed and has tests: [`SECURITY.md`](SECURITY.md#3-trust-model).
- [x] Test between a real Mac and a real Windows 11 PC: pairing, both directions, speed.
- [ ] The same with sleep/wake and a Wi-Fi change.

Measured (1 Jan 2027, release builds, real clipboards):

- **Mac ⇄ Windows PC, there and back:** 72 copies, half of them within 0.24 s, 9 of 10 within 0.38 s, longest 0.42 s. So one way takes about half of that. Nothing got lost.
- **On one Mac,** with `clipctl` as the second device: from the Mac 0.12 s (longest 0.22 s), to the Mac 0.01 s. Most of it is the wait for the next look at the clipboard.

**Step 2: it's always there.**

- [ ] Menu bar (macOS) / tray (Windows): devices, Pair, Pause, Quit. Keeps running when the window is closed. Starts at login. Runs only once.
- [ ] First-run help.

**Step 3: installers for testing.**

- [ ] DMG and Windows installer with the firewall rule. Notarizing needs an Apple Developer account.
- [ ] Keys in the macOS Keychain and the Windows Credential Manager ([`SECURITY.md`](SECURITY.md#5-key-storage)).

**Exit (demo):** copy text on the Mac → `Ctrl+V` on Windows within ~0.3 s, and the other way round. Still works after sleep/wake, a Wi-Fi change and a reboot.

### Phase 2: Rich content on desktop (2–3 weeks)

- [ ] HTML, RTF, links, images (PNG/TIFF/DIB conversion), several representations per clip.
- [ ] Lazy download for large items. Size limits and prefetch settings.
- [ ] History window (search, copy again, delete). Excluded-apps list.

**Exit:** copy formatted text or a screenshot on Windows → paste it, with formatting, on the Mac.

### Phase 3: Android (4–5 weeks)

**Step 1: text.** Built before the rest of Phases 1 and 2, because it needs nothing from them.

- [x] Foreground service with the background Dart engine, start on boot, battery-optimization prompt.
- [x] Receive → clipboard, automatically.
- [x] Send text: on app open, notification, Quick Settings tile, Share target, text-selection menu.
- [x] Pairing with the 6-digit code, with any other device. Sensitive and remote-device flags.
- [x] Test between a real phone, a real Mac and a real Windows PC: pairing, and copy and paste in all directions.
- [ ] The same over some days: battery, phone asleep for hours, leaving home and coming back.

Measured (2 Jan 2027) with a Samsung Galaxy S22 Ultra (Android 16) over Wi-Fi, release build, second device = `clipctl` on a Mac:

- **To the phone:** 30 texts, half of them on its clipboard within 0.06 s, longest 0.15 s. The same with the screen off and in Android's deep sleep (simulated).
- **From the phone:** 0.22 s from the tap on the tile to the Mac (6 times, longest 0.26 s).
- **250,000 characters:** 0.2 s to the phone, 0.3 s back.
- After an update and after a restart (emulator), the phone shares again without opening the app.

**Step 2:**

- [ ] QR pairing (the phone scans the desktop) + group sync ([6.1](#61-pairing-once-per-device)).
- [ ] Android 17 `ACCESS_LOCAL_NETWORK` flow.
- [ ] Our own app icon. Android shows it with every message, and it is still Flutter's.
- [ ] *(Optional, experimental)* power mode.

**Exit:** copy on the Mac → paste on Android anytime. Copy on Android → one tap → paste on Windows.

### Phase 4: iPhone / iPad (4–5 weeks)

- [ ] Flutter iOS app: QR pairing, devices, history, sync on open, Paste-permission onboarding.
- [ ] `ClipLite` Swift package, tested against the same protocol test vectors as `clip_core`.
- [ ] Control Center buttons, App Intents, two ready-made Shortcuts, and a Back Tap / Action Button setup guide. First check the two Shortcuts on a real iPhone (left over from Spike E).
- [ ] Share extension (text, images, files).
- [ ] TestFlight builds (see Q2).

**Exit:** copy on the Mac → double-tap the back of the iPhone → paste. Copy on the iPhone → double-tap → `⌘V` on the Mac.

### Phase 5: Files everywhere (4–6 weeks)

- [ ] File and folder announcements + chunked, resumable, verified transfers.
- [ ] Windows virtual files. macOS prefetch + progress. Android FileProvider. iOS file items + Save to Files.
- [ ] Progress UI, cancel, limits.

### Phase 6: Hardening & v1.0 release (3–4 weeks)

- [ ] Security review (pairing, pinning, file names, limits), parser fuzzing, threat model update.
- [ ] Network edge cases: client isolation, VPN on, several network interfaces, IPv6, Wi-Fi + Ethernet at once.
- [ ] Performance and battery profiling (targets in [section 12](#12-testing--quality-targets)).
- [ ] Signing and release pipeline: notarization, Windows signing, Android release key, GitHub Releases, Sparkle appcast, F-Droid, winget, Homebrew.
- [ ] Setup guide per platform, README, screenshots.

### Later ideas

- Linux desktop.
- An iOS custom keyboard that shows the latest clip from your other devices (tap to insert).
- iOS **Local Push Connectivity** (`NEAppPushProvider`): a "New clip from Mac, tap to copy" notification on your home Wi-Fi. Needs an entitlement that Apple has to approve, and works on Wi-Fi only.
- **Wi-Fi Aware** (iOS 26+ and Android): device-to-device without a router. iPhone ↔ Android compatibility isn't proven yet.
- Send to one chosen device. Pinned snippets. History sync between devices.
- An Android keyboard (IME) for fully automatic sending, since the default keyboard is allowed to read the clipboard.

---

## 12. Testing & quality targets

- **Unit tests (`clip_core`):** message encoding, clock ordering, de-dup and echo prevention, expiry, pairing-code derivation (test vectors shared with `ClipLite`), the file-name cleaner.
- **Integration tests:** several in-process devices on localhost with fake clipboards, over real TLS. The app's window with a second device behind it (`apps/clip_app/test/desktop_app_test.dart`), and the real clipboard (`apps/clip_app/integration_test/sync_test.dart`). Run locally before every push.
- **`clipctl` scenarios** against the real apps.
- **Device matrix before each release:** macOS 14 / 15 / 26 · Windows 10 22H2 / 11 · Android 10 / 13 / 15 / 16 / 17 · iOS 17 / 18 / 26. Networks: home router, mesh, guest Wi-Fi (isolation), phone hotspot.
- **Targets:**
  - text copied on one device is pasteable on another in **under 300 ms** (p95) on a normal home network
  - idle CPU **about 0–1 %**
  - desktop memory **under 150 MB**
  - no noticeable battery drain on Android (measure with Battery Historian)
  - zero echo loops in a 24-hour soak test with 4 devices

---

## 13. Risks & mitigations

| Risk | Impact | Mitigation |
|---|---|---|
| iPhone can't sync in the background | Users expect magic | Clear onboarding, sync on open, one-gesture Shortcuts, Share extension |
| Android blocks background clipboard reads | Sending takes one tap | Notification, tile, Share, text-selection menu; optional power mode |
| The network blocks mDNS/multicast (guest Wi-Fi, isolation, some mesh routers) | Devices aren't found | UDP fallback, connect by IP / QR, remembered addresses, a **Connection test** screen |
| Firewall or antivirus blocks connections | Silent failure | Installer firewall rule (Private networks), clear error messages, diagnostics |
| Dart's TLS can't do mutual auth with self-signed certificates | Design change | Spike C goes first; the signed-challenge fallback is ready |
| The macOS clipboard-privacy alert becomes the default | A prompt on every copy | `accessBehavior` check, "Always Allow" onboarding, detect APIs |
| Android 17 local-network permission is denied | No sync | Explain before asking; show a clear "Permission needed" state |
| Flutter engine inside an Android service | Memory, complexity | It works, and takes about 50 MB on a real phone. A native Kotlin receive path stays plan B |
| The protocol exists twice (Dart + Swift `ClipLite`) | The two drift apart | Keep `ClipLite` tiny (send + fetch), shared test vectors, `PROTOCOL.md` as the single source of truth |
| Sensitive data leaks | Loss of trust | Concealed-type checks, excluded apps, history off switch, E2E encryption, no cloud |
| iPhone has no real "direct download" | iPhone users can't install | Decide Q2 (TestFlight / App Store) |
| Unsigned builds | Gatekeeper / SmartScreen warnings | Apple Developer ID notarization; SignPath (free for open source) for Windows |

---

## 14. Open questions

| # | Question | Proposal |
|---|---|---|
| Q1 | **Product name?** | ✅ Decided: keep **CrossPlatform ClipBoard**, app ID `io.crossp.clipboard` (D7) |
| Q2 | **How will iPhone users install it?** iOS has no general sideloading. Options: TestFlight (paid Apple developer account; builds expire after 90 days), the App Store (open-source apps such as LocalSend and KDE Connect are there for free), or build-from-source only. The Apple Developer Program (US$99/year) is needed anyway to notarize the Mac app | TestFlight during development → free App Store release at v1.0. Desktop and Android stay direct-download |
| Q3 | **License?** | ✅ Decided: **Apache-2.0** (D8) |
| Q4 | **Minimum OS versions?** | macOS 13+, Windows 10 22H2+, Android 10+ (API 29), iOS 17+. The Mac app is built for macOS 13+ since Phase 1 |
| Q5 | **History on by default?** | On, 50 items / 24 h, local only, easy to turn off |
| Q6 | **Send to all devices, or pick one?** | All by default (since Phase 1), with per-device on/off |
| Q7 | **Android power mode in v1?** | No. Add it later as an experimental option |

---

## 15. References

- Apple: [`NSPasteboard.AccessBehavior`](https://developer.apple.com/documentation/appkit/nspasteboard/accessbehavior-swift.enum)
- MacRumors: [Apple to block Mac apps from secretly accessing your clipboard](https://www.macrumors.com/2025/05/12/apple-mac-apps-clipboard-change/) (May 2025)
- Michael Tsai: [Pasteboard privacy preview in macOS 15.4](https://mjtsai.com/blog/2025/05/12/pasteboard-privacy-preview-in-macos-15-4)
- Android: [Local network permission](https://developer.android.com/privacy-and-security/local-network-permission) (Android 17)
- Android: [Secure clipboard handling](https://developer.android.com/privacy-and-security/risks/secure-clipboard-handling)
- Android: [Foreground service timeouts](https://developer.android.com/develop/background-work/services/fgs/timeout) (the `dataSync` limit)
- Android: [`ClipDescription`](https://developer.android.com/reference/android/content/ClipDescription) (`EXTRA_IS_SENSITIVE`, `EXTRA_IS_REMOTE_DEVICE`)
- KDE: [KDE Connect user guide](https://userbase.kde.org/KDEConnect) (Android clipboard workaround)
- Apple: [Local Push Connectivity](https://developer.apple.com/documentation/networkextension/local-push-connectivity)
- Apple: [Wi-Fi Aware](https://developer.apple.com/documentation/wifiaware) and the forum thread [Wi-Fi Aware between iOS 26 and Android](https://developer.apple.com/forums/thread/790195)
- Apple Developer Forums: [Siri / App Intents and the clipboard](https://developer.apple.com/forums/thread/856625)
- LocalSend: [protocol spec](https://github.com/localsend/protocol)
- pub.dev: [`super_clipboard`](https://pub.dev/packages/super_clipboard), [`bonsoir_windows`](https://pub.dev/packages/bonsoir_windows)
- Dart SDK: [HTTPS client-certificate test](https://dart.googlesource.com/sdk/+/stable/tests/standalone/io/https_client_certificate_test.dart)
