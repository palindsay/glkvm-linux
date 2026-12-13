# Changelog

All notable changes to this project are documented here. The format follows
Keep a Changelog, and the project adheres to Semantic Versioning.

## [1.5.0] - 2026-12-12

### Added

- Light, dark and follow-system appearance, selectable from the connect screen
  and persisted; every surface is themed.
- Recording playback: browse recorded frame sets, scrub and play them back.
- First-run onboarding hint that points at Scan network.
- Global panic hotkey: Ctrl+Alt+Shift+R releases every held key even when the
  remote input surface does not have focus.
- Virtual-media uploads can be cancelled mid-transfer (`/api/msd/write` is
  aborted); the kernel raises `MsdUploadCancelled`.
- Macro import prompts for a JSON path instead of assuming one fixed file.
- `.deb` package alongside the relocatable tarball (`tool/package.sh`).
- CI: `actions/checkout` bumped to v5.

### Changed

- Kernel 0.7.0; app 1.5.0.

## [1.4.0] - 2026-12-12

### Added

- Session tabs: open several devices at once with a tab strip and per-tab close.
- Target keyboard layouts for typed text: US, UK, German QWERTZ, French AZERTY,
  Spanish, Italian and Russian ЙЦУКЕН, persisted in settings.
- OCR: recognize text from the live frame with language and crop options and
  copy the result locally.
- Device settings dialog: model, firmware, target power, streamer
  resolution/FPS/quality and mouse mode.
- Virtual-media workflow: local file browser, upload progress, image download
  and remote URL attach (`/api/msd/write_remote`).
- Stream controls: fit/fill/1:1 scaling and a fps/bitrate/RTT overlay.
- Macro editing plus JSON export/import.
- Panic action that releases every held key.
- Error toasts for session failures.

### Kernel

- `snapshotText` (OCR), `readMsdImage`, streaming `uploadMsdImageStream` with
  progress, and layout-aware `textKeyEvents`.
- Kernel 0.6.0; app 1.4.0.

### Documentation

- README, QUICKSTART and ARCHITECTURE describe tabs, layouts, OCR, device
  settings, virtual-media workflow and stream controls.

## [1.3.0] - 2026-12-12

### Added

- Automatic reconnect with exponential backoff (three attempts) after a
  dropped stream; manual disconnect disables it.
- Keyboard options: bad-link mode (immediate press-release) and Ctrl/Command
  swapping for macOS targets, persisted in settings.
- Microphone publishing through the WebRTC peer (mic button).
- Virtual-media upload: a local ISO/IMG can be sent to the device's storage.
- Clipboard paste in the type-text panel.
- Frame recording: a JPEG every five seconds under `~/glkvm-recordings/`.
- Recent devices on the connect screen (last five hosts) with remember-on-
  connect.
- Kernel `uploadMsdImage` streaming raw bytes to `/api/msd/write`, plus a
  binary-body fake server path and test.

### Fixed

- The connect card overflowed on short windows; it now scrolls.

### Documentation

- Refreshed every UI screenshot (discovery, connect screen with recent
  devices, session toolbar, tools menu, GL-account sign-in and login error)
  from the release build; README and QUICKSTART now describe the current
  layout.

### Changed

- Coverage: kernel 96.1% (124 tests), app 87.9% (142 tests, 16 goldens).

## [1.2.0] - 2026-12-12

### Added

- Professional session toolbar: grouped actions, collapsible toolbar, and
  confirmation dialogs for power-off and reset.
- Send-keys panel with the chords every KVM console ships (`Ctrl+Alt+Del`,
  `Ctrl+Alt+F1/F2`, `Ctrl+Shift+Esc`, `Alt+Tab`, `Alt+F4`, Super, Escape) plus a
  validated free-form chord field.
- Saved macros, persisted in `settings.json`, with send and delete actions.
- Type-text panel that sends a pasted block as keystrokes (non-ASCII skipped).
- Session-info dialog: device, firmware, resolution, codec, input transport,
  fps, bitrate, RTT and decode time.
- Mouse jiggler to keep the target awake during long installs.
- Kernel keyboard-action helpers (`parseCombo`, `comboEvents`, `textKeyEvents`)
  with unit tests.

### Changed

- Test coverage: kernel 96.8% (123 tests), app 87.7% (125 tests, 14 goldens).
- Visual regression suite now covers the new dialogs and the collapsed toolbar.

## [1.1.0] - 2026-12-12

### Added

- GL-account two-factor sign-in: the `-2010` challenge is surfaced, the code is
  verified through `/cloud-basic/cloud/v2/user/check`, and the real token is
  stored (`docs/CLOUD_API.md` §3.3).
- Virtual media panel: lists stored images, mounts one to the target, detaches
  it (`/api/msd`, `/api/msd/set_params`, `/api/msd/set_connected`).
- Remote audio mute and absolute/relative mouse mode controls in the session
  toolbar.
- Visual-regression (golden) tests for the connect, discovery, session,
  virtual-media, two-factor and device-list screens.
- TLS probe tests with a self-signed fixture; mDNS browse tests through an
  injectable transport.
- `docs/QUICKSTART.md` and `make goldens`.

### Fixed

- mDNS SRV/TXT lookups used the service name instead of the PTR instance name,
  so a real responder's records were never resolved.
- Pointer input was dropped when the video surface did not hit-test (no signal
  or a black frame); the surface now uses an opaque hit-test behavior.
- Injected session controllers did not feed the diagnostics log panel.

### Changed

- Test coverage: kernel 96.7% (115 tests), app 86.8% (108 tests, 8 goldens).
  The libwebrtc adapter is covered by the integration test, not unit tests.

## [1.0.0] - 2026-12-12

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
