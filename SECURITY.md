# Security policy

## Supported versions

| Version | Supported |
|---|---|
| 1.0.x | Yes |
| < 1.0 | No |

## Reporting a vulnerability

Open a GitHub issue if the problem is not sensitive, or contact the maintainer
directly for anything that could leak credentials or allow impersonation. Include
the client version (`glkvm --version` or the About entry), the device model and
firmware version from the diagnostics log, and the platform you ran it on. Expect
an acknowledgement within a few days.

Please do not open a public issue for an unpatched credential leak.

## Design decisions that affect security

**Credentials.** The device password is held in memory for the session and never
written to disk. Only `host` and `user` are persisted
(`~/.config/glkvm-linux/settings.json`). A 2FA code is appended to the password in
memory and is not persisted either. The GL cloud password is RSA-encrypted
(PKCS#1 v1.5, 512-bit key embedded in the vendor client) before transmission; the
account token lives in memory.

**Device transport.** GLKVM devices serve HTTPS with a self-signed certificate.
The client accepts any certificate for the device session (`allowSelfSigned`),
because pinning a certificate that changes on firmware upgrade would lock users
out of their own device. The consequence: an attacker on the same LAN could
impersonate the device. This is the same trade-off the vendor web client makes
after the user clicks through the browser warning. If you need stronger
guarantees, run the device on a trusted network or put it behind a VPN.

**Cloud transport.** `m-kvm-api.astrowarp.net` uses a public certificate and is
verified against Dart's root store.

**Tokens.** Tokens are sent as the `auth_token` cookie, a `token` header and an
`auth_token` query parameter on WebSocket URLs, mirroring the vendor client.
They are held in memory only and are not logged (the diagnostics log records
events, not headers).

**Discovery.** Discovery probes are unauthenticated `GET /api/info` and
`GET /api/upgrade/version` requests. They reveal model, firmware and hostname,
nothing else. The probe accepts self-signed certificates for the same reason as
the session. A subnet scan opens at most 32 concurrent connections and only to
port 443.

**Input.** HID frames go straight into the device's USB gadget, so a compromised
client can type anything into the target machine. The client sends only what the
local keyboard and pointer produce, and releases held keys when focus is lost.

**Screenshots.** Captured with `/api/streamer/snapshot` and written to
`~/Pictures`; not encrypted at rest.

## Dependency surface

The app links `flutter_webrtc`, which bundles libwebrtc (BSD-3-Clause), plus
`material_ui`. The kernel adds `multicast_dns` (Apache-2.0). See `NOTICE`.
