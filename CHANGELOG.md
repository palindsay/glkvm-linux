# Changelog

All notable changes to this project are documented here. The format follows
Keep a Changelog, and the project adheres to Semantic Versioning.

## [Unreleased]

## [1.0.0] - 2026-12-12

First release.

### Added

- Local device discovery: Bonjour/mDNS browse of `_https._tcp`, `_http._tcp`,
  `_glkvm._tcp`, `_pikvm._tcp` and the `glkvm.local` hostname, plus a bounded
  subnet scan on port 443, with every candidate confirmed through the kvmd API
  (`/api/info`, `/api/upgrade/version`).
- Discovery page in the client and a `tool/discover.dart` CLI.
- Direct LAN session: login, device info, `/api/ws` state channel, ATX power,
  H.264/H.265 over WebRTC, keyboard and mouse.
- GL account sign-in with RSA-encrypted password, device list and relay URL
  resolution.
- 2FA device login: the TOTP code is appended to the password as kvmd expects.
- HID over the pre-negotiated SCTP data channel (id 1) with `/api/ws` JSON
  fallback; physical-key mapping; held-key release on focus loss.
- Letterbox-aware pointer mapping, 125 Hz pointer coalescing, immersive mode with
  an exit affordance, reconnect with the same credentials.
- Live stream metrics from `getStats()` (fps, bitrate, RTT, decode time, loss,
  dropped frames) and frame-timing diagnostics.
- Screenshot capture to `~/Pictures`.
- `GLKVM_AUTOCONNECT` for unattended and CI sessions.
- Packaging: no-root per-user `install.sh`, desktop entry and icon, release
  tarball.
- CI: format gate, analyzers, kernel tests with coverage, app tests, WebRTC
  datachannel integration test, release build and headless launch smoke test.

### Verified

- 74 kernel tests, 52 app tests, 1 integration test; analyzers clean.
- End-to-end against the bundled fake device with the packaged binary.
- Production cloud API reachable and returning expected errors for bad
  credentials.
- Measured rendering on the host GPU (Impeller, p50 9.3 ms frame build+raster)
  and the input hot path (0.13 us per HID key frame).

### Known limitations

- No physical GL-RM1 was available; see `docs/TESTING.md` for the unverified
  paths.
- Cloud account 2FA is not wired.
- No per-session audio mute control.
- H.265 requires a libwebrtc build that supports it.
- MSD and relative mouse mode exist in the kernel but not in the UI.
