# Phase 0: spike results

Recorded on 18 Dec 2026. Mac: macOS 26.4.1 (Apple silicon), Flutter 3.44.4 / Dart 3.12.2.
Windows results come from GitHub Actions (`.github/workflows/ci.yml`, job "Windows").

| Spike | What it answers | Status |
|---|---|---|
| **A** macOS clipboard | Can we notice every copy and write marked clips? | ✅ Passed on macOS |
| **B** Windows clipboard | Same, on Windows | ⏳ Code written; compiled and tested by CI on Windows |
| **C** Mutual TLS | Can Dart do mutual TLS with self-signed keys and pinning? | ✅ Passed on macOS; ⏳ Linux and Windows in CI |
| **D** Discovery | Do devices find each other with Bonjour/mDNS? | ⚠️ Code done; on the Mac it needs your one-time **Allow** for Local Network; cross-device check is yours |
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

## Spike B: Windows clipboard listener and writer ⏳

`packages/clip_platform/windows/clip_platform_plugin.cpp`: a message-only window registered with
`AddClipboardFormatListener`, change events from `WM_CLIPBOARDUPDATE`, a registered marker format,
sensitive-format checks (`ExcludeClipboardContentFromMonitorProcessing`, `CanIncludeInClipboardHistory`
= 0, …), retrying `OpenClipboard`, and the owning `.exe` name as `sourceApp`.

The same integration test as Spike A runs on `windows-latest` in CI. Result: *see the PR's CI run
and update this section.*

## Spike C: mutual TLS with pinned keys ✅ (macOS)

`packages/clip_core/test/spike_c_mtls_test.dart`. Observed on macOS:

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

**Decision:** use standard mutual TLS. The signed-challenge fallback from the plan isn't needed
(unless CI shows Windows or Linux behaving differently).

End-to-end check with the compiled CLI on this Mac (two identities, `serve` + `send` + `peek`
over TLS 1.3): ✅.

## Spike D: Bonjour / mDNS discovery ⚠️

`apps/clip_app/lib/src/discovery.dart` (bonsoir 7.1) advertises `_cpclipboard._tcp` with a random
per-launch instance name and `v=1`, and lists what it finds.

On this Mac, the integration test's own advertisement never appeared and `start()` waited. A service
registered from the shell with `dns-sd -R` **was** visible to `dns-sd -B`. That fits macOS 15+ Local
Network privacy: an app's Bonjour use is blocked until the user clicks **Allow** in the prompt (or
in System Settings › Privacy & Security › Local Network). The test now fails after 30 s with that
hint instead of hanging.

**To finish Spike D (your part):**

1. `cd apps/clip_app && flutter run -d macos`, click **Allow** when macOS asks about the local network.
2. The "Nearby devices" card should show `cpclip-… (this device)`.
3. Run the same app on your Windows PC (`flutter run -d windows`), Android phone and iPhone, all on
   the same Wi-Fi: each should list the others. Note any that don't (guest network? VPN?).

## Phase 0 exit check: Mac ⇄ Windows over the real network

Uses `clipctl` (`tools/clipctl`). Get `clipctl.exe` from the CI run's **clipctl-windows** artifact, or
run `dart run tools/clipctl/bin/clipctl.dart …` where Dart is installed.

```text
On both machines:  clipctl init
Copy each machine's certificate.pem (path printed by init) to the other machine.
On both machines:  clipctl trust <the other machine's certificate.pem>
On Windows:        clipctl serve          (allow it in the Windows Firewall prompt, Private networks)
On the Mac:        clipctl send --to <the PC's IP address> "hello from Mac"
```

The PC should print the text. Then swap roles (`serve` on the Mac, `send` from Windows).

## Spike E: mobile de-risking ⏭

Not started. Next: an Android Quick Settings tile that opens an invisible activity to read the
clipboard, and the iOS Shortcut chains (*Get Clipboard → our App Intent*, *our intent → Copy to
Clipboard*). Both need real devices for the final check.
