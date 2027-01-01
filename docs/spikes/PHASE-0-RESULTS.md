# Phase 0: spike results

Recorded on 18 Dec 2026, updated 1 Jan 2027. Mac: macOS 26.4.1 (Apple silicon), Flutter 3.44.4 / Dart 3.12.2.
PC: Windows 11 Pro (x64), Flutter 3.44.7 / Dart 3.12.2. Tests run locally, on each machine.

| Spike | What it answers | Status |
|---|---|---|
| **A** macOS clipboard | Can we notice every copy and write marked clips? | ✅ Passed on macOS |
| **B** Windows clipboard | Same, on Windows | ✅ Passed on Windows 11 |
| **C** Mutual TLS | Can Dart do mutual TLS with self-signed keys and pinning? | ✅ Passed on macOS and Windows; not run on Linux |
| **D** Discovery | Do devices find each other with Bonjour/mDNS? | ✅ Passed between a Mac and a Windows PC, a real Android phone and a real iPhone |
| **E** Mobile de-risking | Can one tap send and receive on a phone? | ✅ Passed on a real Android phone and a real iPhone. On iPhone, each tap opens our app |

## Spike A: macOS clipboard watcher and writer ✅

`packages/clip_platform/example/integration_test/plugin_integration_test.dart`, run with
`flutter test integration_test -d macos` against the real pasteboard: **4/4 passed**.

- A copy from another app is detected (poll of `changeCount` every 100 ms in the test, 300 ms default)
  and reported with `fromSync: false`.
- Our own write carries `io.crossp.clipboard.clip-id`; the watcher reports `fromSync: true` with the
  right clip ID, so the sync engine won't echo it.
- A clip with `org.nspasteboard.ConcealedType` is flagged `concealed` and its text is **not read**.
- Copying the same text twice still produces two events (`changeCount` changes every time).
- App Nap: the watcher holds a `.userInitiatedAllowingIdleSystemSleep` activity while watching.
  Battery impact still needs measuring (Phase 6).
- **Added in Phase 1:** `changeCount` goes up when an app *clears* the clipboard, not when it then adds the
  text or marks it as a password. Reading at once missed copies, and sometimes read a password before it was
  marked. Now the watcher waits until nothing was added for 50 ms. The app looks every 150 ms. Copies were
  just as fast after its window had been hidden for 85 s.

## Spike B: Windows clipboard listener and writer ✅

`packages/clip_platform/windows/clip_platform_plugin.cpp`: a message-only window registered with
`AddClipboardFormatListener`, change events from `WM_CLIPBOARDUPDATE`, a registered marker format,
sensitive-format checks (`ExcludeClipboardContentFromMonitorProcessing`, `CanIncludeInClipboardHistory`
= 0, …), retrying `OpenClipboard`, and the owning `.exe` name as `sourceApp`.

The same integration test as Spike A, run with `flutter test integration_test -d windows` against the
real clipboard: **4/4 passed** on 31 Dec 2026. The C++ plugin compiled the first time, with no compiler
warnings.

### Windows checks to run on a PC

To repeat the Windows results. Needs Flutter 3.44 and Visual Studio 2022 with the "Desktop development with C++" workload.

```powershell
git clone https://github.com/salmanahmadkk/CrossPlatform-ClipBoard.git
cd CrossPlatform-ClipBoard
flutter pub get

# Spike C: mutual TLS. The "SPIKE-C windows ..." lines are the results.
cd packages/clip_core; dart test --reporter expanded; cd ../..

# Spike B: compiles the C++ plugin and tests it. It uses the clipboard and restores plain text only.
cd packages/clip_platform/example; flutter test integration_test -d windows; cd ../../..

# clipctl.exe for the Mac-Windows check at the end of this page
dart compile exe tools/clipctl/bin/clipctl.dart -o clipctl.exe
```

## Spike C: mutual TLS with pinned keys ✅ (macOS and Windows)

`packages/clip_core/test/spike_c_mtls_test.dart`. macOS and Windows 11 gave the same result for every
probe:

| Probe | Result |
|---|---|
| Paired client (its certificate is a server trust anchor) | ✅ accepted, identified by its key |
| Stranger with its own self-signed certificate | 🔒 **rejected in the TLS handshake** |
| Client with no certificate | TLS completes, app layer answers `403` |
| Trusting a new peer while the server runs | ✅ accepted on the next connection, no restart |
| Server key doesn't match the client's pin | 🔒 client aborts the handshake |
| Certificate valid 825 days, no extensions | ✅ |
| Certificate valid 3650 days, no extensions | ✅ |
| keyUsage + extendedKeyUsage (made by `basic_utils`) | ❌ BoringSSL can't parse it, so we don't add these extensions |

**Decision:** use standard mutual TLS. The signed-challenge fallback from the plan isn't needed.

> **Correction (1 Jan 2027):** this spike missed a trap. Its pinning looked at the certificate that Dart's
> `badCertificateCallback` gets, and that is the *last* one the server sends. A stranger could add the
> certificate of a paired device after its own and was accepted. Fixed in Phase 1 by checking
> `SecureSocket.peerCertificate`: see [`SECURITY.md`](../SECURITY.md#3-trust-model). The test here still
> shows that a stranger without that trick is refused.

End-to-end check with the compiled CLI on this Mac (two identities, `serve` + `send` + `peek`
over TLS 1.3): ✅.

## Spike D: Bonjour / mDNS discovery ✅

`apps/clip_app/lib/src/discovery.dart` (bonsoir 7.1) advertises `_cpclipboard._tcp` with a random
per-launch instance name and `v=1`, and lists what it finds.

**Two real devices:** a Mac and a Windows 11 PC on the same network found each other, in both
directions, with the right address and port (31 Dec 2026). To repeat it, start both halves at about the
same time, each with the other one's name:

```text
cd apps/clip_app
flutter test integration_test -d macos   --dart-define=ME=cpclip-mac --dart-define=PEER=cpclip-pc
flutter test integration_test -d windows --dart-define=ME=cpclip-pc  --dart-define=PEER=cpclip-mac
```

**One device:** the app finds its own advertisement on macOS and on Windows. On macOS it also finds a
service registered by another process.

What we learned:

- **macOS asks for Local Network access.** The first run, on 18 Dec, hung: macOS 15+ blocks an app's
  Bonjour use until the user clicks **Allow** in the prompt (or in System Settings › Privacy & Security ›
  Local Network). Onboarding has to explain this prompt, and the app must not wait forever for it. The
  test now fails after 30 s with that hint.
- **"Updated" can come before "resolved".** The first run on Windows listed a device with port 0. The
  library sends "updated" for repeated announcements before it has looked up the port, and its Android
  code can do the same. The app now ignores a service until its port is known. A unit test
  (`apps/clip_app/test/discovery_test.dart`) replays that order of events.
- **On iPhone, devices can be found before there is a screen.** A shortcut starts the app in the background,
  and discovery runs there too. The screen, built later, missed the list and stayed on "Searching…".
  `DeviceDiscovery.devices` now gives every new listener the devices found so far (unit test).
- **Leaving the iPhone app is fine.** iOS froze the app half a second after going Home. Opened again 30 s
  later, it listed a device that had appeared in the meantime. Still to check on a real iPhone: the same
  after a long time with the screen locked.
- **Android's host name is just `localhost`**, so the app needs another source for the name people see.

**Real phones (1 Jan 2027),** on the same Wi-Fi as the Mac:

- **Samsung Galaxy S22 Ultra (Android 16):** the two-device test above passed in both directions, and each
  found the other within about 2 seconds.
- **iPhone 17 Pro (iOS 27.2):** the Mac finds the iPhone. The iPhone finds everything that is announced on
  the network, and connects to a test server on the Mac. A Mac can start this check without touching the
  phone: see `runIfAskedByMac` in `apps/clip_app/ios/Runner/ClipIntents.swift`.

## Phase 0 exit check: Mac ⇄ Windows over the real network ✅

Uses `clipctl` (`tools/clipctl`). Build `clipctl.exe` with the [Windows steps](#windows-checks-to-run-on-a-pc)
above, or run `dart run tools/clipctl/bin/clipctl.dart …` where Dart is installed.

```text
On both machines:  clipctl init
Copy each machine's certificate.pem (path printed by init) to the other machine.
On both machines:  clipctl trust <the other machine's certificate.pem>
On Windows:        clipctl serve          (allow it in the Windows Firewall prompt, Private networks)
On the Mac:        clipctl send --to <the PC's IP address> "hello from Mac"
```

The PC should print the text. Then swap roles (`serve` on the Mac, `send` from Windows).

**Both directions work (31 Dec 2026).** The PC sent `hello from Windows` to the Mac, and the Mac sent
`hello from Mac` to the PC, over TLS 1.3, with both devices checking each other's key each time.

**Windows Firewall blocked Mac → PC at first.** Its prompt for `clipctl.exe` had been closed without
allowing it, and Windows then added inbound *block* rules for the program (TCP and UDP, Private
networks). From the Mac, the connection just timed out. The PC could still send, so nothing there showed
that receiving was broken. Discovery wasn't affected. The fix: Windows Security › Firewall & network
protection › Allow an app through firewall, then tick `clipctl.exe` for **Private**.

What this means for the app:

- The installer has to add the allow rule, and the app has to notice when it can't be reached and explain
  the fix.
- A PC can be on two networks at once with different firewall profiles (here Ethernet was *Private* and
  Wi-Fi was *Public*). The app should try all of a device's addresses, not only the first.

## Spike E: one tap to send and receive on a phone ✅

Phones don't let an app watch the clipboard in the background, so sending takes one tap. This spike checks
that one tap is really enough. It passed on a real Android phone and on a real iPhone. On iPhone, each tap
opens our app.

**The test app doesn't send the text to other devices yet.** That starts in Phase 1.

### Android ✅

A Quick Settings tile and a notification button open an invisible activity
(`SendClipboardActivity.kt`). It gets the focus for a moment, reads the clipboard and closes.

| Check | Result |
|---|---|
| **Samsung Galaxy S22 Ultra (Android 16):** tile 4 times, notification button once | ✅ 5/5, 0.1–0.2 s after the tap |
| **Same phone:** write from the background, paste in another app | ✅ |
| **Same phone:** read from the background without the activity | ❌ Android refuses, as expected |
| Emulator: tap the tile 5 times in a row | ✅ 5/5 exact text, back in the same app each time, 0.9–1.1 s |
| Emulator: tap the tile while our app isn't running | ✅ exact text, 1.3 s and 2.1 s |
| Emulator: a password marked as sensitive | 🔒 not read, and not in the log |
| Emulator: phone locked with a PIN | 🔒 nothing is read until the PIN is entered |

- Read in `onWindowFocusChanged(true)`. In `onResume` the app doesn't have the focus yet, and Android
  refuses.
- **Say where the text went.** The test app answered "clipboard read, 12 characters", and the tester took
  that for "sent" and looked for the text on the Mac. The real message has to name the devices that got it.
- **Say that Android needs no button to receive.** The tester looked for one in Quick Settings. There is
  none, because the app can put a received text on the clipboard by itself.
- Android 13+ can offer to add the tile from inside the app, but it lands on the **second page** of Quick
  Settings. Setup has to say: drag it to the first page.

### iPhone ✅

**iOS lets only the app on the screen use the clipboard.** The first version of our buttons used it in the
background. That worked in the simulator. On a real iPhone the button did nothing: iOS ran our action 4 times
out of 4, gave it "no text", and never asked "Allow Paste?". An Apple engineer
[says](https://developer.apple.com/forums/thread/706761) this is on purpose. Writing is ignored in the same
way. So now both buttons open our app.

A clipboard test in the simulator proves nothing about a real iPhone. The test app now refuses in the
simulator what a real iPhone refuses.

| Check | Simulator (iOS 26.5) | iPhone 17 Pro (iOS 27.2) |
|---|---|---|
| **"Send Clipboard" in Control Center** opens our app and reads the clipboard there | ✅ also when the app wasn't running | ✅ 223 characters |
| **"Receive Clipboard" in Control Center** opens our app and writes it there, then paste in Notes | ✅ | ✅ |
| Our action runs in the background and reads the clipboard | ⚠️ works, but only here | ❌ 4/4: no text, no question |
| Our action runs in the background and writes it | ⚠️ works, but only here | ❌ ignored |
| Apple's *Get Clipboard* → *Send to My Devices* | ❓ *Get Clipboard* returns nothing here. Text typed into our action does arrive | ⏳ Phase 4 |
| *Get Latest Clip* → Apple's *Copy to Clipboard* | ✅ | ⏳ Phase 4 |
| Ready-made shortcuts, with nothing to set up | ❓ listed, but they can't run here: "Unable to run App Shortcut" | ❓ the tester found none |

The ❓ in the simulator don't come from our code. The log shows Apple's own action failing, and a minimal Swift
app without Flutter can't run its ready-made shortcut either. Others
[report the same](https://developer.apple.com/forums/thread/836585) for this version of Xcode and the
simulator.

- **There are two ways, and each has a price:**
  1. Our own buttons: nothing to set up, but our app comes to the screen.
  2. Shortcuts with Apple's clipboard actions and our *Send to My Devices* or *Get Latest Clip*: the user
     stays in the app they are in, but has to set them up once. They fit Back Tap and the Action Button.
- **The buttons** are in an extension (`ios/ClipControls`, iOS 18+). `openAppWhenRun` makes iOS open our app
  and run the action there. For that, the actions have to be in both targets (`ios/Shared`). iOS 18 to 25
  aren't checked yet.
- **Say why nothing was read.** `UIPasteboard.hasStrings` never asks the user, so the app can tell "pasting
  wasn't allowed" from "no text was copied".
- **Ready-made shortcuts are easy to miss.** On the real iPhone (iOS 27.2) the tester found none in the
  Shortcuts app. Apple [puts them](https://support.apple.com/guide/shortcuts/run-app-shortcuts-apd43295406d/ios)
  behind the icon at the top left, and in the iOS 27.3 betas they are
  [reported missing](https://developer.apple.com/forums/thread/862020). Our app now has Apple's button that
  opens the right page.
- iOS asks "Allow Paste?" each time our code reads, until the user sets **Settings › Apps › CrossPlatform
  ClipBoard › Paste from Other Apps** to **Allow**. After that it only shows a short note. Writing never asks.
- In the Shortcuts app, a result message stays on screen until the user taps Done, so the real actions
  should stay silent when all went well.
- **Dart runs too.** When an action starts the app in the background, the Flutter side starts with it. The
  planned second client in Swift (`ClipLite`) may only be needed for the Share extension. To check in Phase 4.
- To decide in Phase 4: may the buttons run while the iPhone is locked? (`authenticationPolicy`)

**Left for Phase 4:** the two shortcuts with Apple's clipboard actions, on a real iPhone.
