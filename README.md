# GLKVM for Linux

A native Linux KVM client for GL.iNet GLKVM devices (GL-RM1 "Comet" and the
RM10/RMQ1/RM4PE family), written in Dart/Flutter and reverse engineered from the
vendor apps and firmware. No browser, no Electron, no bundled web client.

![connect screen](docs/connect-screen.png)
![session view](docs/session.png)
![GL account sign-in](docs/cloud-screen.png)

## Why a native client

GL.iNet ships GLKVM for Windows and macOS as Electron shells that load the
device's web client in an iframe, and for Android/iOS as mobile builds that were not analysed here. There is no Linux build. The protocol work lives on the device anyway
(`kvmd` + Janus `janus.plugin.ustreamer`), so a native client can talk to it
directly: one process, no Chromium, no 300 MB of runtime, and full control over
input handling and video decoding.

`docs/PROTOCOL.md` records what was reverse engineered and from which file, and
`docs/KVMD_API.md` / `docs/CLOUD_API.md` hold the endpoint-level references.

## What it does

- Direct LAN connection to a device: login (`/api/auth/login`), device info,
  live state channel (`/api/ws`), ATX power on/off/reset, H.264 or H.265 stream
  over WebRTC, keyboard and mouse control.
- GL account sign-in: lists bound devices and resolves the relay URL through the
  cloud API (RSA-encrypted password, same key the vendor client embeds), then
  opens the session against the relay origin with the device's own credentials.
- Screenshot capture to `~/Pictures` via `/api/streamer/snapshot`.
- Input goes over the WebRTC data channel when it is available (the same
  pre-negotiated SCTP stream id 1 the firmware uses) and falls back to the
  `/api/ws` JSON HID transport otherwise.
- Keyboard input is mapped from physical USB HID usages to the
  `KeyboardEvent.code` vocabulary kvmd expects; absolute pointer positions are
  encoded in the device's signed 16-bit coordinate space.

## Layout

```
packages/kvm_core   pure Dart protocol kernel (no Flutter imports)
  lib/src/kvmd       REST client and /api/ws event channel
  lib/src/hid        binary HID framing, key mapping
  lib/src/janus      Janus signaling state machine
  test               socket-level tests against fake kvmd/Janus servers
apps/glkvm          Flutter Linux desktop app
  lib/src/session    session controller + libwebrtc peer
  lib/src            connect page, cloud page, input surface, session page
  test               controller and cloud tests with injected fakes, widget tests
  tool/fake_device.dart   fake kvmd+Janus device for end-to-end runs
```

The kernel is independent of Flutter so the protocol can be tested with
`dart test`, reused by a CLI, or swapped to a different media stack later.

## Build and run

```bash
cd apps/glkvm
flutter pub get
flutter build linux --release
./build/linux/x64/release/bundle/glkvm
```

Enter the device address (`192.168.1.50` or `https://host`), the kvmd user and
password. The device uses a self-signed certificate; the client accepts it.

For a hardware-free run:

```bash
cd apps/glkvm
dart run tool/fake_device.dart --port 8090
# in another shell, start the app and connect to http://127.0.0.1:8090,
# user admin, password secret
```

The fake device implements auth, `/api/info`, `/api/ws` (including HID echo) and
the Janus handshake with a syntactically valid offer. It sends no RTP, so the
video area stays black, but the whole client-side protocol path runs.

## Verification

```bash
tool/verify.sh
```

runs format gates, the analyzer, the kernel tests with coverage, the app tests,
the release build, and a headless launch with a screenshot.

Measured on this machine (see `docs/TESTING.md`):

- `kvm_core`: 59 tests, 92.6% line coverage.
- app: 17 tests covering controller orchestration, HID routing, the physical-key
  mapping, the connect page, the cloud account flow and the session page.
- End-to-end against `tool/fake_device.dart` with the release binary: login,
  info, state channel, Janus create/attach/watch/offer/answer and HID key
  delivery all observed in the fake device's log.

## Limitations

- Two-factor cloud accounts are not supported yet (`/user/check` is unwired).
- The cloud flow has not been exercised with a real account on this host; the
  request shape is verified against production (see `docs/TESTING.md`).
- Video is receive-only. Audio is negotiated but not played back.
- MSD (virtual media) is wired in the kernel but not exposed in the UI yet.
- H.265 requires a device and a libwebrtc build that negotiates H.265; H.264 is
  the default.
- Relative mouse mode is implemented in the kernel; the UI uses absolute mode.
- The client is Linux desktop only; the kernel is platform-neutral.

## License

MIT. Protocol facts derived from GL.iNet's shipped applications and firmware;
the device's own web client is GPL-licensed PiKVM/kvmd code, and this
reimplementation is written from observation, not copied source.
