# GLKVM for Linux

A native Linux client for GL.iNet GLKVM devices (GL-RM1 "Comet" and the
RM10/RMQ1/RM4PE family), written in Dart/Flutter and reverse engineered from the
vendor applications and device firmware. No browser, no Electron, no bundled web
client.

[![CI](https://github.com/plindsay/glkvm-linux/actions/workflows/ci.yml/badge.svg)](https://github.com/plindsay/glkvm-linux/actions/workflows/ci.yml)
[![License](https://img.shields.io/badge/license-Apache--2.0-blue.svg)](LICENSE)
[![Platform](https://img.shields.io/badge/platform-Linux%20x86__64-lightgrey.svg)](#requirements)

Screenshots below are captured from the release build against a GL-RM1
compatible fake device (the video canvas is black because the fixture sends no
frames; the toolbar, menus and status bar are the real UI).

| | |
|---|---|
| **Discovery** | **Connect screen** |
| ![discovery](docs/discovery.png) | ![connect screen](docs/connect-screen.png) |
| **Session view** | **Session tools menu** |
| ![session view](docs/session.png) | ![session tools](docs/session-tools.png) |

| | |
|---|---|
| **GL account sign-in** | **Cloud error handling** |
| ![cloud sign-in](docs/cloud-screen.png) | ![cloud login error](docs/cloud-login-error.png) |

**New here?** `docs/QUICKSTART.md` has the two-minute version for users and
developers.

## Features

- **Local discovery**: finds devices with a Bonjour/mDNS browse plus an active
  probe of the local subnet, confirmed against the kvmd API so unrelated servers
  are not listed (`docs/DISCOVERY.md`).
- **Direct LAN session**: login, device info, live state channel, ATX power
  on/off/reset, H.264/H.265 over WebRTC, keyboard and mouse control.
- **GL account sign-in**: lists bound devices and resolves the relay URL through
  the cloud API, then opens the session against the relay origin.
- **2FA**: the six-digit TOTP code is appended to the device password exactly
  as the vendor web client does; GL-account two-factor login is supported too
  (the code goes to `/user/check`).
- **Input**: HID over the WebRTC data channel (the firmware's pre-negotiated
  SCTP stream id 1) with a `/api/ws` JSON fallback; physical keys mapped to the
  `KeyboardEvent.code` vocabulary kvmd expects; held keys released on focus loss
  so modifiers cannot stick on the remote host.
- **Virtual media**: browse the images stored on the device and attach one as a
  USB drive (read-only ISO or disk image) to the target.
- **Keyboard tooling**: one-click chords (`Ctrl+Alt+Del`, `Ctrl+Alt+F2`,
  `Ctrl+Shift+Esc`, ...), saved macros, and a type-text panel that sends a
  pasted block as keystrokes. Non-ASCII characters are skipped.
- **Session safety**: power-off and reset ask for confirmation, the toolbar
  collapses out of the way, and a session-info panel reports device, transport
  and live stream health.
- **Mouse jiggler**: nudges the pointer periodically so the target does not
  idle-lock during long installs.
- **Resilience**: the session reconnects automatically with backoff after a
  dropped stream (three attempts, doubling delays) unless you disconnect.
- **Keyboard behaviour**: bad-link mode (immediate press-release) and Ctrl/Cmd
  swapping for macOS targets, persisted in settings.
- **Microphone**: publish local audio to the target where the gateway supports
  renegotiation.
- **Frame recording**: capture a JPEG every five seconds into
  `~/glkvm-recordings/<timestamp>/` for BIOS or boot evidence.
- **Recent devices**: the last five hosts are offered as chips on the connect
  screen.
- **Session tabs**: several machines can be open at once with a tab strip and
  per-tab close, instead of one session at a time.
- **Target keyboard layouts**: US, UK, German, French AZERTY, Spanish, Italian
  and Russian ЙЦУКЕН for the type-text panel; shortcuts still send physical
  key codes.
- **OCR**: recognize text from the live frame with a language choice and an
  optional crop, then copy it locally. This is the read direction of clipboard
  sync.
- **Device settings**: firmware and model, streamer resolution/FPS/quality and
  the mouse mode, all applied through kvmd. Network, users and firmware updates
  stay in the device web UI.
- **Virtual-media workflow**: browse local files, upload with a progress bar,
  download stored images, and attach a remote image by URL.
- **Stream controls**: fit/fill/1:1 scaling and a live fps/bitrate/RTT overlay.
- **Macro management**: edit, export and import macros as JSON.
- **Panic key**: release every held key at once so a modifier cannot stick.
- **Audio and mouse modes**: mute/unmute the remote machine's audio and switch
  the HID gadget between absolute and relative mouse output for games.
- **Appearance**: light, dark or follow-system themes, chosen on the connect
  screen and persisted; the session, dialogs and tab strip all follow it.
- **Video and performance**: GPU external-texture rendering through Impeller,
  pointer coalescing at 125 Hz, live `getStats()` metrics (fps, bitrate, RTT,
  decode time, loss) in the status bar or a toggleable on-screen overlay, and
  frame-timing diagnostics in the log, and recordings can be replayed with a
  scrubber from the tools menu.
- **Operations**: screenshot capture to `~/Pictures`, reconnect with the same
  credentials, immersive mode with a visible exit, headless autoconnect via
  `GLKVM_AUTOCONNECT`.

## Why a native client

GL.iNet ships GLKVM for Windows and macOS as Electron shells that load the
device's web client in an iframe, and mobile builds for Android/iOS. There is no
Linux build. The protocol lives on the device (`kvmd` plus a Janus WebRTC
gateway), so a native client can speak it directly: one process, no Chromium, no
hundreds of megabytes of runtime, and full control over input handling and video
decoding.

`docs/PROTOCOL.md` records what was reverse engineered and from which file.
`docs/KVMD_API.md` and `docs/CLOUD_API.md` are the endpoint-level references.
`docs/ARCHITECTURE.md` describes how the client is put together.

## Install

Download or build `dist/glkvm-<version>-linux-x86_64.tar.gz`:

```bash
./tool/package.sh
tar xzf dist/glkvm-1.5.0-linux-x86_64.tar.gz
cd glkvm-1.5.0-linux-x86_64 && ./install.sh   # per-user install, no root
glkvm
```

`install.sh` installs the bundle under `$PREFIX/share/glkvm` (default
`~/.local`), links `~/.local/bin/glkvm`, and registers a desktop entry and icon.
See `docs/INSTALL.md` for requirements, building from source and troubleshooting.

## Using discovery

Open the client and press **Scan network**. The page browses mDNS for the
device's Bonjour hostname and probes the local `/24` on port 443 in parallel,
listing only endpoints that answer the kvmd API with model and firmware. Pick a
device to prefill the address field, or type an address manually.

From a shell:

```bash
cd apps/glkvm
dart run tool/discover.dart                       # mDNS + local /24
dart run tool/discover.dart --subnet 192.168.8.0/24
```

## Requirements

Linux x86_64 desktop with GTK 3, Mesa (EGL/OpenGL) and `libpulse0`. Built and
verified with Flutter 3.50.2 / Dart 3.14.2. Full list in `docs/INSTALL.md`.

## Build from source

```bash
cd apps/glkvm
flutter pub get
flutter build linux --release
./build/linux/x64/release/bundle/glkvm
```

Hardware-free run against the bundled fake device:

```bash
cd apps/glkvm
dart run tool/fake_device.dart --port 8090
# start the app, connect to http://127.0.0.1:8090, user admin, password secret
```

The fake device implements auth, `/api/info`, `/api/upgrade/version`,
`/api/ws` (with HID echo), a JPEG snapshot and the Janus handshake with a valid
offer. It sends no RTP, so the video area stays black, but every client-side
protocol path runs.

## Project layout

```
packages/kvm_core   pure Dart protocol kernel (no Flutter imports)
  lib/src/kvmd       REST client and /api/ws event channel
  lib/src/hid        binary HID framing, key mapping
  lib/src/janus      Janus signaling state machine
  lib/src/cloud      cloud login (RSA/PKCS#1), device list, relay URL
  lib/src/discovery  mDNS browse, kvmd probe, subnet scan
  test               socket-level tests against fake kvmd/Janus/cloud servers,
                     plus TLS and mDNS transport fakes
apps/glkvm          Flutter Linux desktop app
  lib/src/session    session controller, libwebrtc peer, stream metrics
  lib/src            connect page, discovery page, cloud page, input surface,
                     session page
  test               controller, cloud, discovery, widget and visual-regression
                     (golden) tests with fakes
  integration_test   WebRTC datachannel test on the real Linux engine
  tool               fake device, discovery CLI, input benchmark
packaging            desktop entry and icon
tool                 verify.sh, package.sh
```

The kernel is Flutter-free so the protocol can be tested with `dart test`,
reused by a CLI, or moved to a different media stack later.

## Verification

```bash
make verify        # format, analyzers, tests, discovery smoke, integration, build
```

runs the format gate, both analyzers, kernel tests with coverage, app tests, the
release build and a headless launch. CI runs the same gates plus the WebRTC
datachannel integration test (`.github/workflows/ci.yml`).

See `docs/TESTING.md` for the suite inventory, the measured numbers and what has
and has not been verified against real hardware.

## Limitations

- Verified against the fake device and the live GL cloud API; no physical
  GL-RM1 was available on this host. See `docs/TESTING.md` for the exact list of
  unverified paths.
- The libwebrtc adapter (`webrtc_video_peer.dart`) is a thin native wrapper; its
  unit coverage is partial because the plugin needs a real engine. The
  datachannel integration test exercises it on the desktop engine.
- Audio is negotiated and played through libwebrtc; mute works, but there is no
  volume control and playback is unverified on real hardware.
- The bundled libwebrtc build negotiates H.264; H.265 works only with a build
  that supports it.
- Device network settings, users, TLS and firmware updates are not exposed in
  the app; they stay in the device web UI because kvmd does not carry them.
- Keyboard layouts affect typed text only; shortcuts send physical key codes by
  design. OCR depends on the device's OCR engine and its installed languages.
- Session tabs each hold a full controller and stream; there is no limit beyond
  memory and device capacity.
- Playback is a timed slideshow of the recorded JPEG frames, not a video file.
- Clipboard sync is one-way in practice: OCR copies the frame's text locally;
  true two-way sync needs an agent on the target.
- Virtual media uploads one image at a time; the file browser is single-select.
- Releases ship as a tarball and a `.deb` for Linux x86_64. There is no
  AppImage, Flatpak, AUR package or ARM64 build yet.
- Linux desktop only; the kernel itself is platform-neutral.

## Contributing

Issues and pull requests are welcome. Read `CONTRIBUTING.md` first; the short
version is: run `tool/verify.sh`, keep the analyzers clean, add tests for new
protocol behaviour, and keep protocol facts cited in `docs/`.

## Security

See `SECURITY.md`. The device password is never written to disk, device
certificates are self-signed and accepted for the LAN session, and the cloud API
is verified against the system trust store.

## License and attribution

Apache License 2.0 (`LICENSE`). Third-party attributions are in `NOTICE`.
Protocol facts were derived from GL.iNet's shipped applications and firmware;
the device's web client is PiKVM/kvmd code, but this client is an independent
implementation written from observation, not copied source.

GL.iNet, GLKVM and GL-RM1 are trademarks of GL Technologies (HK) Ltd. This
project is not affiliated with or endorsed by GL.iNet.
