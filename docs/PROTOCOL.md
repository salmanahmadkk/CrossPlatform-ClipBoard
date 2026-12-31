# Wire protocol (v0, Phase 0)

> Status: **draft**. This describes what Phase 0 implements (in `packages/clip_core` and
> `tools/clipctl`) plus what Phase 1 adds. `docs/PLAN.md` section 5 has the reasoning.
> When the code and this document disagree, fix one of them in the same change.

## 1. Device identity

| | |
|---|---|
| Key | ECDSA P-256, created on first launch, never leaves the device |
| Certificate | Self-signed X.509 v3, `CN=CrossPlatform ClipBoard device`, valid 825 days, starts 1 day in the past (clock skew), random 127-bit serial |
| Extensions | **None.** Spike C: certificates with keyUsage/extendedKeyUsage made by `basic_utils` can't be parsed by BoringSSL |
| Device ID | `hex(SHA-256(SubjectPublicKeyInfo DER))`, 64 lowercase hex characters. It identifies the key, so a renewed certificate keeps the same ID |
| Short ID | First 8 hex characters, for display only, never for security decisions |

A test vector made with OpenSSL is in `packages/clip_core/test/identity_test.dart`.

## 2. Discovery (DNS-SD / mDNS)

| Field | Value |
|---|---|
| Service type | `_cpclipboard._tcp` |
| Instance name | `cpclip-` + 8 random hex characters, **new on every launch** |
| Port | The device's HTTPS port (default `47873`) |
| TXT | `v=1` (protocol version). Nothing else |

A discovered service with port `0` isn't resolved yet. Ignore it until its port is known.

The advertisement deliberately carries **no device name and no device ID**. A device's identity
is learned only over TLS (its certificate), and its name only after pairing (`GET /v1/info` as a
paired device).

Fallbacks (Phase 1+): connect by IP or QR code, remembered last addresses, UDP announcements on
desktop and Android.

## 3. Transport

- HTTPS (HTTP/1.1) over **TLS 1.3 minimum** (`SecurityContext.minimumTlsProtocolVersion`).
- **Server:** presents its certificate and *requests* (does not require) a client certificate.
  The certificates of paired devices are its **only trust anchors**.
  - Spike C (macOS and Windows): a client with an unknown self-signed certificate is **rejected in the TLS
    handshake**; a client with no certificate completes TLS but gets `403` from the app layer.
  - A peer trusted while the server runs is accepted on its next connection (no restart).
- **Client:** presents its certificate and trusts **no** CA. Every new connection therefore
  goes through the bad-certificate callback, which accepts the server only if
  `deviceId(serverCertificate) == the peer it meant to reach` (pinning). No request data is sent
  before this check.
- The server identifies the caller with `deviceId(clientCertificate)` and checks it is paired.

## 4. Endpoints

| Method | Path | Caller | Status | Phase |
|---|---|---|---|---|
| GET | `/v1/info` | anyone | 200 | 0 |
| POST | `/v1/clips` | paired devices | 200 / 400 / 403 / 413 | 0 (text only) |
| POST | `/v1/pair/*` | anyone, only while pairing mode is open | | 1 |
| GET | `/v1/clips/latest` | paired devices | | 1 |
| GET | `/v1/clips/{id}/items/{n}` | paired devices | | 2 |
| POST | `/v1/group` | paired devices | | 3 |

### `GET /v1/info`

```json
{ "protocol": 1, "deviceId": "9b4b2840…", "name": "My MacBook" }
```

`name` is included only when the caller is a paired device.

### `POST /v1/clips` (Phase 0 form)

Request (JSON, at most 1 MB):

```json
{ "text": "hello from Mac", "sentAt": "2026-12-18T03:38:11.000Z" }
```

Responses:

| Status | Body | When |
|---|---|---|
| 200 | `{"received": true}` | stored / shown |
| 400 | `{"error": "text_missing"}` or `{"error": "bad_json"}` | malformed request |
| 403 | `{"error": "not_paired"}` | no or unknown client certificate |
| 413 | `{"error": "too_large"}` | body over 1 MB |

Phase 1 replaces this body with the clip announcement from `docs/PLAN.md` §5.3 (`id`, `origin`,
hybrid-logical-clock `clock`, `items[]` with type, size, SHA-256 and inline data).

## 5. Clipboard marker

Clips this app writes carry a private format named `io.crossp.clipboard.clip-id` whose value is the
clip ID: a custom pasteboard type on Apple platforms, a registered clipboard format (NUL-terminated
UTF-8) on Windows. Watchers report such changes as `fromSync: true` and the sync engine never
re-sends them.

## 6. Versioning

- Paths are versioned (`/v1/`). Breaking changes get `/v2/`, and devices keep serving `/v1/`
  for at least one release.
- `/v1/info.protocol` and the TXT `v` say what a device speaks.
- Receivers ignore JSON fields they don't know.
