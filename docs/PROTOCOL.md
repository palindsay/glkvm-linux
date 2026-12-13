# GLKVM protocol notes

Everything below was recovered from shipped artifacts, not from documentation.
Sources are named for each claim so a reader can re-check it.

## What was reverse engineered, and why that target

GL.iNet ships GLKVM as Windows, macOS, Android and iOS apps. The two desktop
builds (the ones analysed here) are Electron shells:

| Artifact | Format | Contents |
|---|---|---|
| `gl-kvm-1.6.0-release1-setup.exe` | NSIS installer containing `app-64.7z` | Electron app, `resources/app.asar` |
| `gl-kvm-1.6.0-release1.dmg` | DMG | `GLKVM.app` with `Contents/Resources/app.asar` |
| `glkvm-RM1-1.10.3-*.img` | device firmware | squashfs with the device web client |

Both desktop ASARs are the same electron-vite application (`package.json`
`gl-kvm` 1.6.0, Vue 3 + ant-design-vue renderer, main process bundle
`out/main/index.js`, renderer chunks under `out/renderer/assets/`). The only
platform difference is a native keyboard blocker (`resources/bin/win-key-blocker.exe`)
and a macOS helper process.

**The desktop app does not implement the KVM protocol.** It authenticates to
the GL cloud, resolves a relay URL, sets an `auth_token` cookie for that origin
and loads the device's own web client in an `<iframe>`
(`out/renderer/assets/remote-*.js`, `ConnectRemote`, `remoteUrl = "https://" + channelIp`).
The real client is the firmware web UI (`usr/share/kvmd/glweb`), which is what a
native rewrite has to speak to. That is why both the shell and the firmware were
analysed: the shell gives the account/relay layer, the firmware gives the actual
video and input protocol.

The device firmware is a PiKVM derivative: `kvmd` (Python, compiled to `.pyc`),
`ustreamer`, and a Janus WebRTC gateway (`usr/share/janus`), fronted by GL's own
Vue app `glweb` and an upstream PiKVM UI in `usr/share/kvmd/web`.

## Cloud layer (desktop shell)

Base URLs (`EnvUrlMap` in the renderer bundle):

| env | URL |
|---|---|
| release | `https://m-kvm-api.astrowarp.net` |
| releaseCN | `https://m-kvm-api.astrowarp.cn` |
| pre | `https://m-kvm-api.vixmini.co` |
| dev | `https://aw-kvm-dev.gl-inet.cn` |
| test | `https://aw-mobile-kvm-test.gl-inet.cn` |
| ustaging | `https://api.ustaging-kvm.com` |

Requests carry `token: <user token>`; paths are prefixed `/cloud-basic/cloud/v2`,
`/cloud-api/cloud`, `/sdwan` and `/sdwan/m-kvm`. Endpoints seen in the renderer:

- `POST /cloud-basic/cloud/v2/auth/login` (multipart form; password is RSA
  encrypted client-side with jsrsasign before sending)
- `POST /auth/authentication` (password re-check, includes `deviceId`)
- `GET /deviceList` - bound devices
- `GET /device/access?mac=&ddns=` - returns `result.info.url`, the relay URL
  (`https://<device-key>.<relay-domain>/...`) used as the iframe origin
- `GET /device/access-base-url` - relay base URL

Relay flow: the shell sets cookie `auth_token=<device token>` for the relay
origin, loads `https://<relay host>` in an iframe, and the device web client
performs its own login. The device token comes back from the iframe as a
`login_success` postMessage.

Shell/device bridge (`WebviewMsgType`): `is_pc_client`, `device_key_accepted`,
`login_success`, `mounted`, `screenshot`, `sync_device_info`,
`remote_keyboard_event`, `mouse_move`, `mouse_down`, `mouse_up`, `fullscreen`,
`open_webterm`, `upload_file`, `download_file`, `cancel_upload`,
`open_window_url`, `set_client_setting`, `hdmi_change`, `connection_change`,
`load_complete`. A native client does not need this bridge; it talks to the
device directly. It is documented because it proves the shell is only a wrapper.

## Local discovery

The vendor desktop app does not discover locally: its device list comes from the
cloud (`GET /deviceList`), and `resources/app.asar/package.json` has no mDNS
dependency. The firmware, however, runs Apple's Bonjour responder:

| Evidence | Meaning |
|---|---|
| `rootfs/etc/init.d/S79mdnsd` starts `/usr/sbin/mdnsd` | mDNS responder runs on the device |
| `rootfs/usr/bin/dns-sd` | DNS-SD client tooling present |
| `rootfs/etc/hostname` = `glkvm` | default `glkvm.local` hostname |
| `rootfs/etc/kvmd/janus/janus.jcfg` `ignore_mdns = true` | Janus does not announce itself |

Nothing guarantees a vendor-specific service type, so discovery treats mDNS as a
hint and confirms every candidate through the unauthenticated
`GET /api/info?fields=meta` and `GET /api/upgrade/version`. See
`docs/DISCOVERY.md` for the algorithm and limits.

## Device HTTP API (`kvmd`)

Auth (`usr/share/kvmd/web/share/js/login/main.js`,
`usr/share/kvmd/glweb/assets/index-*.js` function `dl`):

```
POST /api/auth/login      form-urlencoded: user, passwd, expire
                          -> {"ok":true,"result":{"token":"...","expire":0}}
GET  /api/auth/check      -> {"ok":true,"result":{"authenticated":true,...}}
POST /api/auth/login_with_2fa
POST /api/auth/logout
```

All other calls authenticate with the token. The GL client sends it as an
`auth_token` cookie **and** as a `token` header, and appends
`?auth_token=...` to WebSocket URLs (`Kt.getToken()` usage). Responses are
wrapped `{"ok":true,"result":...}`; failures are `{"ok":false,"error":...}` or a
non-200 status.

Endpoints present in the firmware client (110 paths; the ones a client UI needs):

| Area | Endpoints |
|---|---|
| info | `GET /api/info` (meta/server version, hw/model, streamer source + resolution, hid capabilities) |
| power | `POST /api/atx/click?button=power\|power_long\|reset`, `POST /api/atx/power?action=on\|off\|off_hard\|reset_hard` |
| streamer | `POST /api/streamer/set_params` (`video_format` 0=H.264, 1=H.265, plus bitrate/GOP), `GET /api/streamer/snapshot` (JPEG, or `ocr=1` for text/plain OCR with crop and language parameters) |
| HID | `POST /api/hid/set_params` (`keymap`, `mouse_output=absolute\|relative`, jiggler) |
| MSD | `POST /api/msd/set_connected?connected=0\|1`, `POST /api/msd/write_remote?url=`, `POST /api/msd/remove`, `GET /api/msd/read?image=`, `POST /api/msd/set_params` |
| system | `/api/system/get_param`, `set_param`, `get_config`, `set_config`, `get_network_config`, `set_network_config`, `time`, `timezone`, `hostname`, `ssl_cert`, `otg_functions`, `capability` |
| network | `/api/repeater/*`, `/api/tailscale/*`, `/api/zerotier/*`, `/api/netbird/*`, `/api/modem/*`, `/api/ap/*` |
| wake | `/api/wol/list|add|remove|scan|wake` |
| upgrade | `/api/upgrade/version|compare|upload|start|download|download_info|download_cancel|edid|get_edid|log|reboot|reset_default` |
| 2FA | `/api/2fa/show|create|init|delete|is_enabled` |
| TURN | `GET /api/turn/get_turn` |

`/api/info` is the capability probe: `hid.mouse.absolute` decides whether the
device supports tablet-mode input, `streamer.source.online` reports HDMI.

## `/api/ws` event channel

`wss://<host>/api/ws?auth_token=...` (firmware `Bo()`/`initApiWsMsgs`). The client
sends `{"event_type":"ping","event":{}}` on a timer and receives `pong` plus state
events. Event types (`ra` enum in the glweb bundle):

`pong`, `hid`, `hid_keymaps`, `atx`, `msd`, `streamer`, `fingerbot`, `turn`,
`repeater`, `modem`, `ap`, `switch`, `asr`.

State payloads are the same objects `/api/*` returns (`atx` with
`enabled`/`busy`/`leds.power`, `hid` with `online`/`busy`/`keyboard`/`mouse`,
`streamer` with `source.online`/`resolution`/`fps`).

### HID fallback over `/api/ws`

When the WebRTC data channel is unavailable the firmware sends HID as JSON on the
same socket (function `Ps`/`sendEvent` in glweb):

```json
{"event_type":"key","event":{"key":"KeyA","state":true}}
{"event_type":"mouse_button","event":{"button":"left","state":true}}
{"event_type":"mouse_move","event":{"to":{"x":-1000,"y":2000}}}
{"event_type":"mouse_relative","event":{"delta":[{"x":5,"y":-5}],"squash":true}}
{"event_type":"mouse_wheel","event":{"delta":[{"x":0,"y":120}],"squash":true}}
```

Key names are `KeyboardEvent.code` values (`KeyA`, `Enter`, `ControlLeft`,
`F11`); the device maps them to USB HID usages server-side
(`kvmd/keyboard/mappings.pyc` contains the table). Absolute coordinates are
signed 16-bit, `-32768` = left/top, `32767` = right/bottom
(`Ns(e, 0, width, -32768, 32767)`).

## HID data channel (binary)

The firmware prefers a pre-negotiated SCTP data channel (stream id 1,
`HID_DATA_CHANNEL_ID` in `usr/share/kvmd/web/share/js/kvm/hid_transport.js`) over
the WebSocket. Frames (function `Ps`):

| byte 0 | meaning | remainder |
|---|---|---|
| `0x01` | key | state (0/1), then ASCII key code |
| `0x02` | mouse button | state (0/1), then ASCII `left`/`right`/`middle` |
| `0x03` | absolute move | x int16 BE, y int16 BE (signed) |
| `0x04` | relative move | squash (0/1), then int8 x,y pairs |
| `0x05` | wheel | squash (0/1), then int8 x,y pairs |

## Video: Janus `janus.plugin.ustreamer`

Signaling runs on `wss://<host>/janus/ws?auth_token=...` (glweb `ensureJanus`).
Sequence:

1. `{"janus":"create","transaction":...}` -> `{"janus":"success","data":{"id":<session>}}`
2. `{"janus":"attach","plugin":"janus.plugin.ustreamer","opaque_id":"oid-...","transaction":...}` -> handle id
3. `{"janus":"message","body":{"request":"features"}}`
4. `{"janus":"message","body":{"request":"watch","params":{"orientation":0,"audio":false,"video":true,"mic":false,"camera":false,"video_format":0}}}`
   (`video_format` 0 = H.264, 1 = H.265; orientation 0/90/180/270)
5. gateway replies with `{"janus":"event",...,"jsep":{"type":"offer","sdp":...}}`
6. client answers: `{"janus":"message","body":{"request":"start"},"jsep":{"type":"answer","sdp":...}}`
7. ICE candidates: `{"janus":"trickle","candidate":{"candidate":"...","sdpMid":"0","sdpMLineIndex":0}}`
8. keepalive every ~30 s: `{"janus":"keepalive","session_id":<id>}`
9. stop: `{"janus":"message","body":{"request":"stop"}}` then `{"janus":"hangup","handle_id":<id>}`

The plugin reports `{"plugindata":{"data":{"result":{"status":"started"}}}}`
when media is flowing. The device also serves `/api/turn/get_turn` for TURN
credentials when the client is not on the LAN.

## What this repo implements

`packages/kvm_core` implements auth, the REST subset above, the `/api/ws` event
channel, the binary HID framing, the key mapping, Janus signaling, and the cloud
account layer (RSA/PKCS#1 v1.5 login with the embedded key, device list, relay
URL).
`apps/glkvm` adds libwebrtc (via `flutter_webrtc`) for the receive-only peer
connection, the HID data channel, and a Linux desktop UI.

Not implemented yet: cloud two-factor verification (`/user/check`), MSD file
upload, virtual keyboard layouts beyond the default `en-us`, audio playback.
