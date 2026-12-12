# GL.iNet GLKVM (GL-RM1 "Comet") — KVMD REST + WebSocket API reference

Firmware analysed: **1.10.3** (image `/data/glkvm/glkvm-RM1-1.10.3.img`, rootfs at `/data/glkvm/rootfs`).
Purpose: everything needed to re-implement the vendor web client in another language.

Every statement below is tagged:

* **[O]** observed — read directly from shipped code. Citation given as `file:line` for JavaScript
  (`glweb.js` = beautified `/usr/share/kvmd/glweb/assets/index-CwWGoVuv.js`) or as
  `module.function` for the compiled kvmd Python modules (`/usr/lib/python3.12/site-packages/kvmd/...*.pyc`,
  disassembled with `docs/tools/dis_pyc.py`).
* **[I]** inferred — a conclusion drawn from observed code but not literally spelled out (e.g. a field
  type that the server validates but never echoes). Marked explicitly, never used for field names.

Nothing here is invented: if a field name is listed, it appears as a string constant in the client or
in the server bytecode.

---

## 1. Transport, envelope, authentication

### 1.1 URL layout

* REST is served under `/api/...`; nginx rewrites `/api/X` → `/X` on the kvmd upstream
  **[O]** `/etc/kvmd/nginx/gl.ctx-server.conf:184-190`, and `/api/ws` → `/ws` **[O]** `:72-79`.
* Streaming (`/streamer/*`) is proxied to ustreamer, not kvmd **[O]** `gl.ctx-server.conf:196+`.

### 1.2 Response envelope

* Success: HTTP 200 with `{"ok": true, "result": <payload>}` — the client's axios wrapper unwraps exactly
  `{ok, result}` and rejects when `ok` is falsy **[O]** `glweb.js:10484-10494`.
* Error: HTTP 4xx/5xx with a **flat** body `{"error": "<exception class name>", "error_msg": "<text>"}` —
  no `ok` key. `make_json_response` only adds the `{ok, result}` wrapper when `status == 200` and
  `wrap_result` is true; otherwise it returns the dict as-is **[O]** `htserver.pyc:make_json_response`
  (bytecode: `wrap_result and status == 200` guard) and `htserver.pyc:make_json_exception`
  (builds `('error','error_msg')` with the exception's HTTP status). The client's axios wrapper treats a
  missing/false `ok` as an error and rejects with the raw body **[O]** `glweb.js:10484-10494`.
* Known status codes used by the client: 401/403 = not authenticated / bad credentials
  **[O]** `glweb.js:10471-10472,10574`; 429 = login rate-limited, body additionally carries
  `remaining_time` **[O]** `auth.pyc:__login_handler` (`('error','error_msg','remaining_time')`, 429).
  Note: the client reads that value as `data.result.remaining_time` **[O]** `glweb.js:10576`, i.e. it
  assumes a wrapped body for 429 — a discrepancy with the generic flat error format above; treat
  `remaining_time` as present in either `body.remaining_time` or `body.result.remaining_time`.

### 1.3 Authentication

* `POST /api/auth/login` is **form-urlencoded** (`formData: true`) **[O]** `glweb.js:10502-10504`.
  Fields: `user` (string, always `"admin"` in the client **[O]** `glweb.js:10527`),
  `passwd` (string), `expire` (integer seconds, server default `"0"` = default TTL)
  **[O]** `api/auth.pyc:__login_handler` reads `user`, `passwd`, `expire`.
  When 2FA is enabled the client concatenates the 6-digit TOTP code onto the password
  (`passwd = password + twofaCode`) **[O]** `assets/loginPage-CMZ73HJh.js` (login form `m` computed as
  `{user, passwd: twofaEnabled ? passwd+twofaCode : passwd}`).
* Successful login returns `result.token` **[O]** `loginPage-CMZ73HJh.js` (`a.token`), and also sets the
  `auth_token` cookie server-side (`_COOKIE_AUTH_TOKEN`, `set_cookies` in `auth.pyc`).
* Authenticating subsequent requests — the server accepts any of **[O]** `api/auth.pyc` string constants
  `X-KVMD-User`/`X-KVMD-Passwd`, `Authorization: basic ...`, header `Token`, query `auth_token`,
  cookie `auth_token`, or a Unix-socket peer:
  * cookie `auth_token=<token>` (what the web client stores) **[O]** `glweb.js:239,8719,10638`;
  * HTTP header `token: <token>` (the GL client's axios interceptor) **[O]** `glweb.js:10482-10483`;
  * query string `?auth_token=<token>` (used for WebSocket and `<img>`/window URLs) **[O]**
    `glweb.js:283,6420,6627`.
* `GET /api/auth/check` returns 200 when the token is valid, 401/403 otherwise **[O]** `glweb.js:10507`,
  `session.js:72-95`.
* Logout invalidates the token and clears the cookie: `POST /api/auth/logout` **[O]** `glweb.js:10506`.

### 1.4 WebSocket authentication

`new WebSocket("wss://<host>/api/ws?auth_token=" + token)` **[O]** `glweb.js:8206,6625-6627`,
`web/share/js/kvm/session.js:74` + `tools.js:81-84`. Server-side token sources, in order:
query `auth_token`, header `Token`, cookie `auth_token` **[O]** `server.pyc:KvmdServer.__ws_handler`
(strings `auth_token`, `Token`, `cookies`).

---

## 2. REST endpoints

Notation: parameters are **query-string** parameters unless the row says "body". This is how both clients
send them (`tools.js:51-58` builds `URLSearchParams` for GET *and* POST; the GL client passes axios
`params`) **[O]**. Booleans are sent as `0`/`1` or `true`/`false` (server `valid_bool` accepts both)
**[O]** `validators/basic.pyc`.

### 2.1 Auth, init, 2FA

| Method | Path | Parameters | Response `result` | Evidence |
|---|---|---|---|---|
| POST | `/api/auth/login` | body form: `user`, `passwd`, `expire` | `{token, failed_since_last_success}`; if 2-step login is enabled instead `{two_step_required:true, two_step_token, expires_in}` | [O] `auth.pyc:__login_handler` |
| POST | `/api/auth/login_with_2fa` | none | same as login success | [O] client only `glweb.js:10505`; no handler string in kvmd 1.10.3 → **legacy/unused** [I] |
| POST | `/api/auth/logout` | none | `{}` | [O] `glweb.js:10506` |
| GET | `/api/auth/check` | none | `{}` (200) / 401 | [O] `glweb.js:10507` |
| POST | `/api/auth/two_step_complete` | `two_step_token` | `{token, failed_since_last_success}` | [O] `auth.pyc:__two_step_complete_handler` |
| GET | `/api/auth/two_step_pending` | none | `{pending: bool}` | [O] `auth.pyc:__two_step_pending_handler` |
| POST | `/api/auth/two_step_approve` | `two_step_token` | `{approved: bool}` | [O] `auth.pyc:__two_step_approve_handler` |
| POST | `/api/auth/two_step_reject` | `two_step_token` | `{rejected: bool}` | [O] `auth.pyc:__two_step_reject_handler` |
| GET | `/api/auth/two_step_login` | none | `{enabled: bool}` | [O] `auth.pyc:__two_step_login_get_handler` |
| PUT | `/api/auth/two_step_login` | JSON body `{enabled: bool}` | `{}` | [O] `auth.pyc:__two_step_login_put_handler` |
| GET | `/api/auth/rate_limit_status` | none | `{...}` rate-limit counters | [O] route string in `auth.pyc` [I] exact fields |
| GET | `/api/auth/locked_clients` | `client_ip` | `{locked_clients: [...]}` | [O] `auth.pyc` strings `client_ip`,`locked_clients` |
| POST | `/api/auth/unlock_client` | `mac` | `{}` | [O] `auth.pyc` strings `mac`,`/proc/gl-hw-info/device_mac` |
| POST | `/api/init/init` | `password` | `{}` (403 if already initialised, 400 weak password) | [O] `init.pyc:__init_handler`; auth_required=False |
| GET | `/api/init/is_inited` | none | `{is_inited: bool, country_code: str}` | [O] `init.pyc:__is_inited_handler`, `glweb.js:10591-10594` |
| POST | `/api/init/change_password` | `user`, `old_password`, `new_password` | `{}` (401 bad old password) | [O] `init.pyc:__change_password_handler` |
| POST | `/api/2fa/create` | none | `{secret, uri}` (403 if secret file exists) | [O] `twofa.pyc:__create_handler` |
| POST | `/api/2fa/init` | `secret`, `key` (6-digit code) | `{}` (403 wrong code) | [O] `twofa.pyc:__init_handler` |
| GET | `/api/2fa/show` | none | `{name:"GLKVM", issuer_name:"GLKVM", URI}` (404 if not created) | [O] `twofa.pyc:__show_handler` |
| GET | `/api/2fa/is_enabled` | none | `{enabled: bool}` | [O] `twofa.pyc:__is_enabled_handler`, `glweb.js:10664` |
| POST | `/api/2fa/delete` | none | `{}` | [O] `twofa.pyc:__delete_handler` |
| POST | `/api/2fa/verify` | `code` | `{}` (403 invalid, 404 no secret) | [O] `twofa.pyc:__verify_handler` |

Password policy for init/change_password: 10–63 chars, at least two of upper/lower/digit/special
**[O]** `init.pyc` constant `_WEAK_PASSWORD_MSG`.

### 2.2 System info

| Method | Path | Parameters | Response `result` | Evidence |
|---|---|---|---|---|
| GET | `/api/info` | `fields` (comma list, subset of `auth,meta,extras,health,system`; `hw` is a pseudo-field that nests `{health,platform}`) | see §2.2.1 | [O] `glweb.js:9127,9462` (`fields: "auth,meta,extras"`), `info/__init__.pyc:InfoManager.get_state` |

#### 2.2.1 `GET /api/info` payload shape

Assembled by `InfoManager.get_state` from sub-managers **[O]** `info/*.pyc`:

```json
{
  "auth":   {"enabled": false},
  "meta":   {"server": "...", "host": "..."},
  "extras": {"parts": [{"name": "...", "sui": "...", "daemon": {...}, "port": {...}}]},
  "health": {"temp": {"cpu": 0}, "cpu": {"percent": 0},
             "mem": {"total": 0, "free": 0, "available": 0, "buffers": 0, "cached": 0},
             "net": {"eth0": {"rx": 0, "tx": 0}},
             "throttling": {"parsed_flags": [], "raw_flags": 0}},
  "system": {"kvmd": {"version": "..."},
             "streamer": {"version": "...", "features": {...}},
             "kernel": {"system": "...", "release": "...", "version": "...", "machine": "..."},
             "platform": {"rpi": {"type": "...", "base": "...", "serial": "..."}}}
}
```

* `health.temp.cpu`, `health.cpu.percent`, `health.mem.*`, `health.net.*` — keys **[O]**
  `info/health.pyc:HealthInfoSubmanager.get_state` (`('temp','cpu','mem','net','throttling')`, `'percent'`,
  and `__get_mem`/`__get_net` build dicts) [I] on the exact sub-keys of `mem`/`net`.
* `system.*` keys **[O]** `info/system.pyc:SystemInfoSubmanager.get_state`
  (`('kvmd','streamer','kernel','platform')`, `('system','release','version','machine')`,
  `('type','base','serial')`).
* `hw` grouping **[O]** `info/__init__.pyc:get_state` — when `fields` contains `hw`, the result is
  `{"hw": {"health": {...}, "platform": {...}}}` instead of top-level `health`/`system`.

### 2.3 HID (keyboard/mouse)

| Method | Path | Parameters | Response `result` | Evidence |
|---|---|---|---|---|
| GET | `/api/hid` | none | `{enabled, online, busy, connected, keyboard:{online, leds:{caps,scroll,num}, outputs:{available:[], active:""}}, mouse:{online, absolute, outputs:{available:[], active:""}}, jiggler:{enabled, active, interval}}` | [O] `plugins/hid/otg/__init__.pyc:Plugin.get_state` (exact `BUILD_CONST_KEY_MAP` keys) |
| POST | `/api/hid/set_params` | `keyboard_output`, `mouse_output`, `jiggler` (bool), `jiggler_interval` (1–3600 s) | `{}` | [O] `api/hid.pyc:__set_params_handler` |
| POST | `/api/hid/set_jiggler_schedule` | `periods` = list of `{start:"HH:MM", end:"HH:MM"}` (JSON body) | `{}` | [O] `api/hid.pyc`, `validators/hid.pyc:valid_hid_jiggler_schedule` |
| POST | `/api/hid/set_connected` | `connected` (bool) | `{}` | [O] `api/hid.pyc:__set_connected_handler`, `hid.js:296` |
| POST | `/api/hid/reset` | none | `{}` | [O] `api/hid.pyc:__reset_handler`, `hid.js:306` |
| GET | `/api/hid/keymaps` | none | `{keymaps:{default:"<name>", available:["<name>", ...]}}` | [O] `api/hid.pyc:get_keymaps` (`('default','available')`) |
| POST | `/api/hid/print` | query `limit` (int, 0 = no limit), `keymap` (string), `slow` (bool); **body** = raw text, `Content-Type: text/plain` | `{}` (413 if too long) | [O] `hid.js:75` (`httpPost("api/hid/print", {limit:0,keymap,slow}, ..., text, "text/plain")`), `glweb.js:9156-9160` |
| POST | `/api/hid/events/send_shortcut` | `keys` (repeated list), `no_ignore_keys`, `slow` | `{}` | [O] `api/hid.pyc:__events_send_shortcut_handler` |
| POST | `/api/hid/events/send_key` | `key`, `state`, `finish` | `{}` | [O] `api/hid.pyc:__events_send_key_handler` |
| POST | `/api/hid/events/send_mouse_button` | `button`, `state` | `{}` | [O] `api/hid.pyc` |
| POST | `/api/hid/events/send_mouse_move` | `to.x`, `to.y` | `{}` | [O] `api/hid.pyc` |
| POST | `/api/hid/events/send_mouse_relative` | `delta.x`, `delta.y`, `squash` | `{}` | [O] `api/hid.pyc:__process_http_delta_event` |
| POST | `/api/hid/events/send_mouse_wheel` | `delta.x`, `delta.y`, `squash` | `{}` | [O] `api/hid.pyc` |
| POST | `/api/hid/events/send_touch` | `to.x`, `to.y`, `touching` | `{}` | [O] `api/hid.pyc` |

Value domains (server-side validators, **[O]** `validators/hid.pyc`):

* `keyboard_output` ∈ `usb`, `ps2`, `disabled`.
* `mouse_output` ∈ `usb` (absolute), `usb_win98`, `usb_rel` (relative), `usb_hybrid`, `usb_touch`, `ps2`, `disabled`.
* `button` ∈ `left`, `right`, `middle`, `up`, `down` **[O]** `mouse.pyc` (`MOUSE_TO_EVDEV`).
* `key` ∈ the Web KeyboardEvent `code` set **[O]** `keyboard/mappings.pyc:KEYMAP` — full list:
  `KeyA`…`KeyZ`, `Digit0`…`Digit9`, `Enter`, `Escape`, `Backspace`, `Tab`, `Space`, `Minus`, `Equal`,
  `BracketLeft`, `BracketRight`, `Backslash`, `Semicolon`, `Quote`, `Backquote`, `Comma`, `Period`,
  `Slash`, `CapsLock`, `F1`…`F12`, `PrintScreen`, `Insert`, `Home`, `PageUp`, `Delete`, `End`, `PageDown`,
  `ArrowRight/Left/Down/Up`, `ControlLeft/Right`, `ShiftLeft/Right`, `AltLeft/Right`, `MetaLeft/Right`,
  `Pause`, `ScrollLock`, `NumLock`, `ContextMenu`, `NumpadDivide/Multiply/Subtract/Add/Enter`,
  `Numpad1`…`Numpad9`. Also `EuroSign` (via symmap) **[O]** `keyboard/keysym.pyc`.
* Mouse absolute coordinates are 16-bit signed (`-32768..32767`), relative deltas 8-bit signed
  (`-127..127`) **[O]** `mouse.pyc:MouseRange.MIN/MAX`, `MouseDelta.MIN/MAX`;
  GL client normalises to that range before sending **[O]** `glweb.js:24421-24434`.

### 2.4 ATX (power/reset)

| Method | Path | Parameters | Response `result` | Evidence |
|---|---|---|---|---|
| GET | `/api/atx` | none | `{enabled, busy, power, leds:{power:bool, hdd:bool}}` | [O] `plugins/atx/glatx.pyc:Plugin.get_state` (`('enabled','busy','power','leds')`, `('power','hdd')`) |
| POST | `/api/atx/power` | `action` ∈ `on`,`off`,`off_hard`,`reset_hard`; `wait` (bool) | `{}` (409 if another ATX op is running) | [O] `api/atx.pyc` (`action`,`wait`), `validators/kvm.pyc:valid_atx_power_action` |
| POST | `/api/atx/click` | `button` ∈ `power`,`power_long`,`reset` | `{}` (409 busy) | [O] `api/atx.pyc:__click_handler`, `validators/kvm.pyc:valid_atx_button`, `atx.js:97`, `glweb.js:9196-9200` |

GL client button menu: `power` ("0.5s"), `power_long` ("6.5s"), `reset` **[O]** `glweb.js:6689-6698`.

### 2.5 Mass storage (MSD)

| Method | Path | Parameters | Response `result` | Evidence |
|---|---|---|---|---|
| GET | `/api/msd` | none | `{enabled, online, busy, storage:{images:{...}, parts:[...], free:0}, drive:{image, cdrom, rw}, drive_partition, available_devices:[...]}` | [O] `plugins/msd/otg/__init__.pyc:Plugin.get_state` |
| POST | `/api/msd/set_params` | `image` (string, image name), `cdrom` (bool), `rw` (bool) | `{}` | [O] `api/msd.pyc` (`image`,`cdrom`,`rw`), `msd.js:291`, `glweb.js:6546` |
| POST | `/api/msd/set_connected` | `connected` (bool) | `{}` | [O] `msd.js:364`, `glweb.js:9180` |
| POST | `/api/msd/set_enabled` | `enabled` (bool) | `{}` | [O] `api/msd.pyc` |
| GET | `/api/msd/partition_show` | none | `{devices:[{device, uuid, filesystem, label, is_current}]}` | [O] `api/msd.pyc` (`devices`,`uuid`,`filesystem`,`label`,`is_current`) |
| POST | `/api/msd/partition_connect` | `path` | `{}` | [O] `glweb.js:9188-9192` |
| POST | `/api/msd/partition_disconnect` | none | `{}` | [O] `glweb.js:9193` |
| POST | `/api/msd/switch_partition` | `path` | `{}` | [O] `api/msd.pyc` |
| POST | `/api/msd/partition_format` | `path` (optional) | `{}` | [O] `glweb.js:9209-9215` |
| GET | `/api/msd/read` | `image` (name) | binary image stream (7-day read timeout) | [O] `msd.js:274`, `gl.ctx-server.conf:90-99` |
| POST | `/api/msd/write` | `prefix`, `image`, `remove_incomplete`; **body** = file bytes (`application/octet-stream`) | `{}` | [O] `msd.js:305`, `api/msd.pyc` |
| POST | `/api/msd/write_remote` | `prefix`, `url`, `insecure`, `timeout`, `remove_incomplete` | `{}` | [O] `msd.js:308`, `api/msd.pyc` |
| POST | `/api/msd/remove` | `image` | `{}` | [O] `msd.js:281` |
| POST | `/api/msd/reset` | none | `{}` | [O] `msd.js:377` |

### 2.6 Streamer / OCR

| Method | Path | Parameters | Response `result` | Evidence |
|---|---|---|---|---|
| GET | `/api/streamer` | none | `{features:{...}, limits:{...}, params:{...}, streamer:{...}, snapshot:{...}}` | [O] `apps/kvmd/streamer.pyc:Streamer.get_state` |
| POST | `/api/streamer/set_params` | any of `desired_fps` (0–120), `quality` (1–100), `resolution` ("WxH"), `video_format` (0/1), `h264_bitrate` (0–20000), `h264_gop` (0–240), `zero_delay` (bool), `venc_mode` (`smart`/`normal`) | `{}` | [O] `apps/kvmd/streamer.pyc` param names + `validators/kvm.pyc` ranges; `glweb.js:9130` sends `{h264_bitrate,h264_gop}` |
| POST | `/api/streamer/reset` | none | `{}` | [O] `stream.js:345`, `server.pyc` `/streamer/reset` |
| GET | `/api/streamer/snapshot` | plain: `save`, `load`, `allow_offline`; OCR: `ocr=1`, `ocr_langs`, `ocr_left`, `ocr_top`, `ocr_right`, `ocr_bottom`, plus `preview`, `preview_max_width`, `preview_max_height`, `preview_quality` | `image/jpeg` bytes, or `text/plain` OCR text | [O] `ocr.js:180-189`, `api/streamer.pyc` (`image/jpeg`, OCR keys), `glweb.js:9266` |
| GET/DELETE | `/api/streamer/ocr` | GET state, DELETE to clear | `{enabled, engine, langs:{default, available}}` | [O] `apps/kvmd/ocr.pyc:Ocr.get_state` |

### 2.7 GPIO / switch

| Method | Path | Parameters | Response `result` | Evidence |
|---|---|---|---|---|
| GET | `/api/gpio` | none | `{model:{scheme:{...}, view:{...}}, state:{<channel>:{online, state}}}` | [O] `apps/kvmd/ugpio.pyc:UserGpio.get_state` (`('model','state')`, `('scheme','view')`, `('online','state')`) |
| POST | `/api/gpio/switch` | `channel`, `state` (0/1) | `{}` | [O] `gpio.js:213` |
| POST | `/api/gpio/pulse` | `channel` | `{}` | [O] `gpio.js:231` |
| GET | `/api/switch` | none | `{model:{...ports...}, summary:{active_port,...}, beacons:{...}, usb:{...}, video:{...}, atx:{power:{},hdd:{},busy:{}}, edids:{...}, colors:{...}}` | [O] `switch.js:63-94` (client consumes exactly these keys) |
| POST | `/api/switch/set_active` | `port` | `{}` | [O] `switch.js:560` |
| POST | `/api/switch/set_active_prev` | none | `{}` | [O] `api/switch.pyc` |
| POST | `/api/switch/set_active_next` | none | `{}` | [O] `api/switch.pyc` |
| POST | `/api/switch/set_beacon` | `port` **or** `uplink`/`downlink`, `state` (bool) | `{}` | [O] `switch.js:567-579` |
| POST | `/api/switch/set_port_params` | `port`, `atx_click_power_delay`, `atx_click_power_long_delay`, `atx_click_reset_delay` | `{}` | [O] `switch.js:529`, `api/switch.pyc` |
| POST | `/api/switch/set_colors` | `{<role>: "RRGGBB"}` or `"default"` | `{}` | [O] `switch.js:129,141` |
| POST | `/api/switch/reset` | none | `{}` | [O] `api/switch.pyc` |
| POST | `/api/switch/edids/create` | `name`, `data` | `{}` | [O] `switch.js:214` |
| POST | `/api/switch/edids/change` | `id`, `name`, `data` | `{}` | [O] `api/switch.pyc` |
| POST | `/api/switch/edids/remove` | `id` | `{}` | [O] `switch.js:226` |
| POST | `/api/switch/atx/power` | `port`, `action` | `{}` | [O] `api/switch.pyc` |
| POST | `/api/switch/atx/click` | `port`, `button` | `{}` | [O] `switch.js:584` |

### 2.8 System management (GL-specific)

| Method | Path | Parameters | Response `result` | Evidence |
|---|---|---|---|---|
| GET | `/api/system/clients` | none | list of connected WS clients `{id, device_type, service, client_ip, user_agent, stream, browser}` | [O] `api/system.pyc` (all key strings) |
| DELETE | `/api/system/clients/{client_id}` | path int id | `{}` (kicks the session) | [O] `api/system.pyc` |
| GET | `/api/system/capability` | none | `{cpu_model, ...}`; reads `/proc/gl-hw-info/usb_pid` and `/proc/gl-hw-info/capability` | [O] `api/system.pyc` (`cpu_model`, both proc paths) [I] exact key names for the USB/capability values |
| GET | `/api/system/get_network_config` | none | `{service_id, interface, mac_address, ip_address, netmask, gateway, dns_servers:[], is_dhcp, state, path, default}` | [O] `api/system.pyc` |
| POST | `/api/system/set_network_config` | JSON body `{mode:"dhcp" or "static", ip_address, netmask, gateway, dns_servers:[], use_dhcp_dns}` | `{success, message}` | [O] `api/system.pyc` |
| GET | `/api/system/get_param` | none | `{absolute_mouse, msd_partition, otg_manufacturer, otg_product, otg_vendor_id, otg_product_id, otg_serial, cdrom_vendor, flash_vendor, mic_name, camera_name, default_product_id, default_vendor_id}` | [O] `api/system.pyc:__get_param_handler` |
| POST | `/api/system/set_param` | any subset of the above as query params | `{}` | [O] `api/system.pyc`, `glweb.js:9225` |
| GET | `/api/system/gui_get_param` | none | same shape | [O] `api/system.pyc` |
| POST | `/api/system/gui_set_param` | same | `{}` | [O] `api/system.pyc` |
| GET | `/api/system/otg_functions` | none | enable flags per OTG function (HID/MSD/mic/camera) | [O] `api/system.pyc` (`otg/gadget`, `kvmd-otgconf`) [I] exact key names |
| POST | `/api/system/otg_functions` | `funcs`, `timeout`, `enable`, `disable` | `{camera_ready, camera_error}` | [O] `api/system.pyc` |
| POST | `/api/system/reinit_udc` | none | `{}` | [O] `api/system.pyc` |
| GET | `/api/system/time` | none | `{time, time_zone, ...}` | [O] `api/system.pyc` |
| POST | `/api/system/time` | `time` (unix ts) or `time_zone` (minutes offset, −840..840) | `{}` | [O] `api/system.pyc` |
| GET | `/api/system/timezone/list` | `region` (optional) | `{timezones:[...]}` | [O] `api/system.pyc` [I] wrapper key |
| POST | `/api/system/timezone` | `timezone` (IANA name, e.g. `Asia/Shanghai`) | `{}` | [O] `api/system.pyc` |
| GET | `/api/system/get_config` | none | user config JSON object | [O] `api/system.pyc`, `glweb.js:10524` |
| POST | `/api/system/set_config` | JSON body object | `{}` | [O] `glweb.js:10525` |
| GET | `/api/system/get_firewall_config` | none | `{enable_v6, whitelist:{wwan0:[], wwan0_v6:[]}}` | [O] `api/system.pyc` |
| POST | `/api/system/set_firewall_config` | JSON body same shape | `{}` | [O] `glweb.js:7813` |
| GET | `/api/system/get_hostname` | none | `{hostname}` | [O] `api/system.pyc` |
| POST | `/api/system/set_hostname` | `hostname` | `{}` | [O] `glweb.js:9259` |
| GET | `/api/system/ssh_key` | none | `{ssh_key}` | [O] `api/system.pyc` [I] wrapper key |
| POST | `/api/system/ssh_key` | `ssh_key` (public key text) | `{}` | [O] `api/system.pyc` |
| GET | `/api/system/ssl_cert` | none | `{ssl_cert, ssl_key, ssl_ca, is_default}` | [O] `api/system.pyc` (`ssl_cert`,`ssl_key`,`ssl_ca`) |
| POST | `/api/system/ssl_cert` | JSON body `{ssl_cert, ssl_key, ssl_ca}`; empty body = restore default | `{}` | [O] `api/system.pyc`, `gl.ctx-server.conf:166-174` (32k body limit) |
| GET | `/api/system/ntp` | none | `{ntp_servers:[...]}` | [O] `api/system.pyc` |
| POST | `/api/system/ntp` | JSON body `{ntp_servers:[...]}` (1–10 entries) | `{}` | [O] `api/system.pyc` |

### 2.9 Upgrade / EDID / logs

| Method | Path | Parameters | Response `result` | Evidence |
|---|---|---|---|---|
| POST | `/api/upgrade/upload` | **body** = firmware file (`multipart`/raw, no timeout) | `{}` | [O] `glweb.js:9133`, `gl.ctx-server.conf:119` |
| GET | `/api/upgrade/compare` | none | firmware metadata (version, notes) | [O] `glweb.js:9142` [I] fields |
| GET | `/api/upgrade/gui_compare` | none | same via GUI daemon | [O] `api/upgrade.pyc` |
| GET | `/api/upgrade/version` | none | `{version, model}` | [O] `glweb.js:9143`, `/etc/version` |
| POST | `/api/upgrade/start` | `save_config` (bool) | `{firmware_valid, signature_valid, status}` where status ∈ `STARTED`/`FAILED` | [O] `glweb.js:7395-7397,26345-26348`, `api/upgrade.pyc` |
| GET | `/api/upgrade/status` | none | `{status, progress}` | [O] `api/upgrade.pyc` [I] |
| POST | `/api/upgrade/reboot` | none | `{}` | [O] `glweb.js:9195` |
| POST | `/api/upgrade/reset_default` | none | `{}` | [O] `glweb.js:9220` |
| POST | `/api/upgrade/download` | none (infinite timeout) | `{}` | [O] `glweb.js:9144` |
| POST | `/api/upgrade/beta/download` | none | `{}` | [O] `glweb.js:9147` |
| POST | `/api/upgrade/download_cancel` | none | `{}` | [O] `glweb.js:9141` |
| GET | `/api/upgrade/download_info` | none | `{status, progress, ...}` | [O] `glweb.js:9150` |
| POST | `/api/upgrade/edid` | JSON body EDID bytes/hex | `{}` | [O] `glweb.js:9218`, `api/upgrade.pyc` |
| GET | `/api/upgrade/get_edid` | none | EDID blob | [O] `glweb.js:9219` |
| GET | `/api/upgrade/edid_list` | none | list of EDIDs | [O] `api/upgrade.pyc` |
| GET | `/api/upgrade/log` | none | zip archive of logs (7-day read timeout, 1 MB body cap) | [O] `glweb.js:9217`, `gl.ctx-server.conf:156-165` |
| GET | `/api/log` | `seek` (seconds, ≥0), `follow` (bool) | text/event log stream | [O] `api/log.pyc`, `gl.ctx-server.conf:146` |

### 2.10 Wake-on-LAN

| Method | Path | Parameters | Response `result` | Evidence |
|---|---|---|---|---|
| POST | `/api/wol/scan` | `interface` (optional) | `{devices:[{ip, mac, name}]}` | [O] `api/wol.pyc` |
| GET | `/api/wol/list` | none | `{devices:[{name, mac, ip}]}` | [O] `api/wol.pyc`, `/etc/kvmd/user/wol_list.json` |
| POST | `/api/wol/wake` | `mac` | `{}` | [O] `glweb.js:28852-28856`, `api/wol.pyc` |
| POST | `/api/wol/add` | `name`, `mac`, `ip` | `{added}` or `{updated}` | [O] `api/wol.pyc`, `glweb.js:28858` |
| POST | `/api/wol/remove` | `mac` | `{}` | [O] `glweb.js:28861`, `api/wol.pyc` |

### 2.11 Networking (AP / repeater / modem / VPN)

| Method | Path | Parameters | Response `result` | Evidence |
|---|---|---|---|---|
| GET | `/api/ap/status` | none | hotspot status (`status`, `ssid`, ...) | [O] `glweb.js:9247`, `api/ap.pyc` |
| POST | `/api/ap/enable` | `enable`, `ssid`, `key` | `{success, error, err_code}` | [O] `glweb.js:9248`, `api/ap.pyc` |
| POST | `/api/ap/open_last_mode` | none | `{}` | [O] `glweb.js:9256` |
| POST | `/api/ap/close_all_mode` | none | `{}` | [O] `glweb.js:9257` |
| GET | `/api/repeater/get_status` | none | current uplink status | [O] `glweb.js:9241` |
| GET | `/api/repeater/get_saved_ap_list` | none | `{ap_list:[{ssid,...}]}` | [O] `glweb.js:9235`, `api/repeater.pyc` |
| POST | `/api/repeater/scan` | none (30 s timeout) | `{ap_list:[{ssid, encryption, signal}]}` | [O] `glweb.js:9232-9234` |
| POST | `/api/repeater/connect` | `ssid`, `key`, `encryption` | `{success, error, err_code}` | [O] `glweb.js:9236`, `api/repeater.pyc` |
| POST | `/api/repeater/disconnect` | none | `{}` | [O] `glweb.js:9237` |
| POST | `/api/repeater/enable` | `enable` | `{}` | [O] `glweb.js:9251` |
| POST | `/api/repeater/remove_saved_ap` | `ssid` | `{}` | [O] `glweb.js:9238-9240` |
| POST | `/api/repeater/add_preset_ap` | `ssid`, `key`, `encryption` | `{}` | [O] `api/repeater.pyc` |
| POST | `/api/repeater/del_preset_ap` | `ssid` | `{}` | [O] `api/repeater.pyc` |
| GET | `/api/repeater/get_preset_ap_list` | none | `{ap_list:[...]}` | [O] `api/repeater.pyc` |
| GET | `/api/modem/get_status` | none | modem/cellular status | [O] `api/modem.pyc` |
| POST | `/api/modem/enable` | `enable` | `{}` | [O] `api/modem.pyc` |
| POST | `/api/modem/input_pin_code` | `pin` | `{}` | [O] `glweb.js:7800-7804` |
| POST | `/api/modem/at` | `cmd` (AT command) | `{result}` | [O] `glweb.js:7809-7811` |
| GET | `/api/modem/sim_setting` | none | SIM config | [O] `glweb.js:7805` |
| POST | `/api/modem/sim_setting` | SIM config fields | `{}` | [O] `glweb.js:7806-7808` |
| GET | `/api/tailscale/status` | none | tailscale status | [O] `glweb.js:13536` |
| POST | `/api/tailscale/start` | none | `{}` | [O] `glweb.js:13537` |
| POST | `/api/tailscale/stop` | none | `{}` | [O] `glweb.js:13538` |
| GET | `/api/tailscale/login` | none | `{}` | [O] `glweb.js:13539` |
| GET | `/api/tailscale/login_status` | none | bind status | [O] `glweb.js:13540` |
| POST | `/api/tailscale/logout` | none | `{}` | [O] `glweb.js:13541` |
| POST | `/api/tailscale/login_url` | none | `{url}` | [O] `glweb.js:13542` |
| GET | `/api/tailscale/config` | none | config object | [O] `glweb.js:13543` |
| POST | `/api/tailscale/config` | config fields | `{}` | [O] `glweb.js:13544-13546` |
| GET | `/api/zerotier/status` | none | status | [O] `glweb.js:13547` |
| POST | `/api/zerotier/start` | none | `{}` | [O] `glweb.js:13548` |
| POST | `/api/zerotier/stop` | none | `{}` | [O] `glweb.js:13549` |
| POST | `/api/zerotier/set_token` | `network_id` | `{}` | [O] `glweb.js:13550-13554` |
| GET | `/api/netbird/get_info` | none | info | [O] `glweb.js:13555` |
| POST | `/api/netbird/start` | none | `{}` | [O] `glweb.js:13556` |
| POST | `/api/netbird/stop` | none | `{}` | [O] `glweb.js:13557` |
| POST | `/api/netbird/login` | none | `{}` | [O] `glweb.js:13558` |
| POST | `/api/netbird/logout` | none | `{}` | [O] `glweb.js:13559` |

### 2.12 Peripherals and misc

| Method | Path | Parameters | Response `result` | Evidence |
|---|---|---|---|---|
| GET | `/api/recorder` | none | recording state object | [O] route `/recorder` in `api/recorder.pyc` [I] exact fields |
| POST | `/api/recorder/start` | none | `{}` | [O] `recorder_video.js:121` |
| POST | `/api/recorder/stop` | none | `{}` | [O] `recorder_video.js:138` |
| POST | `/api/rndis/start` | none | `{}` | [O] `rndis.js:53` |
| POST | `/api/rndis/stop` | none | `{}` | [O] `rndis.js:53` |
| GET | `/api/rndis/status` | none | `{running: bool}` | [O] `api/rndis.pyc:get_state`, `rndis.js:38` |
| GET | `/api/fingerbot/battery` | none | `{battery}` | [O] `glweb.js:9155`, `api/fingerbot.pyc` |
| GET | `/api/fingerbot/local_version` | none | `{version}` | [O] `glweb.js:9201` |
| GET | `/api/fingerbot/exist` | none | `{exist: bool}` | [O] `api/fingerbot.pyc:get_state` |
| POST | `/api/fingerbot/click` | `press_time`, `angle_enum` | `{success, result}` | [O] `glweb.js:9151-9154`, `api/fingerbot.pyc` |
| POST | `/api/fingerbot/push` | none | `{}` | [O] `api/fingerbot.pyc` |
| POST | `/api/fingerbot/pull` | none | `{}` | [O] `api/fingerbot.pyc` |
| POST | `/api/fingerbot/upload` | **body** firmware file | `{}` | [O] `glweb.js:9202`, `gl.ctx-server.conf:128` |
| POST | `/api/fingerbot/upgrade` | none (480 s timeout) | `{}` | [O] `glweb.js:9206` |
| GET | `/api/custom_screen/status` | none | `{screen_mode, time_format, date_format, locale}` | [O] `api/custom_screen.pyc` |
| GET | `/api/custom_screen/background` | none | image bytes | [O] `glweb.js:9286` |
| POST | `/api/custom_screen/update_background` | **body** multipart `file` | `{}` | [O] `glweb.js:9287-9291`, `gl.ctx-server.conf:137` |
| POST | `/api/custom_screen/delete_background` | none | `{}` | [O] `glweb.js:9292` |
| POST | `/api/custom_screen/update_screen_mode` | `mode_str` | `{}` | [O] `glweb.js:9293-9297` |
| POST | `/api/custom_screen/update_time_format` | `format_str` | `{}` | [O] `glweb.js:9298-9302` |
| POST | `/api/custom_screen/update_date_format` | `format_str` | `{}` | [O] `glweb.js:9303-9307` |
| GET | `/api/asr` | none | ASR state | [O] `glweb.js:9308`; handler not in kvmd 1.10.3 → served by GL GUI daemon [I] |
| POST | `/api/asr/start` | none | `{}` | [O] `glweb.js:9309` |
| POST | `/api/asr/stop` | none | `{}` | [O] `glweb.js:9310` |
| GET | `/api/turn/get_turn` | none | `{uris:[...]}` (+ TURN credentials) | [O] `api/turn.pyc` (`uris`, reads `/tmp/turnserver.json`) [I] credential field names |
| GET | `/api/export/prometheus/metrics` | none | Prometheus text | [O] `api/export.pyc` |
| GET | `/api/serial/list` | none | `{info:[{path, tty_name, product, manufacturer, serial, driver}]}` | [O] `api/serial.pyc` |
| POST | `/api/serial/check` | `fd`, `baud`, `parity`, `flow`, `databits`, `stopbits` | `{info}` | [O] `api/serial.pyc` |
| WS | `/api/serial/ws` | `fd`, `baud`, ... | raw serial stream | [O] `api/serial.pyc`, `gl.ctx-server.conf:175-183` |

---

## 3. WebSocket protocol — `/api/ws`

Two independent client implementations exist in this firmware and both must be supported:

1. upstream PiKVM JS (`web/share/js/kvm/session.js`) — sends **binary** HID frames;
2. GL vendor client (`glweb.js`) — sends **JSON** events.

### 3.1 Connection and session bootstrap

* URL: `/api/ws?auth_token=<token>` (query) **[O]** `glweb.js:8206`, `session.js:74`.
* Immediately on connect the server sends **[O]** `server.pyc:KvmdServer.__ws_handler`
  (`send_event('loop', {'version': {'major': int, 'minor': int}})`):

```json
{"event_type":"loop","event":{"version":{"major":1,"minor":10}}}
```

* The server then triggers every subsystem state and broadcasts the keymap list **[O]**
  `server.pyc:__ws_handler` (`trigger_state()` loop, then `_broadcast_ws_event(EV_HID_KEYMAPS_STATE,
  hid_api.get_keymaps())`). Expect an immediate burst of `hid`, `atx`, `msd`, `streamer`, `info`,
  `hid_keymaps`, `gpio`, `switch`, … events.

### 3.2 Heartbeat

* Client → server: `{"event_type":"ping","event":{}}` every 2 s **[O]** `glweb.js:6645-6651`
  (upstream client sends binary `[0x00]` every 1 s **[O]** `session.js:185`).
* Server → client: `{"event_type":"pong","event":{}}` **[O]** `server.pyc:__ws_ping_handler`
  (binary ping is answered with the single byte `0xFF` **[O]** `__ws_bin_ping_handler`,
  `session.js:111-113`).
* The server refreshes the auth token TTL on every ping **[O]** `__refresh_token_from_ws`.

### 3.3 Server → client events (state broadcasts)

Envelope: `{"event_type": "<name>", "event": <object>}` **[O]** `htserver.pyc` (`event_type`, `event`,
`_broadcast_ws_event`).

| event_type | `event` payload | Evidence |
|---|---|---|
| `loop` | `{version:{major,minor}}` | [O] `server.pyc:__ws_handler` |
| `pong` | `{}` | [O] `server.pyc:__ws_ping_handler` |
| `info` | same object as `GET /api/info` result (§2.2.1) | [O] `server.pyc` subsystem list + `info/__init__.pyc` |
| `hid` | `{enabled, online, busy, connected, keyboard:{online, leds:{caps,scroll,num}, outputs:{available:[], active:""}}, mouse:{online, absolute, outputs:{available:[], active:""}}, jiggler:{enabled, active, interval}}` | [O] `plugins/hid/otg/__init__.pyc:Plugin.get_state`; consumed at `session.js:120` |
| `hid_keymaps` | `{keymaps:{default:"<name>", available:["<name>",...]}}` | [O] `api/hid.pyc:get_keymaps`, `session.js:121`, `paste.js:44-52` |
| `atx` | `{enabled, busy, power, leds:{power:bool, hdd:bool}}` | [O] `plugins/atx/glatx.pyc:Plugin.get_state`, `atx.js:55-70` |
| `msd` | `{enabled, online, busy, storage:{images:{...}, parts:[...], free:0}, drive:{image, cdrom, rw}, drive_partition, available_devices:[...]}`; the client also reads `event.drive.connected` and `event.online===false` | [O] `plugins/msd/otg/__init__.pyc:Plugin.get_state`, `session.js:126-133` |
| `streamer` | `{features:{...}, limits:{...}, params:{desired_fps,quality,resolution,video_format,h264_bitrate,h264_gop,zero_delay,venc_mode}, streamer:{...}, snapshot:{...}}` | [O] `apps/kvmd/streamer.pyc:Streamer.get_state`, `glweb.js:8074-8078` |
| `ocr` | `{enabled, engine, langs:{default, available}}` | [O] `apps/kvmd/ocr.pyc:Ocr.get_state` |
| `gpio` | `{model:{scheme:{...}, view:{...}}, state:{<ch>:{online,state}}}` | [O] `apps/kvmd/ugpio.pyc:UserGpio.get_state` |
| `switch` | `{model:{...}, summary:{...}, beacons:{...}, usb:{...}, video:{...}, atx:{...}, edids:{...}, colors:{...}}` | [O] `switch.js:63-94`, `apps/kvmd/switch/__init__.pyc` |
| `rndis` | `{running: bool}` | [O] `api/rndis.pyc:RndisApi.get_state` |
| `fingerbot` | `{exist: bool}` | [O] `api/fingerbot.pyc:FingerbotApi.get_state` |
| `repeater` | repeater/Wi-Fi uplink state | [O] `server.pyc` event constant; `glweb.js:8102` (`setWsApInfo`) |
| `modem` | cellular/modem state | [O] `server.pyc` event constant; `glweb.js:8105` |
| `ap` | hotspot state | [O] `server.pyc` event constant; `glweb.js:8108` |
| `turn` | TURN server config | [O] `server.pyc` event constant; `glweb.js:8099` |
| `recorder` | recorder state | [O] `server.pyc` event constant |
| `serial` | serial port state | [O] `server.pyc` event constant |
| `asr` | ASR state | [O] `glweb.js:8084` (client only) |

Exact event-name constants **[O]** `server.pyc:KvmdServer` (`__EV_*` assignments at lines 162-178):
`gpio`, `hid`, `hid_keymaps`, `atx`, `msd`, `streamer`, `ocr`, `info`, `switch`, `rndis`, `fingerbot`,
`repeater`, `modem`, `ap`, `turn`, `recorder`, `serial`; plus `loop`/`pong` and the client-only `asr`.

Unknown events are ignored by both clients; the server logs `Unknown websocket event` **[O]**
`htserver.pyc`.

### 3.4 Client → server events (JSON HID control, GL client)

Registered handlers are `@exposed_ws(event_type=...)` on `HidApi` **[O]** `api/hid.pyc:__ws_*_handler`.
Envelope is `{"event_type": "...", "event": {...}}`; the server validates `event` is a dict and
`event_type` a string **[O]** `htserver.pyc` (`Top-level event structure is not a dict`,
`event_type must be a string`, `event must be a dict`).

| event_type | `event` fields | Semantics | Evidence |
|---|---|---|---|
| `key` | `{key: "<Web code>", state: bool, finish?: bool}` | key down/up; `finish` marks end of a paste sequence | [O] `api/hid.pyc:__ws_key_handler` (`key`,`state`,`finish`), `glweb.js:8556-8573` |
| `mouse_button` | `{button: "left"|"right"|"middle"|"up"|"down", state: bool}` | button down/up | [O] `__ws_mouse_button_handler` (`button`,`state`), `glweb.js:24448-24479` |
| `mouse_move` | `{to: {x: int, y: int}}` | absolute pointer, −32768..32767 | [O] `__ws_mouse_move_handler` (`to`,`x`,`y`), `glweb.js:24429-24438` |
| `mouse_relative` | `{delta: {x: int, y: int}}` **or** `{delta: [{x,y}, ...], squash: bool}` | relative movement; list form = coalesced moves | [O] `__process_ws_delta_event` (`delta`,`x`,`y`,`squash`,`isinstance(list)`), `glweb.js:24415-24445` |
| `mouse_wheel` | `{delta: {x: int, y: int}, squash?: bool}` | scroll | [O] `__ws_mouse_wheel_handler`, `glweb.js:24489-24496` |
| `touch` | `{to: {x: int, y: int}, touching: bool}` | touchscreen | [O] `__ws_touch_handler` (`to`,`x`,`y`,`touching`) |
| `ping` | `{}` | heartbeat | [O] `server.pyc:__ws_ping_handler` |

Exact JSON examples (as produced by the vendor client) **[O]**:

```json
{"event_type":"key","event":{"key":"KeyA","state":true}}
{"event_type":"mouse_button","event":{"button":"left","state":true}}
{"event_type":"mouse_move","event":{"to":{"x":-12000,"y":8000}}}
{"event_type":"mouse_relative","event":{"delta":{"x":-4,"y":12}}}
{"event_type":"mouse_relative","event":{"delta":[{"x":-4,"y":12},{"x":-3,"y":9}],"squash":true}}
{"event_type":"mouse_wheel","event":{"delta":{"x":0,"y":-120}}}
{"event_type":"touch","event":{"to":{"x":0,"y":0},"touching":false}}
{"event_type":"ping","event":{}}
```

### 3.5 Client → server binary frames (upstream PiKVM client)

The upstream client sends raw bytes on the same socket **[O]** `session.js:193-232`; the server
dispatches on `data[0]` via `@exposed_ws(binary=True)` handlers **[O]** `api/hid.pyc:__ws_bin_*_handler`.

| Byte 0 | Frame layout | Meaning | Evidence |
|---|---|---|---|
| `0x00` | `[0]` | ping (answered with `0xFF`) | [O] `session.js:185` |
| `0x01` | `[0x01, flags, key...]`, `flags` bit0=state, bit1=finish | key event, key name ASCII | [O] `session.js:195-200`, `__ws_bin_key_handler` (`>H`, `ascii`, masks 1/2) |
| `0x02` | `[0x02, state, button...]` | mouse button, name ASCII | [O] `session.js:203-205`, `__ws_bin_mouse_button_handler` |
| `0x03` | `[0x03, x>>8, x&0xFF, y>>8, y&0xFF]` | absolute move, 16-bit BE each | [O] `session.js:208-212`, `__ws_bin_mouse_move_handler` (`>hh`) |
| `0x04` | `[0x04, squash, (dx,dy)*]` int8 pairs | relative move | [O] `session.js:215-231`, `__ws_bin_mouse_relative_handler` (`>bb`) |
| `0x05` | `[0x05, squash, (dx,dy)*]` int8 pairs | wheel | [O] `session.js:215-231`, `__ws_bin_mouse_wheel_handler` |
| `0x06` | `[0x06, touching, x>>8, x&0xFF, y>>8, y&0xFF]` | touch | [O] `__ws_bin_touch_handler` (`>hh`) [I] on the 0x06 opcode value |
| `0xFF` | `[255]` | pong (server→client) | [O] `session.js:111`, `__ws_bin_ping_handler` |

### 3.6 Other WebSocket endpoints

| Path | Purpose | Evidence |
|---|---|---|
| `/api/hid/ws` | HID relay for the WebRTC data channel (`gl-pion`); same binary framing, restricted to `allowed_exe_paths=/usr/bin/gl-pion` | [O] `server.pyc:__hid_ws_handler` (`/hid/ws`, `/usr/bin/gl-pion`) |
| `/api/media/ws` | H.264/MJPEG frame push (binary), JSON control events `start` | [O] `glweb.js:24627-24629,24718`, `stream_media.js:83-91` |
| `/api/serial/ws` | raw serial-port byte stream | [O] `api/serial.pyc`, `gl.ctx-server.conf:175` |

---

## 4. HID configuration details

### 4.1 Keymaps

`GET /api/hid/keymaps` enumerates `/usr/share/kvmd/keymaps/` **[O]** `api/hid.pyc:get_keymaps`
(`os.listdir`, `R_OK`, `S_ISREG`, sorted). Shipped keymap names (35) **[O]** directory listing:

```
ar bepo cz da de de-ch en-gb en-us en-us-altgr-intl es et fi fo fr fr-be fr-ca fr-ch
hr hu is it ja lt lv mk nl no pl pt pt-br ru sl sv th tr
```

Format: `qemu-keymap` output (`# model: pc105`, `# layout: us`, `include <...>`, `keycode`/`keysym`
lines) **[O]** `head /usr/share/kvmd/keymaps/en-us`. `hid/print` accepts `keymap=<name>`; unknown names
fall back to the default **[I]** (`__ensure_symmap` in `api/hid.pyc`).

### 4.2 Mouse modes

* `mouse_output` = `usb` → absolute; `usb_rel` → relative; also `usb_win98`, `usb_hybrid`,
  `usb_touch`, `ps2`, `disabled` **[O]** `validators/hid.pyc:valid_hid_mouse_output`.
* The vendor UI maps its ABSOLUTE/RELATIVE toggle exactly to `usb`/`usb_rel`
  **[O]** `glweb.js:27365-27367`.
* The current mode is reported in the `hid` state as `mouse.absolute` (bool) and
  `mouse.outputs.{available,active}` **[O]** `plugins/hid/otg/__init__.pyc:Plugin.get_state`,
  `mouse.js:93`.

### 4.3 ATX parameter forms

* `POST /api/atx/click` with `button` ∈ `power` (short press, ~0.5 s), `power_long` (~6.5 s),
  `reset` **[O]** `validators/kvm.pyc:valid_atx_button`, `glweb.js:6689-6698`.
* `POST /api/atx/power` with `action` ∈ `on`, `off`, `off_hard`, `reset_hard` and optional `wait`
  (block until the operation finishes) **[O]** `validators/kvm.pyc:valid_atx_power_action`,
  `api/atx.pyc` (`action`,`wait`).
* Both return 409 while another ATX operation is in progress **[O]** `plugins/atx/__init__.pyc`
  (`AtxIsBusyError`, "Performing another ATX operation"), `atx.js:98-100`.
* Per-port variants for the switch model: `POST /api/switch/atx/click` `{port, button}` and
  `POST /api/switch/atx/power` `{port, action}` **[O]** `api/switch.pyc`, `switch.js:584`.

---

## 5. Minimum viable native client sequence

1. `GET /api/init/is_inited` → if `is_inited` false: `POST /api/init/init?password=...`.
2. `POST /api/auth/login` (form body `user=admin&passwd=...&expire=0`) → store `result.token`
   (or handle `two_step_required`).
3. `GET /api/auth/check` to confirm; then open `wss://<host>/api/ws?auth_token=<token>`.
4. Wait for `loop`, then the `hid`/`atx`/`msd`/`streamer`/`info`/`hid_keymaps` state events.
5. Send HID input as JSON `key`/`mouse_*` events (§3.4) or binary frames (§3.5).
6. Use `POST /api/atx/click`, `POST /api/msd/set_params` + `set_connected`, `GET /api/streamer/snapshot`
   for the rest.
7. Ping every ≤2 s or the token expires and the socket is closed.

---

## 6. Tooling used to produce this document

* `docs/tools/dump_pyc.py` — dumps every string constant of a Python 3.12 `.pyc` (used to recover
  route strings, parameter names and response keys from kvmd bytecode).
* `docs/tools/dis_pyc.py` — full `dis` disassembly of named functions (used to recover exact
  `BUILD_CONST_KEY_MAP` key sets for state payloads).
