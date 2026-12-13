# Testing and verification

What is tested, how, and what was actually run on this host. Numbers measured
2026-12-12 with Flutter 3.50.2 / Dart 3.14.2 on Linux x86_64.

## Gate

```bash
make verify
```

runs the format gate, both analyzers, kernel tests with coverage, app tests
(including the visual-regression goldens), the discovery smoke test, the WebRTC
datachannel integration test, the release build and a headless launch
screenshot. CI runs the same steps on every push to `main`.

## Kernel coverage (95.2%, 995/1045 lines)

| file | coverage |
|---|---|
| `hid/hid_codec.dart` | 100% |
| `hid/keymap.dart` | 100% |
| `kvmd/kvmd_client.dart` | 89.4% |
| `cloud/rsa.dart` | 98.7% |
| `model/kvmd_models.dart` | 98.8% |
| `discovery/mdns.dart` | 98.6% |
| `cloud/gl_cloud.dart` | 96.1% |
| `kvmd/kvmd_events.dart` | 94.9% |
| `discovery/probe.dart` | 94.5% |
| `discovery/discovery.dart` | 95.3% |
| `janus/janus_signaling.dart` | 93.9% |
| `discovery/subnet.dart` | 90.2% |
| `hid/keyboard_actions.dart` | 100% |
| `hid/keyboard_layouts.dart` | 100% |
| **total** | **95.2%** |

The remainder is `toString()` helpers, timeout branches that need a silent
network, and four lines of `NetworkInterface.list` in `localSubnets` (the only
dart:io call the tests cannot fake).

## Kernel tests (135)

Socket-level against real local servers, not mocked HTTP stacks:

- HID framing and key mapping: every opcode, signed 16-bit encoding, clamping,
  normalized-to-absolute mapping, JSON fallback, USB HID page masking.
- Keyboard actions: chord parsing and aliases, press/release ordering, text
  expansion with Shift, punctuation and control characters, unsupported
  character reporting, validation against the supported code table.
- kvmd client: login form encoding, token propagation, error envelopes, ATX,
  MSD state/params/enable/remove, streamer and HID params, snapshot bytes and
  failures, ws/janus URL derivation for http and https.
- Event channel: decoding, heartbeat, malformed frames, socket-close error path.
- Janus: create/attach, watch params, offer/answer, plugin and gateway errors,
  hangup/detached, invalid JSON, trickle, keepalive, stop, destroy, socket close.
- Cloud: multipart login with RSA-encrypted password, `-2010` two-factor
  challenge with pending token and identity, `/user/check` verification (body
  and token), non-six-digit rejection, device list envelopes, relay URL.
- RSA: DER parsing of the vendor key, PKCS#1 v1.5 padding verified by
  decrypting, malformed DER rejection, empty message.
- Discovery: subnet parsing and host enumeration, probe accept/reject shapes
  over HTTP and TLS (self-signed certificate fixture, verification-on rejection),
  scanner progress and host cap, mDNS browse through a fake transport (PTR -> SRV
  -> A -> TXT, missing records, duplicate services, lookup failures), merge and
  deduplication between mDNS and scan.

## App tests (163, including 18 visual-regression goldens; 85.3% line coverage)

- Session controller: auth, info, state channel, Janus start/watch, offer
  answer, candidates, HID routing, device state events, ATX and format changes,
  audio mute, relative mouse, virtual-media refresh/mount/detach, error phases,
  keyframe throttling, metrics polling (including a failing peer), screenshot
  writing, teardown.
- Session page: toolbar and status at multiple sizes, held-key release, mute,
  mouse mode, virtual-media dialog (mount/detach/close), log panel, screenshot,
  reconnect, error rendering, toolbar collapse/expand, power confirmation,
  send-keys panel (predefined and custom chords, validation), paste/type text,
  macros (add, send, delete, persistence, invalid rejection), session info,
  mouse jiggler start/stop, microphone toggle, keyboard options (bad-link,
  Ctrl/Cmd swap) with persistence, virtual-media upload, clipboard paste,
  frame recording, keyboard layouts (AZERTY/QWERTZ/ЙЦУКЕН mapping), OCR with
  clipboard copy, device settings, virtual-media URL attach/download, macro
  edit/export/import with a path prompt, HUD and scaling toggles, panic key
  release (menu and Ctrl+Alt+Shift+R globally), recording playback with a
  scrubber, cancelled virtual-media uploads, mid-stream signaling loss and
  reconnect, and session tabs (add, switch, close).
- Input surface: pointer down/up/scroll, key press/release, release on focus
  loss, non-interactive mode.
- Connect page: validation, host normalization, 2FA field formatting and
  password combination, persisted host/user (never the password), scan
  prefill, cloud navigation, recent-host chips and remember-on-connect,
  first-run discovery hint and the appearance dialog (light/dark/system with
  persistence).
- Cloud page: login, device list, relay lookup, device password dialog,
  two-factor prompt (submit and cancel), offline and malformed devices.
- Discovery page: list rendering, selection, empty and error states, refresh,
  progress display.
- Settings and autoconnect: round-trip persistence (including theme mode),
  corrupt file fallback,
  `GLKVM_AUTOCONNECT` parsing, `GlkvmApp` routing.
- Visual regression: goldens for the connect page (clean and validation error),
  discovery page (devices and empty), session page (full and collapsed toolbar),
  virtual-media dialog, send-keys dialog, macros dialog, type-text dialog,
  session-info dialog, power confirmation, keyboard options, OCR dialog,
  device settings, recent-host connect screen, cloud two-factor dialog and
  cloud device list. Regenerate after an intentional UI
  change with `make goldens`.

## Integration test (real Linux engine)

`integration_test/hid_channel_test.dart` runs on the desktop engine and proves
the negotiated SCTP datachannel carries binary HID frames byte-for-byte:

```bash
make integration
```

On GitHub Actions the desktop runner prints the passing test and then exits 79
("no tests were found") because the host never receives the app-side report; CI
asserts on the test name in the output instead of the exit code.

## Native adapter coverage

`lib/src/session/webrtc_video_peer.dart` is a thin wrapper over libwebrtc. Its
pure helpers (ICE payload mapping, stats mapping) are unit tested; the
`RTCPeerConnection` calls need a real engine, so they are covered by the
integration test rather than by widget tests. That is why the file's line
coverage is lower than the rest of the app.

## Discovery evidence

```
$ dart run tool/discover.dart --http --port 8090 --subnet 127.0.0.1/32 --no-mdns
scanned 1/1
found: GLKVM RM1 · 127.0.0.1 · 1.10.3 at http://127.0.0.1:8090 (scan)
done: 1 device(s), 1 hosts in 172 ms
```

A scan of the development LAN (254 addresses, no GLKVM present) finished in
14.1 s with zero devices, confirming non-kvmd hosts are rejected.

## Live-service check

`packages/kvm_core/tool/cloud_probe.dart` against production returns
`code=-2001 Incorrect Username Or Password`, proving the embedded RSA key,
padding, multipart body and envelope parsing are accepted by the API.

## Measured rendering performance

On the host GPU (AMD Radeon Vega, Xwayland, 1330x807) with Impeller:
`frame p50 9.3 ms, p99 9.5 ms`. Under llvmpipe: p50 ~42 ms.
`packages/kvm_core/tool/bench.dart`: 0.13 us per HID key frame, 0.03 us per
absolute move, 1.5 us for the JSON fallback.

## Known gaps

- Microphone publishing depends on gateway renegotiation; only the track
  enable/disable path is unit-tested, real capture needs hardware.
- No physical GL-RM1 on the development host: real H.264 decode, fps, latency
  and audio are not measured here.
- mDNS browse has not run against a real device; it degrades to an empty list.
- A successful cloud login with a real account has not been exercised (only the
  live `-2001` rejection); the request shapes are covered by fake-server tests.
- Cloud account two-factor is implemented from the vendor bundle; no live 2FA
  account was available to test it end to end.
- ICE failure recovery is unit-tested but not exercised on a lossy link.
- OCR (`snapshotText`) is covered against the fake server; whether the device's
  OCR engine is installed and which languages it offers needs real hardware.
- Keyboard-layout tables are verified by unit tests against known key positions,
  not by typing into a real target OS.
- Virtual-media download and `write_remote` are tested against the fake server;
  the device's storage limits and remote fetch behaviour are untested live.
- Session tabs are widget-tested with one fake engine; running several live
  streams at once has not been measured.
- Recording playback decodes the frames the app wrote; very large recordings
  are not load-tested.
