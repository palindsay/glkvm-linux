# Security notes

## Credentials

- The device password is held in memory for the session and never written to
  disk. Only `host` and `user` are persisted (`~/.config/glkvm-linux/settings.json`).
- The GL cloud password is RSA-encrypted before transmission, using the same
  public key the vendor client embeds; the account token lives in memory only.

## Transport

- Devices serve HTTPS with a self-signed certificate. `KvmdClient` accepts any
  certificate by default (`allowSelfSigned: true`) because pinning a certificate
  that changes on firmware upgrade would otherwise lock users out. The
  consequence is that a LAN attacker could impersonate the device; on a trusted
  network that is the same trade-off the vendor web client makes in a browser
  after the user clicks through the warning.
- The cloud API (`m-kvm-api.astrowarp.net`) is a normal public certificate and
  is verified by Dart's root store.
- Tokens are sent as the `auth_token` cookie, a `token` header and an
  `auth_token` query parameter on WebSocket URLs, mirroring the vendor client.

## Trust boundaries

- HID frames are written straight into the device's USB gadget; a compromised
  client can type anything into the target machine. The client sends only what
  the local keyboard and pointer produce.
- Screenshots are written to `~/Pictures` and are not encrypted.

## Reporting

Open an issue on the repository with the affected version, the device model and
firmware version shown in the diagnostics log.
