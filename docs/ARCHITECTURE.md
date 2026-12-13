# Architecture

This document describes how the client is structured, where the boundaries are,
and why. It is written against the current source tree; file paths are real.

## Goals and non-goals

Goals:

- Speak the device protocol directly from Linux, without a browser engine.
- Keep protocol logic testable in pure Dart, separate from Flutter and from the
  media stack, so it can be verified against socket-level fakes.
- Make interactive latency measurable rather than asserted.

Non-goals:

- Reimplementing the device's web UI (settings, MSD, updates). The client covers
  what is needed to connect, view and control; the web UI remains available.
- Supporting platforms other than Linux desktop in the app layer. The kernel has
  no platform-specific code beyond `dart:io`.

## Layers

```
apps/glkvm (Flutter UI)
  ├─ connect page, discovery page, cloud page        user entry points
  ├─ session tabs, session page, input surface        presentation + input
  ├─ dialogs (macros, OCR, device settings, media)    session tooling
  └─ session controller, WebRTC peer, metrics         orchestration
                 │
                 ▼  package:kvm_core (no Flutter imports)
  ├─ kvmd client (/api/auth, /api/info, /api/atx, ...)
  ├─ kvmd events (/api/ws)
  ├─ HID codec + key map + keyboard layouts
  ├─ Janus signaling (janus.plugin.ustreamer)
  ├─ cloud client (RSA login, device list, relay URL)
  └─ discovery (mDNS browse, kvmd probe, subnet scan)
```

The dependency direction is one-way: `apps/glkvm` depends on `kvm_core`;
`kvm_core` depends only on `dart:io`, `dart:convert` and `multicast_dns`.

## Session lifecycle

1. **Transport probe** (`KvmdProbe`): `GET /api/info?fields=meta` over the
   device's HTTPS endpoint. A kvmd device answers `{"ok":true,"result":
   {"meta":{...}}}`. `GET /api/upgrade/version` supplies model and firmware when
   available. Used by discovery and by the connect page for diagnostics.
2. **Authentication** (`KvmdClient.login`): form-encoded
   `POST /api/auth/login` with `user`, `passwd`, `expire`. The token is held in
   memory only.
3. **State channel** (`KvmdEventsClient`): `wss://<host>/api/ws?auth_token=...`,
   carrying state events and the JSON HID fallback transport.
4. **Media negotiation** (`JanusSignaling` + `WebRtcVideoPeer`): create session,
   attach `janus.plugin.ustreamer`, send `watch` with the requested video
   format, exchange the SDP offer/answer, then start the stream.
5. **HID transport**: a pre-negotiated SCTP data channel (label `hid`,
   `negotiated: true`, id 1, ordered) carries binary HID frames. If it does not
   open, the controller falls back to `/api/ws` JSON events.
6. **Metrics**: `getStats()` is polled once per second and converted into
   `StreamMetrics` deltas (fps, bitrate, decode ms/frame, jitter, loss, RTT).
7. **Keyboard tooling**: `kvm_core` exposes `parseCombo`, `comboEvents` and
   `textKeyEvents`, so chords and typed text are pure functions over
   `KeyboardEvent.code` identifiers; the session controller only frames them.
   `keyboard_layouts.dart` maps characters to physical keys for US, UK, German,
   French AZERTY, Spanish, Italian and Russian targets, and macros persist
   through `ConnectionSettings` (with JSON export/import).
8. **Resilience and keyboard behaviour**: dropped signaling schedules a
   reconnect with exponential backoff (bounded attempts); bad-link mode and
   Ctrl/Cmd swapping are applied inside `sendKey` so every input path honours
   them. Keyboard preferences persist with the connection settings.
9. **Multi-session**: `SessionTabsPage` keeps one `SessionPage` per tab in an
   `IndexedStack`, each owning its own controller and teardown.
10. **Peripherals**: virtual media (`/api/msd` state, `set_params`,
   `set_connected`, streaming `write`, `read`, `write_remote`), relative mouse
   (`/api/hid/set_params mouse_output`) and audio mute (received audio track
   `enabled`) are driven from the session controller and surfaced in the
   toolbar.
11. **Diagnostics and capture**: `snapshotText` runs device-side OCR with
    language and crop parameters; `StreamMetrics` feeds both the status bar and
    an optional overlay; screenshots and frame recording write to the local
    filesystem, and recordings are replayed from the same directory.
12. **Appearance**: `appThemeMode` is a process-wide notifier seeded from
    `ConnectionSettings`; `GlkvmApp` supplies light and dark schemes and follows
    the stored preference, so the appearance dialog repaints every surface.
13. **Cancellation**: virtual-media uploads take an `isCancelled` callback; the
    kernel aborts the HTTP request and raises `MsdUploadCancelled`, which the
    dialog reports as an expected outcome rather than an error.

`SessionController` owns this state machine and exposes a `SessionPhase` plus a
log stream. It never touches widgets; the session page subscribes to it.

## Input path

- Physical keys are mapped from `PhysicalKeyboardKey.usbHidUsage` (page masked to
  0x07) to the `KeyboardEvent.code` vocabulary via `webCodeForUsbHidUsage`.
- `HidCodec` produces the binary frames the device expects: key
  `[0x01, state, ...ascii]`, button `[0x02, state, ...]`, absolute move
  `[0x03, x_hi, x_lo, y_hi, y_lo]`, relative/wheel as signed byte pairs.
- Pointer coordinates are normalised through the letterboxed video rectangle
  (`contentRectFor`/`normalizeToContent`) so bars do not shift the remote cursor.
- Motion is coalesced (`PointerCoalescer`) to at most one update per 8 ms; button
  presses flush immediately so clicks land at the pressed position.
- Held keys are released on focus loss and on dispose, so a modifier cannot stay
  down on the remote machine.

## Rendering

Video is rendered through `flutter_webrtc`'s `RTCVideoRenderer`, which wraps the
decoded frames as a GPU external texture; Flutter's Impeller rasterizer composites
them without a Dart-heap copy. `SchedulerBinding.addTimingsCallback` samples
build+raster durations and the session log reports p50/p99 every five seconds, so
a regression in the UI pipeline is visible during a session.

## Security boundaries

- The device password is used for one request and discarded; only host and user
  are persisted (`~/.config/glkvm-linux/settings.json`).
- The device serves a self-signed certificate. The client accepts it for LAN
  sessions (there is no CA to chain to) and documents the trade-off in
  `SECURITY.md`. The cloud API is verified against the system trust store.
- Tokens live in memory. The cloud device token is set as a cookie for the relay
  origin only.
- Discovery probes are unauthenticated GETs; they reveal nothing but model,
  firmware and hostname.

## Testing strategy

- `packages/kvm_core/test` runs against real local sockets: `HttpServer` for
  kvmd, `WebSocket` for the event channel, a fake Janus gateway, and a fake cloud
  server. Nothing is mocked at the HTTP layer.
- `apps/glkvm/test` injects fake clients, peers and discovery runners into the
  controller and widgets.
- `apps/glkvm/integration_test/hid_channel_test.dart` runs on the real Linux
  engine and proves the negotiated datachannel carries binary frames.
- `test/golden_test.dart` renders every screen with the test font and compares
  against committed PNGs, so unintended layout changes fail CI.
- `tool/verify.sh` is the gate; CI runs the same steps plus the integration test.

## Known gaps

See "Limitations" in `README.md` and the unverified list in `docs/TESTING.md`.
The main one is that no physical GL-RM1 was available on the development host;
everything else was exercised against the fake device and the production cloud
API.
