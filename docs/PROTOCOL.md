# Wire protocol (v1)

> Status: what the app speaks since Phase 1: text between Mac, Windows and Android. Implemented in
> `packages/clip_core`; `tools/clipctl` uses the same code. `docs/PLAN.md` section 5 has the
> reasoning. When the code and this document disagree, fix one of them in the same change.

## 1. Device identity

| | |
|---|---|
| Key | ECDSA P-256, created on first launch, never leaves the device |
| Certificate | Self-signed X.509 v3, valid 825 days, starts 1 day in the past (clock skew), random 127-bit serial number |
| Subject | `CN=CrossPlatform ClipBoard <serial number>`. **Every certificate needs its own**, see [Transport](#3-transport) |
| Extensions | **None.** Spike C: certificates with keyUsage/extendedKeyUsage made by `basic_utils` can't be parsed by BoringSSL |
| Device ID | `hex(SHA-256(SubjectPublicKeyInfo DER))`, 64 lowercase hex characters. It identifies the key, so a renewed certificate keeps the same ID |
| Name | What the user calls the device. Whoever receives one cleans it: one line, no invisible characters, at most 40 characters |

A test vector made with OpenSSL is in `packages/clip_core/test/identity_test.dart`.

## 2. Finding devices

### Discovery (DNS-SD / mDNS)

| Field | Value |
|---|---|
| Service type | `_cpclipboard._tcp` |
| Instance name | `cpclip-` + 8 random hex characters, **new on every launch**, after waking up and on every network change |
| Port | The device's HTTPS port (`47873`, or any free port if that one is taken) |
| TXT | `v=1` (protocol version). Nothing else |

A discovered service with port `0` isn't resolved yet. Ignore it until its port is known.

The advertisement deliberately carries **no device name and no device ID**. To find out who it is,
a device connects over TLS without a client certificate and looks at the key in the server's
certificate. If it belongs to a paired device, it remembers the address and says
[hello](#post-v1hello).

### Known addresses

- A device remembers the last 6 addresses of every paired device, the latest first.
- To connect, it tries them in that order and gives each a head start of 250 ms. The first one
  that answers **with the right key** wins. After 3 seconds it gives up.
- Devices listen on IPv4 only for now.
- The user can also type an address when pairing.

Later: QR codes, and UDP announcements on desktop and Android.

## 3. Transport

- HTTPS (HTTP/1.1) over **TLS 1.3 minimum** (`SecurityContext.minimumTlsProtocolVersion`).
- **Server:** presents its certificate and *requests* (does not require) a client certificate.
  The certificates of paired devices are its **only trust anchors**.
  - Spike C (macOS and Windows): a client with an unknown self-signed certificate is **rejected in
    the TLS handshake**; a client with no certificate completes TLS but gets `403` from the app
    layer.
  - A newly paired device is accepted on its next connection, without a restart.
  - The TLS layer can't forget a certificate while it runs. So every request is checked against
    the list of paired devices too, and a removed device gets `403` at once.
  - ⚠️ BoringSSL (Windows, Android, Linux) looks up trusted certificates **by subject**. Of several
    with the same one it finds only the first, and refuses the other devices in the handshake.
    macOS doesn't mind. Our first test versions gave every certificate the subject
    `CN=CrossPlatform ClipBoard device`, so a Windows PC could work with only one of its devices.
- **Client:** trusts **no** CA. It accepts a server only if `deviceId(serverCertificate)` is the
  device it meant to reach (pinning), and sends no request before this check. It shows its own
  certificate, except for pairing and for `GET /v1/info` to a device that isn't paired.
  - ⚠️ `serverCertificate` must be the certificate whose key the server **has used in the
    handshake**: the first one it sends, `SecureSocket.peerCertificate` in Dart. Dart's
    bad-certificate callback gets the **last** one. A server can send any certificate after its
    own, and the one of a paired device is no secret. So the callback alone proves nothing.
- The server identifies the caller with `deviceId(clientCertificate)`.
- Connections stay open for 15 seconds, for copies in quick succession. If one turns out to be
  dead (the computer slept), the request is repeated once on a new one.

Bodies are JSON objects in UTF-8. A request may have up to 16 KiB, a clip up to 6,001,024 bytes,
and an answer up to 64 KiB. Receivers ignore fields they don't know and check all others.

### Errors

Every answer that isn't `200` has the body `{"error": "<code>"}`:

| Status | Code | When |
|---|---|---|
| 400 | `bad_request` | Not JSON, or a field is missing or out of range |
| 403 | `not_paired` | No or unknown client certificate, for a request that needs one. Or the device was removed while it was sending |
| 403 | `pairing_closed` | Pairing isn't open here, or this pairing has ended |
| 404 | `not_found` | Unknown path or method |
| 408 | `too_slow` | No data for 10 seconds |
| 409 | `busy` | Already pairing with another device |
| 413 | `too_large` | Body or text over the limit |
| 500 | `failed` | For example, another app kept the clipboard locked. Trying again can help |

**A device that was removed** sees the TLS handshake fail, or `not_paired`. In the first case it
can't tell this from a broken connection, so it asks `GET /v1/info` without its certificate. If
that works, it was removed there.

## 4. Requests

| Method | Path | Caller | Phase |
|---|---|---|---|
| GET | `/v1/info` | anyone | 0 |
| POST | `/v1/hello` | paired devices | 1 |
| POST | `/v1/clips` | paired devices | 1 |
| POST | `/v1/pair/start`, `/reveal`, `/answer` | anyone, only while the user has pairing open | 1 |
| GET | `/v1/clips/{id}/items/{n}` | paired devices | 2 |
| POST | `/v1/group` | paired devices | 3 |
| GET | `/v1/clips/latest` | paired devices | 4 |

### `GET /v1/info`

```json
{ "protocol": 1, "deviceId": "9b4b2840…", "pairing": false, "name": "My MacBook" }
```

`pairing` says whether the user has pairing open right now. `name` is included only for a paired
caller, and **for everyone while pairing is open**, because the user has to pick the device from a
list.

### `POST /v1/hello`

"I'm here, and this is the port I listen on."

```json
{ "name": "My MacBook", "port": 47873, "clock": { "wall": 1798790400000, "counter": 0 } }
```

```json
{ "name": "My PC", "clock": { "wall": 1798790400150, "counter": 2 }, "reachable": true }
```

Before it answers, the receiver **connects back** to the caller's address and `port` (TLS only, at
most 2 seconds). If that works, it remembers the address as the best one. `reachable` says whether
the receiver can connect to the caller: just now, or to any of its addresses in the last 10 seconds.
If not, the caller's own firewall is probably in the way: it can send, but never receives. This is
how the app notices a blocked Windows Firewall. `reachable` is left out if the receiver has "no
route" to the caller. Then the reason is the receiver itself: a Mac on which the user hasn't allowed
the app to use the local network.

**One failure proves nothing.** A slow connection looks just like a firewall, and so does a caller
that falls asleep right after its hello. So both of them try again, after 1, 2, 4, 8, 15 and 30
seconds:

- **The receiver** says hello itself. When that gets through, both devices know better: whoever gets a
  request from the other device isn't blocked, even if an answer that arrives later says so. A receiver
  that got through in the last 10 seconds doesn't say hello. Otherwise two devices that can't connect
  *back* to each other would never stop.
- **The caller** says hello again when it hears `"reachable": false`. If the receiver can't connect back
  a second time within a minute, then the caller is there, but something is in the way. Only then does
  the app show it as blocked. Before that, it is just not reachable, like a device that is off.

A device says hello when it starts, wakes up or changes the network, when discovery finds the
other device or loses it, when the user opens the window, and after pairing.

### `POST /v1/clips`

The device on which the user copied sends the clip to each of its paired devices. Nobody passes on
the clips of others, so `origin` must be the caller.

```json
{
  "id": "5f0c1a8e9b7d4c62a1e03b58d7f6c294",
  "origin": "9b4b2840…",
  "clock": { "wall": 1798790400000, "counter": 0 },
  "ageMs": 12,
  "items": [{ "type": "text/plain", "inline": "hello from Mac" }]
}
```

| Field | |
|---|---|
| `id` | 16 random bytes, hex |
| `clock` | When it was copied, as a [hybrid logical clock](#5-sync-rules) |
| `ageMs` | How long ago it was copied, by the sender's own clock, worked out right before sending |
| `items` | The same content in different formats, at most 100. Phase 1 uses the first `text/plain` with `inline` text. Line ends are `\n` on the wire |

A text may have up to 1,000,000 UTF-16 code units. Android phones take only 250,000, because Android
hands a copy from app to app in one piece of at most 1 MB. A longer text is refused with `413`. The
answer says what became of it:

```json
{ "result": "applied" }
```

| Result | Meaning |
|---|---|
| `applied` | It's on the clipboard |
| `duplicate` | The same text, or this very clip, was already there |
| `stale` | The device has a newer copy |
| `expired` | It was copied more than 2 minutes ago |
| `paused` | The user has paused sharing on that device |
| `unsupported` | Nothing in it that the device can use |

Every result means that it arrived, so the sender stops. If nobody answers, or the answer is a
`5xx`, it tries again after 1, 2, 4, 8, 15 and then every 30 seconds, and at once when the device
shows up again. It gives up when the clip is 2 minutes old, or when the user copies another text.

### Pairing

[`SECURITY.md`](SECURITY.md) section 4 explains why this is safe. The **initiator** (I) is the
device where the user picked the other one, the **responder** (R). The initiator doesn't show a
client certificate, because the responder doesn't trust it yet.

```mermaid
sequenceDiagram
    participant I as Initiator
    participant R as Responder
    Note over I,R: The user has opened pairing on both
    I->>R: TLS: gets R's certificate, so it knows idR
    I->>R: POST /v1/pair/start {certificate, name, port, commitment}
    R-->>I: {session, name, nonce: nonceR}
    I->>R: POST /v1/pair/reveal {session, nonce: nonceI}
    R->>R: checks the commitment
    R-->>I: {}
    Note over I,R: Both show the same 6 digits
    loop every 300 ms, until both users have answered
        I->>R: POST /v1/pair/answer {session, answer}
        R-->>I: {answer}
    end
    Note over I,R: Both said "same": each saves the other's certificate
```

| Field | |
|---|---|
| `certificate` | The initiator's certificate, DER in base64 |
| `port` | Where the initiator listens |
| `nonce` | 32 random bytes, hex, new for every pairing |
| `session` | 16 random bytes, hex. Names this pairing |
| `answer` | What the user of the sending device said so far: `waiting`, `same` or `different` |

```text
commitment = hex(SHA-256("cpclipboard-pair-commitment-v1\n" + idI + "\n" + idR + "\n" + nonceI))

h          = SHA-256("cpclipboard-pair-code-v1\n" + idI + "\n" + idR + "\n" + nonceI + "\n" + nonceR)
code       = first 6 bytes of h as a big-endian number, modulo 1,000,000, with leading zeros
```

IDs and nonces are in lowercase hex. Test vector: idI = `aa` × 32, idR = `bb` × 32, nonceI =
`01` × 32 and nonceR = `02` × 32 give the code `185107` and the commitment
`982cbb33a1e4f53fbe7cb36095377d1b2049529f11a7806cb4762ef921648187`.

- Pairing closes by itself after 10 minutes, so that there is time to walk to the other device, and
  after 10 `start` requests. Once the code is there, the users have 2 minutes to compare it. If the
  other device is silent for 10 seconds, pairing fails.
- Closing pairing, or any error, counts as `different`.
- If both users pick each other at the same moment, the device with the lower ID answers `busy`
  and stays the initiator.

## 5. Sync rules

The newest copy wins on every device, wherever it was made. Copies that stay on a device
(passwords, images, while paused) count too: an older clip that arrives late must not replace
them.

**Which copy is newer?** Every device remembers when the newest copy was made, by its own clock.
For a received clip that is *now minus `ageMs`*, so it doesn't matter if the clocks of two devices
differ.

- More than 2 seconds apart: the later copy wins.
- Closer together, this isn't precise enough, and two devices could each take the other one's
  clip. Then the higher `clock` wins, and after that the higher `origin`. Every device comes to
  the same answer.

**Hybrid logical clock:** `wall` is the time in milliseconds since 1970 on the device where the
user copied, or the highest `wall` it has seen so far if that is ahead. In the second case
`counter` goes up by one. Devices exchange their clocks in `hello` and with every clip. Two limits
keep one wrong clock from spoiling all of them: a clock that is more than 1 day ahead of a device's
own is not taken over, and after the `counter` 2,147,483,647, `wall` goes up by 1 instead.

**No echo.** Every clip this app writes carries a private clipboard format named
`io.crossp.clipboard.clip-id` with the clip ID: a custom pasteboard type on Apple platforms, a
registered clipboard format (NUL-terminated UTF-8) on Windows, an extra of the `ClipDescription`
on Android. A clipboard change with the ID of
the latest clip, or of one written in the last 10 seconds, is our own and isn't sent. An older ID
means that the user picked the clip from a clipboard history, and that is a new copy.

The same text copied again within 2 seconds isn't sent again. Clipboard managers do that.

**Phones** can only look at the clipboard while the app is on the screen. So they know the clips that
they have sent and received, but not what the user copied in other apps:

- "Send clipboard" counts as a copy made at that moment, whatever is on the clipboard.
- A clip with the same text as the last one is written again. Something else may be there by now.
- A clip that arrives late can replace something newer that the user has copied on the phone.

## 6. Versioning

- Paths are versioned (`/v1/`). Breaking changes get `/v2/`, and devices keep serving `/v1/`
  for at least one release.
- `/v1/info.protocol` and the TXT `v` say what a device speaks.
- Receivers ignore JSON fields they don't know, and treat an unknown `result` as `unsupported`.
