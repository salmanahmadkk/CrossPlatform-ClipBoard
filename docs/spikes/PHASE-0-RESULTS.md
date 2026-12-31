# Phase 0: spike results

Recorded on 18 Dec 2026, updated 31 Dec 2026. Mac: macOS 26.4.1 (Apple silicon), Flutter 3.44.4 / Dart 3.12.2.
PC: Windows 11 Pro (x64), Flutter 3.44.7 / Dart 3.12.2. Tests run locally, on each machine.

| Spike | What it answers | Status |
|---|---|---|
| **A** macOS clipboard | Can we notice every copy and write marked clips? | ✅ Passed on macOS |
| **B** Windows clipboard | Same, on Windows | ✅ Passed on Windows 11 |
| **C** Mutual TLS | Can Dart do mutual TLS with self-signed keys and pinning? | ✅ Passed on macOS and Windows; not run on Linux |
| **D** Discovery | Do devices find each other with Bonjour/mDNS? | ✅ Passed between a Mac and a Windows PC; ⏳ Android and iPhone |
| **E** Mobile de-risking | Android tile read, iOS Shortcut chain | ⏭ Not started: next |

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

End-to-end check with the compiled CLI on this Mac (two identities, `serve` + `send` + `peek`
over TLS 1.3): ✅.

## Spike D: Bonjour / mDNS discovery ✅ (Mac ⇄ Windows)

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

**To finish Spike D:** repeat the two-device test with an Android phone and an iPhone.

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

## Spike E: mobile de-risking ⏭

Not started. Next: an Android Quick Settings tile that opens an invisible activity to read the
clipboard, and the iOS Shortcut chains (*Get Clipboard → our App Intent*, *our intent → Copy to
Clipboard*). Both need real devices for the final check.
