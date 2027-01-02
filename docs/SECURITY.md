# Security design (v1)

> Status: threat model and design, as built for text between Mac, Windows and Android. Nobody
> outside the project has reviewed it yet. Update it whenever the protocol, the storage or how we
> read the clipboard changes.

## 1. What we protect

| Asset | Why it matters |
|---|---|
| Clipboard contents | Can hold passwords, messages, addresses, private files |
| Device private keys | Whoever has one can pose as that device to the whole group |
| The paired-device list | Decides who receives your clipboard |
| Files received from other devices | Could be malicious |

## 2. Who might attack

| Attacker | Can do | Main defence |
|---|---|---|
| **Passive** listener on the same Wi-Fi (café, office, hotel) | See traffic, mDNS adverts | TLS 1.3 everywhere; adverts carry no name or stable ID |
| **Active** attacker on the same network | Intercept or redirect connections, pretend to be a device, probe ports | Mutual TLS with pinned keys: strangers fail the TLS handshake (Spike C), and clients only talk to the key they expect |
| A **malicious app** on the same computer or phone | Read the clipboard itself, read our files | OS sandboxing; keys in Keychain / Credential Manager / Keystore (not yet, see [section 5](#5-key-storage)); we don't add new exposure |
| A **lost or stolen** paired device | Keeps receiving clips | Remove it on **each** of your other devices for now; removal spreads to the whole group later (Phase 3) |
| A **compromised** paired device | Sends junk or huge clips, adds devices | Size and rate limits, file-name cleaning, never auto-open files; it's trusted by design, so detection is limited |

Out of scope: an attacker with full control of an unlocked device, and attacks on the OS clipboard itself.

## 3. Trust model

- There is no server and no account. Trust comes only from **pairing**, which needs the user's action
  on both devices.
- Every device has a long-term ECDSA P-256 key. Its **device ID** is the SHA-256 of the public key.
- A device accepts TLS clients only if their certificate is one of its paired devices' (trust
  anchors = paired certificates), and as a client it accepts a server only if the key matches the
  device it meant to reach (pinning).
- **Spike C result (macOS and Windows):** an unknown self-signed client certificate is rejected during the TLS
  handshake, before any HTTP request is read. A client with no certificate gets through TLS but
  receives `403` from the app layer, except for `GET /v1/info` and, while the user has pairing open,
  the pairing requests. The app on Android (16) passes the same checks.
- **Which certificate counts:** only the one whose key the other side has used in the handshake.
  Certificates are public, and anyone can send the one of a paired device after their own. Dart asks us
  about the *last* certificate in the list, so our first version took a stranger for a paired device and
  sent it every copy (found in a review on 1 Jan 2027, before any release). Now the client checks
  `SecureSocket.peerCertificate` before it sends anything. `connect_test.dart`, `pairing_test.dart` and
  `clip_node_test.dart` in `packages/clip_core/test` repeat the attack.
- **Removing a device** takes effect at once: every request is checked against the list of paired
  devices, before and after its content is read, and nothing is sent to it any more. The TLS layer can't
  forget its certificate before the app restarts, so until then it gets through the handshake, but only
  to a `403`.
- A paired device can only send clips that were copied **on it**. It can't pose as another one.

## 4. Pairing

### 6-digit code (between any two devices, built)

Both devices show a 6-digit code, and the user confirms on both that it is the same. This is the idea
behind Bluetooth's "numeric comparison". [`PROTOCOL.md`](PROTOCOL.md#pairing) has the messages.

1. The initiator connects over TLS and learns the responder's key. It sends its own certificate and a
   **commitment**: a hash of its random number `nonceI`.
2. The responder answers with its own random number `nonceR`.
3. Only now does the initiator reveal `nonceI`, and the responder checks it against the commitment.
4. Both work out the code from **both device IDs and both random numbers**.

**Why it is safe:** someone in the middle has to use their own key towards each device, so the two
devices work out their codes from different IDs. To make the codes match anyway, the attacker would have
to choose a random number that leads to a certain code. But whoever speaks first is bound by the
commitment, and whoever speaks second hasn't seen the other number yet. So every try is a blind guess:
**1 in 1,000,000**.

- The attacker can look at the responder's answer before showing a code there, and start again if it
  doesn't fit. That's why pairing closes after **10 requests**: at most 1 in 100,000 each time the user
  opens pairing.
- Only the user opens pairing. It closes by itself after 10 minutes, or 2 minutes after a code has appeared.
- While a code is on the screen, no other device can replace it. Otherwise the user could say "same" to
  the wrong one.
- **Nothing is saved before both users have said "same".** Until then, the device name isn't proven
  either, and the code is what counts. If the codes differ, the user says so, and pairing ends on both.
- The initiator doesn't prove in this exchange that it has the private key for its certificate. That
  gives nothing away: without the key, it can't open a TLS connection afterwards.

### QR code (phone ↔ device with a screen, Phase 3 design)

The QR holds the addresses, port, the showing device's device ID and a one-time 128-bit secret valid for
2 minutes. The scanning device pins the device ID from the QR, then proves it knows the secret with
`HMAC-SHA256(secret, "cpclipboard-pair-v1" ‖ idA ‖ idB)`. Nobody can get in the middle without
seeing the screen.

## 5. Key storage

| Where | What |
|---|---|
| **App on Mac, test versions** | `~/Library/Application Support/io.crossp.clipboard/`, a folder that only the user's own account can open (mode `700`) |
| **App on Windows, test versions** | `%LOCALAPPDATA%\CrossPlatform ClipBoard\`, which Windows keeps private to the user |
| `clipctl` (developer tool) | `~/.clipctl/`, mode `700` |
| **App on Android, test versions** | The app's private storage, which no other app can read. The folder `no_backup` also stays out of backups and doesn't move to a new phone |
| iPhone test app | No identity. It doesn't share anything yet |
| **Before the first public release** | macOS/iOS Keychain, Windows Credential Manager (DPAPI), Android Keystore. iOS extensions share a Keychain access group |

`identity.json` holds the private key, `devices.json` the paired devices. Until the key moves to the system's
key store, on a computer **any program that runs as the same user can read it** and then pose as this device. It waits
for the installers, because test versions aren't signed with a fixed identity: macOS would ask for the
login password again for every new build.

## 6. Sensitive clipboard content

The clipboard plugin checks these **before reading any content**. If one is present, the clip is
flagged `concealed`, its text is never read, and the sync engine never sends it.

| Platform | Markers |
|---|---|
| macOS | `org.nspasteboard.ConcealedType`, `org.nspasteboard.TransientType`, `org.nspasteboard.AutoGeneratedType`, `com.agilebits.onepassword`, `de.petermaurer.TransientPasteboardType` |
| Windows | `ExcludeClipboardContentFromMonitorProcessing`, `Clipboard Viewer Ignore`, `CanIncludeInClipboardHistory` = 0, `CanUploadToCloudClipboard` = 0 |
| Android | `ClipDescription.EXTRA_IS_SENSITIVE`, which apps set since Android 13 |

**On a Mac, a copy isn't there all at once.** Chrome, for example, clears the clipboard, adds the text, and
marks a password as the very last step. macOS only reports the first step. So the plugin reads a copy only
when nothing was added to it for 50 ms. Without this, it sometimes read a password before it was marked, and
missed a copy completely when it looked right after the clipboard was cleared. Tests repeat this with the real
clipboard (`plugin_integration_test.dart`). On Windows, apps normally keep the clipboard locked until their copy
is complete.

When a password manager clears the clipboard after a while, that isn't sent either. The other devices
keep what they had.

**On Android,** the app reads the clipboard only when the user opens it, or taps its notification or "Send
clipboard", and Android 12+ shows a message then. The app doesn't read a copy that is marked as sensitive, and
says so instead of sending it.

Tests with the real clipboards of macOS, Windows and Android use one marker each:
`org.nspasteboard.ConcealedType`, `ExcludeClipboardContentFromMonitorProcessing` and `EXTRA_IS_SENSITIVE`. The
other markers still need tests.

## 7. Input limits

- Requests may have up to 16 KiB, clips about 6 MB (1,000,000 characters, even if all of them are escaped),
  and answers 64 KiB. Anything longer is refused while it arrives (`413`).
- Whether a caller may send something is checked **before** the body is read.
- Every field is checked for its type, length and range. A certificate must hold exactly one P-256 key and
  be readable by the TLS library.
- Device names are shown on one line, without invisible characters, and at most 40 characters long.
- Waiting for another device always has a time limit.
- Later: per-device rate limits, a maximum number of parallel transfers, and fuzz tests for every parser
  (Phase 6).
- Incoming file names (Phase 5) are cleaned: no `..`, no absolute paths, no reserved Windows names
  (`CON`, `NUL`, …) or control characters. Size and SHA-256 are checked, and files are never
  opened automatically.

## 8. Privacy

- mDNS adverts: the protocol version and a random name only. The name is new on every launch, after waking up
  and in every new network.
- Anyone in the network who connects to the app can still recognise a device by its **device ID**, which is
  the same everywhere. It says nothing about the person or the device. Someone who only listens can't see it:
  TLS 1.3 encrypts the certificates.
- A device tells its name only to paired devices, and **to everyone in the network while the user has pairing
  open** (at most 10 minutes). Otherwise the user couldn't pick it from a list.
- No analytics or telemetry. Clipboard history stays on the device.
- Logs must never contain clipboard contents or keys. The app shows only how long a copy was, never the text.
  Its notification on Android doesn't either, since that is also on the lock screen. Two development tools can
  show text, on the screen only: the iPhone test app, and `clipctl run --show-text`.

## 9. Open issues

1. **Keys are in files** in test versions, see [section 5](#5-key-storage).
2. **Certificate renewal:** certificates expire after 825 days. A paired device must accept a
   renewed certificate signed by the same key (Phase 3).
3. **Removing a device and key rotation** across the group (Phase 3).
4. **Windows' own clipboard sync:** if the user has turned on "Sync across your devices" in Windows, what we write
   to the clipboard could also go to Microsoft's cloud, like every other copy on that PC. We could mark our
   clips with `CanUploadToCloudClipboard = 0`. The same question comes up for Apple's Universal Clipboard.
5. **macOS pasteboard privacy:** if Apple turns the alert on by default, onboarding must ask for
   "Always allow".
6. **Server-side TLS on iOS and Linux** is untested so far. Run Spike C there before relying
   on it: see `docs/spikes/PHASE-0-RESULTS.md`.
7. **Other apps on an Android phone can send text** to the user's devices: "Send to my devices" is open to all
   apps, like every entry of the Share menu. They can't read anything that way, and a message on the screen says
   what was sent and where.
8. A security review of pairing before v1.0 (Phase 6).
