# Testing

## Measured coverage (kernel)

`dart test --coverage=coverage` + `coverage:format_coverage`, parsed from
`lcov.info`:

| file | line coverage |
|---|---|
| `lib/src/hid/hid_codec.dart` | 100% |
| `lib/src/hid/keymap.dart` | 100% |
| `lib/src/kvmd/kvmd_client.dart` | 96.0% |
| `lib/src/janus/janus_signaling.dart` | 91.8% |
| `lib/src/kvmd/kvmd_events.dart` | 89.8% |
| `lib/src/model/kvmd_models.dart` | 91.4% |
| **total** | **93.7% (404/431)** |

## Kernel tests (44)

Socket-level, against real local `HttpServer`/`WebSocket` servers rather than
mocks, so the HTTP and WebSocket code paths actually execute:

- `hid_codec_test.dart` - every frame opcode, signed 16-bit encoding, clamping,
  normalized-to-absolute mapping, JSON fallback payloads, non-ASCII rejection.
- `keymap_test.dart` - USB HID usage mapping including Flutter-style usages that
  carry the HID page (`0x00070004`), foreign-page rejection, reverse lookup.
- `kvmd_client_test.dart` - login form encoding, token propagation (cookie,
  header, query), error unwrapping, malformed responses, ATX/MSD/streamer/HID
  parameter queries, snapshot bytes, ws/janus URL derivation for http and https.
- `kvmd_events_test.dart` - event decoding, heartbeat, HID fallback helpers,
  malformed frame handling.
- `janus_signaling_test.dart` - create/attach handshake, watch parameters,
  offer/answer, plugin status events, error paths, trickle, keepalive, stop,
  destroy.

## App tests (13)

- `session_controller_test.dart` - orchestration against injected fakes: auth,
  info, state channel, Janus start/watch, offer answer, candidate trickle, HID
  routing (data channel vs ws), device state models, ATX and format switching,
  error phases, keyframe throttling, teardown.
- `session_page_test.dart` - the page renders at two viewport sizes without
  overflow, and a simulated physical key press reaches the controller as
  `KeyA` down/up.
- `widget_test.dart` - connect form validation.

## End-to-end evidence

`apps/glkvm/tool/fake_device.dart` is a fake kvmd+Janus device. The release
binary was launched under Xvfb against it and driven with `xdotool`:

- device log showed `POST /api/auth/login`, `/api/info`, `/api/ws` pings and
  `key` events arriving;
- the Janus fake answered create/attach/watch, received an answer and trickles;
- the UI reached `streaming` with `HID: ws` green and `1920x1080` from
  `/api/info`.

Screenshots: `docs/connect-screen.png`, `docs/session.png`.

## Known gaps

- No hardware in the loop on the development host, so real H.264 decode, frame
  rate and end-to-end latency are not measured here. The fake device proves the
  protocol path, not video quality.
- `JanusRemoteCandidate` handling and ICE failure recovery are covered by
  unit-level tests but not by a failing-network scenario.
- The cloud account login flow is documented but untested (not implemented).
- UI branches for MSD and relative mouse mode are kernel-only today.
