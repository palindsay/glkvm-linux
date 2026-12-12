# GLKVM for Linux

A native Linux KVM client for GL.iNet GLKVM devices (GL-RM1 "Comet" and the
RM10/RMQ1/RM4PE family), written in Dart/Flutter and reverse engineered from the
vendor apps and firmware. No browser, no Electron, no bundled web client.

![connect screen](docs/connect-screen.png)
![session view](docs/session.png)
![GL account sign-in](docs/cloud-screen.png)

## Why a native client

GL.iNet ships GLKVM for Windows and macOS as Electron shells that load the
device's web client in an iframe, and for Android/iOS as mobile builds not
analysed here. There is no Linux build. The protocol work lives on the device
anyway (`kvmd` + Janus `janus.plugin.ustreamer`), so a native client can talk to
it directly: one process, no Chromium, no 300 MB of runtime, and full control
over input handling and video decoding.

`docs/PROTOCOL.md` records what was reverse engineered and from which file;
`docs/KVMD_API.md` and `docs/CLOUD_API.md` are the endpoint-level references.

## What it does

- Direct LAN connection: login (`/api/auth/login`), device info, live state
  channel (`/api/ws`), ATX power on/off/reset, H.264 or H.265 over WebRTC,
  keyboard and mouse control.
- GL account sign-in: lists bound devices and resolves the relay URL through the
  cloud API (RSA-encrypted password using the key the vendor client embeds),
  then opens the session against the relay origin with the device's credentials.
- Screenshot capture to `~/Pictures` via `/api/streamer/snapshot`.
- Input goes over the WebRTC data channel when available (the same
  pre-negotiated SCTP stream id 1 the firmware uses) and falls back to the
  `/api/ws` JSON HID transport otherwise.
- Keyboard input maps physical USB HID usages to the `KeyboardEvent.code`
  vocabulary kvmd expects. Held keys are released when the window loses focus or
  the session ends, so a modifier cannot stay stuck on the remote machine.
- Pointer input is mapped through the real video rectangle, so letterbox and
  pillarbox bars do not shift the remote cursor.
- Immersive mode has a floating exit affordance; a failed session offers
  Reconnect with the same credentials.

## Performance

The client is built for interactive work, not just viewing:

- Rendering goes through Flutter's Impeller GPU rasterizer (confirmed in the
  engine log: `Using the Impeller rendering backend (OpenGLESSDF)`) and the
  video arrives as a GPU external texture from libwebrtc, so frames are never
  copied through the Dart heap.
- Measured frame build+raster cost on this host's GPU (AMD Radeon Vega,
  Xwayland, 1330x807 window): p50 9.3 ms, p99 9.5 ms. Under the software
  rasterizer (Xvfb/llvmpipe) the same scene costs p50 ~42 ms, which is the
  difference the GPU path makes. The diagnostics log reports these numbers live
  every 5 seconds.
- Pointer motion is coalesced to 125 Hz: a 1000 Hz mouse cannot outrun the
  remote device, and sending every event only adds queueing latency. Button
  presses flush the pending position immediately, so clicks land where they were
  aimed.
- Input encoding is cheap enough to be irrelevant: `dart run tool/bench.dart` on
  this host measures ~0.16 us per HID key frame (6.2 M/s), ~0.03 us per absolute
  move (29.6 M/s), and ~1.5 us for the JSON fallback path.
- Live `getStats()` metrics (fps, bitrate, RTT, decode ms per frame, packet
  loss, dropped frames) are parsed and shown in the status bar, so a degraded
  link is visible while it happens instead of after a freeze.
- Audio is negotiated with the gateway so the remote machine's sound reaches
  libwebrtc's audio device on the host.

2FA devices are supported: the six-digit code goes in its own field and is
appended to the password the way kvmd expects.

Set `GLKVM_AUTOCONNECT=user:pass@host:port` to skip the connect page and open a
session directly (used by CI and kiosks).

## Install

```bash
./tool/package.sh                       # builds dist/glkvm-<version>-linux-x86_64.tar.gz
tar xzf dist/glkvm-1.0.0-linux-x86_64.tar.gz
cd glkvm-1.0.0-linux-x86_64 && ./install.sh   # per-user install, no root
glkvm
```

`install.sh` installs the bundle under `$PREFIX/share/glkvm` (default
`~/.local`), links `~/.local/bin/glkvm`, and registers a desktop entry and icon.
See `docs/INSTALL.md` for building from source, connecting, and troubleshooting.

## Layout

```
packages/kvm_core   pure Dart protocol kernel (no Flutter imports)
  lib/src/kvmd       REST client and /api/ws event channel
  lib/src/hid        binary HID framing, key mapping
  lib/src/janus      Janus signaling state machine
  lib/src/cloud      cloud login (RSA/PKCS#1), device list, relay URL
  test               socket-level tests against fake kvmd/Janus/cloud servers
apps/glkvm          Flutter Linux desktop app
  lib/src/session    session controller + libwebrtc peer
  lib/src            connect page, cloud page, input surface, session page
  test               controller, cloud and widget tests with injected fakes
  tool/fake_device.dart   fake kvmd+Janus device for end-to-end runs
packaging            desktop entry and icon
tool                 verify.sh, package.sh, cloud probe
```

The kernel is independent of Flutter so the protocol can be tested with
`dart test`, reused by a CLI, or moved to a different media stack later.

## Build from source

```bash
cd apps/glkvm
flutter pub get
flutter build linux --release
./build/linux/x64/release/bundle/glkvm
```

For a hardware-free run:

```bash
cd apps/glkvm
dart run tool/fake_device.dart --port 8090
# in another shell, start the app and connect to http://127.0.0.1:8090,
# user admin, password secret
```

The fake device implements auth, `/api/info`, `/api/ws` (including HID echo), a
JPEG snapshot and the Janus handshake with a syntactically valid offer. It sends
no RTP, so the video area stays black, but every client-side protocol path runs.

## Verification

```bash
tool/verify.sh
```

runs format gates, the analyzer, kernel tests with coverage, app tests, the
release build, and a headless launch with a screenshot. CI runs the same gates
(`.github/workflows/ci.yml`).

Measured on this machine (see `docs/TESTING.md`):

- `kvm_core`: 59 tests, 92.6% line coverage.
- app: 26 tests covering controller orchestration, HID routing, key mapping and
  release, video-rect mapping, the connect page, the cloud account flow,
  reconnect and the session page.
- End-to-end with the packaged release binary against `tool/fake_device.dart`:
  login, info, state channel, Janus create/attach/watch/offer/answer, HID key
  delivery and a JPEG screenshot written to `~/Pictures`.

## Limitations

- Two-factor cloud accounts are not supported yet (`/user/check` is unwired).
- The cloud flow has not been exercised with a real account on this host; the
  request shape is verified against production (see `docs/TESTING.md`).
- Video is receive-only. Audio is negotiated and played through libwebrtc's
  audio device; there is no per-session mute control yet.
- The bundled libwebrtc build negotiates H.264. H.265 is selectable and the
  device will send it, but a libwebrtc build without H.265 support shows no
  video; H.264 is the safe default.
- MSD (virtual media) and relative mouse mode are wired in the kernel but not
  exposed in the UI.
- H.265 requires a device and a libwebrtc build that negotiates H.265; H.264 is
  the default.
- The client is Linux desktop only; the kernel is platform-neutral.

## Security

See `SECURITY.md`. Short version: the device password is never written to disk,
device certificates are self-signed and accepted, and the cloud API is verified
against the system trust store.

## License

MIT (see `LICENSE`). Protocol facts derived from GL.iNet's shipped applications
and firmware; the device's own web client is GPL-licensed PiKVM/kvmd code, and
this reimplementation is written from observation, not copied source.
