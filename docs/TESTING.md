# Testing

## Measured coverage (kernel)

`dart test --coverage=coverage` + `coverage:format_coverage`, parsed from
`lcov.info`:

| file | line coverage |
|---|---|
| `hid/hid_codec.dart` | 100% |
| `hid/keymap.dart` | 100% |
| `kvmd/kvmd_client.dart` | 96.0% |
| `cloud/rsa.dart` | 92.2% |
| `janus/janus_signaling.dart` | 91.8% |
| `model/kvmd_models.dart` | 91.4% |
| `kvmd/kvmd_events.dart` | 89.8% |
| `cloud/gl_cloud.dart` | 88.7% |
| `discovery/discovery.dart` | 95.3% |
| `discovery/probe.dart` | 94.5% |
| `discovery/subnet.dart` | 74.4% |
| `discovery/mdns.dart` | 42.1% |
| **total** | **88.6% (748/844)** |

## Kernel tests (78)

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
- `rsa_test.dart` - DER SubjectPublicKeyInfo parsing of the vendor key (512-bit
  modulus, e=65537), PKCS#1 v1.5 padding verified by decrypting with a test
  keypair, randomized padding, length limits, base64 output shape.
- `discovery_test.dart` - subnet parsing/masking/host enumeration, probe accept
  and reject shapes (wrong body, 404, connection refused), scanner progress and
  host cap, discovery without mDNS.
- `discovery_merge_test.dart` - TXT record parsing, mDNS results merged with scan
  results, non-kvmd mDNS candidates dropped, deduplication across paths.
- `cloud_test.dart` - multipart login with an RSA-encrypted password, error
  envelopes (-2001, -2010), token header on authenticated calls, device list
  parsing across envelope shapes, relay URL resolution, missing URL, non-JSON
  responses.

## App tests (52)

- `session_controller_test.dart` - orchestration against injected fakes: auth,
  info, state channel, Janus start/watch, offer answer, candidate trickle, HID
  routing (data channel vs ws), device state models, ATX and format switching,
  error phases, keyframe throttling, screenshot writing, teardown.
- `session_page_test.dart` - the page renders at two viewport sizes without
  overflow, and a simulated physical key press reaches the controller as
  `KeyA` down/up.
- `cloud_page_test.dart` - account login lists devices, selecting an online
  device resolves the relay URL and asks for the device password before opening
  a session; login errors render; offline devices are not selectable.
- `video_rect_test.dart` - letterbox and pillarbox geometry, corner mapping,
  clamping inside bars, degenerate inputs.
- `stream_metrics_test.dart` - rate derivation from cumulative `getStats()`
  counters, decode time, loss/drop flags, missing-report handling, diagnostics
  formatting, EMA smoothing.
- `pointer_coalescer_test.dart` - burst collapsing, per-interval flush cap,
  immediate flush on click, dispose dropping pending state (fake clock).
- `autoconnect_test.dart` - `GLKVM_AUTOCONNECT` parsing: scheme, port, colon in
  password, malformed inputs.
- `widget_test.dart` - connect form fields (host/user/password/2FA), host
  validation, digit-only 2FA formatting capped at six, `combinePassword`.
- `discovery_page_test.dart` - device list rendering with model/firmware/latency,
  selection returns the device, empty and error states, and the connect page
  prefilling the address from a discovered device.

## Integration test (real Linux engine)

`integration_test/hid_channel_test.dart` runs on the actual desktop engine, not
the Dart VM, and proves the HID transport the unit tests cannot:

```bash
cd apps/glkvm
Xvfb :98 -screen 0 1280x800x24 &
DISPLAY=:98 flutter test integration_test/hid_channel_test.dart -d linux
```

It creates two loopback peer connections with the same pre-negotiated channel
parameters the client uses (`negotiated: true`, `id: 1`, `ordered: true`), opens
the channel, and asserts that binary HID frames arrive byte-for-byte. Result on
this host: passed.

On GitHub Actions the desktop runner prints the passing test and then exits 79
with "no tests were found", because the host never receives the app-side result
report. CI therefore asserts on the test name in the output rather than the exit
code; the test still runs and reports success.

2FA is implemented the way kvmd does it: the six-digit code is appended to the
password (`combinePassword`), so no separate endpoint is needed.
- `session_page_test.dart` also covers: held keys released on unmount, immersive
  mode keeping an exit affordance, and Reconnect building a fresh controller
  with the same credentials.
- `widget_test.dart` - connect form validation.

## Discovery evidence

Against the fake device, with real sockets:

```
$ dart run tool/discover.dart --http --port 8090 --subnet 127.0.0.1/32 --no-mdns
scanned 1/1
found: GLKVM RM1 · 127.0.0.1 · 1.10.3 at http://127.0.0.1:8090 (scan)
done: 1 device(s), 1 hosts in 172 ms
```

A scan of the development LAN (`192.168.1.0/24`, no GLKVM present) completed 254
hosts in 14.1 s and reported zero devices, confirming that non-kvmd hosts are
rejected rather than listed.

## Live-service check

`packages/kvm_core/tool/cloud_probe.dart` exercises the production GL cloud API
with the Dart implementation:

```
$ dart run tool/cloud_probe.dart --email nobody@example.com --password definitely-wrong
login rejected: code=-2001 msg=Incorrect Username Or Password.
```

A `-2001` (rather than a crypto/parse error) proves the embedded RSA key, the
PKCS#1 padding, the multipart body and the envelope parsing are accepted by
`m-kvm-api.astrowarp.net`. The app was also driven under Xvfb against that API
and rendered the same message, screenshot in `docs/cloud-login-error.png`.

## End-to-end evidence

`apps/glkvm/tool/fake_device.dart` is a fake kvmd+Janus device. The release
binary was launched under Xvfb against it and driven with `xdotool`:

- device log showed `POST /api/auth/login`, `/api/info`, `/api/ws` pings and
  `key` events arriving;
- the Janus fake answered create/attach/watch, received an answer and trickles;
- the UI reached `streaming` with `HID: ws` green and `1920x1080` from
  `/api/info`.

Screenshots: `docs/connect-screen.png`, `docs/session.png`,
`docs/cloud-screen.png`, `docs/installed-launch.png`.

The packaged artifact was verified separately: `tool/package.sh` produced
`glkvm-1.0.0-linux-x86_64.tar.gz`, `install.sh` installed it into a scratch
prefix without root, and the installed binary was launched from `/`, connected
to the fake device, delivered key events and wrote a valid JPEG screenshot to
`~/Pictures`.

## Measured rendering performance

The packaged binary was run on the host GPU (AMD Radeon Vega, Xwayland,
1330x807) against the fake device with `GLKVM_AUTOCONNECT`, Impeller enabled:

```
Using the Impeller rendering backend (OpenGLESSDF)
frame p50 9.3 ms, p99 9.5 ms over 4 frames
```

Under Xvfb with llvmpipe (no GPU) the same scene reports p50 ~42 ms, confirming
the GPU path is what carries the rasterizer.

`packages/kvm_core/tool/bench.dart` reports the input hot path on this host:
0.16 us/HID key frame, 0.03 us/absolute move, 1.5 us/JSON fallback.

## Known gaps

- No hardware in the loop on the development host, so real H.264 decode, frame
  rate and end-to-end latency are not measured here. The fake device proves the
  protocol path, not video quality.
- Two-factor cloud accounts return code `-2010`; `/user/check` is not wired up.
- A successful cloud login with a real account has not been exercised here (no
  credentials on this host); the request shape is verified by the live `-2001`
  response and the fake-server tests.
- `JanusRemoteCandidate` handling and ICE failure recovery are covered by
  unit-level tests but not by a failing-network scenario.
- mDNS discovery has not been exercised against a real device; the browse path
  degrades to an empty list when no responder exists, and the scan path found the
  fake device.
- Audio playback is negotiated but unverified end to end, because the fake
  gateway sends no RTP.
- MSD (virtual media) and relative mouse mode are kernel-only today.
