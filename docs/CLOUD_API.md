# GL.iNet GLKVM Desktop Cloud API — Reference (v1.6.0)

Source of truth: unpacked `app.asar` from `gl-kvm-1.6.0-mac.dmg`.
Files cited (beautified copies under `/data/glkvm/pretty/`):

| Alias | Original file |
|---|---|
| `usegoogle.js` | `mac-asar/out/renderer/assets/useGoogle-CRMa5X_f.js` (cloud API client, auth, device store) |
| `usedeviceimages.js` | `mac-asar/out/renderer/assets/useDeviceImages-L-FHtcsJ.js` (device API calls) |
| `iconfont.js` | `mac-asar/out/renderer/assets/iconfont-Bjo3Y9Rm.js` (shared chunk: HttpService, enums, storage) |
| `remote.js` | `mac-asar/out/renderer/assets/remote-yZG4sGWu.js` (relay iframe + postMessage bridge) |
| `main.js` | `mac-asar/out/main/index.js` (Electron main process: windows, cookies, headers) |

Every claim is tagged **[observed]** (literal code) or **[inferred]** (deduced, not literally proven).

---

## 1. Base URLs / environments

**[observed]** `iconfont.js:83136-83146`:

```js
const EnvList = ["test","release","dev","releaseCN","pre","ustaging"];
const EnvUrlMap = new Map([
  ["dev", "https://aw-kvm-dev.gl-inet.cn"],
  ["test", "https://aw-mobile-kvm-test.gl-inet.cn"],
  ["release", "https://m-kvm-api.astrowarp.net"],
  ["ustaging", "https://api.ustaging-kvm.com"],
  ["releaseCN", "https://m-kvm-api.astrowarp.cn"],
  ["pre", "https://m-kvm-api.vixmini.co"]
]);
```

**[observed]** `main.js:69391-69400` has the same map (minus `ustaging`) for the main process; default build env is `release` (`main.js:69380`, `let env = "release"`).

| env | base URL |
|---|---|
| release (default, global) | `https://m-kvm-api.astrowarp.net` |
| releaseCN (China) | `https://m-kvm-api.astrowarp.cn` |
| pre | `https://m-kvm-api.vixmini.co` |
| dev | `https://aw-kvm-dev.gl-inet.cn` |
| test | `https://aw-mobile-kvm-test.gl-inet.cn` |
| ustaging | `https://api.ustaging-kvm.com` |

API path prefixes used against these hosts **[observed]**: `/cloud-basic/cloud/v2` (`usegoogle.js:24877`), `/cloud-api/cloud` (`usegoogle.js:25083`), `/sdwan` (`usedeviceimages.js:15`), `/sdwan/m-kvm` (`usedeviceimages.js:13`, `usegoogle.js:25738`).

WebSocket (status/notification push) **[observed]** `usegoogle.js:25215-25279`: `wss://<api-host>/ws/websocket/kvm/<userId>/<token>`, heartbeat JSON `{"type":"gl-hb"}` / `gl-hb-ack`.

App OAuth callback hosts **[observed]** `iconfont.js:83147-83156`: release `https://api.glkvm.com`, CN `https://api.glkvm.cn`; Apple callback path `/cloud-basic/cloud/v2/oauth/apple/callback?fromApple=true&path=<path>&type=kvmDesktop` (`usegoogle.js:53361`).

---

## 2. Transport conventions

**[observed]** `iconfont.js:83793-83823` (`HttpService`):

```js
class HttpService {
  static get baseUrl() { return EnvUrlMap.get(env); }
  get axiosConfig() { return { timeout: 30e3, headers: { "Content-Type": "application/json;charset=utf-8" } }; }
  async axiosRequestInterceptor(config) {
    if (typeof config.data === "string") config.headers["Content-Type"] = "text/plain;charset=utf-8";
    const token2 = getToken();
    if (token2) config.headers["token"] = token2;
    config.url = this.basePath + config.url;
    config.baseURL = HttpService.baseUrl;
    ...
  }
```

- Auth header: `token: <user token>` — **[observed]**.
- Response envelope: JSON `{ code, info, msg }`; success is `code === SUCCESS` (0) — **[observed]** `iconfont.js:83824-83857`, callers read `res.info`.
- Token storage: `localStorage["TOKEN"]` via `Storage` wrapper (`StorageKey.Token = "TOKEN"`, `iconfont.js:80556`), `getToken()` at `iconfont.js:83789-83792`. Remembered login credentials are stored as `localStorage["LOGIN_DATA"] = {name, password: AES(password)}` with AES key `"GLKVM_GOOD_2025"` (`usegoogle.js:32729-32734`) — **not** the API token.
- Session token invalidation codes trigger logout: `INVALID_TOKEN` (10000002), `ACCOUNT_LOGIN_ELSEWHERE` — **[observed]** `iconfont.js:83843-83848`.
- Native windows also send an `app-info` header and a UA suffix **[observed]** `main.js:68741`, `68808-68815`:
  - `app-info: version=mac-<appVersion>;platform=<platform>-<arch>-<osVersion>`
  - remote/device window UA gets ` MacDesktopApp` (macOS) / ` WinDesktopApp` (Windows) appended (`main.js:69102`, `69164-69166`). **[inferred]** the relay/device web UI may key behavior off this UA token.

---

## 3. Authentication flow

### 3.1 Password encryption (RSA)

**[observed]** `usegoogle.js:37320-37325`:

```js
const publicKey = "MFwwDQYJKoZIhvcNAQEBBQADSwAwSAJBAItoR8lrBZ/ZaJZ3XvvgP8I31ImaTwbEPzPElmIZAasWoAzw3InqMVyeL7rTlFS3TFz3HMKBnrFlr463Bu19Tz0CAwEAAQ==";
const RSAEncrypt = (value) => {
  const encryptor = new JSEncrypt();
  encryptor.setPublicKey(publicKey);
  return encryptor.encrypt(value) || "";
};
```

- The key is a **hard-coded, 512-bit RSA public key (SubjectPublicKeyInfo DER, base64)** shipped in the bundle — it is not fetched from the server. `JSEncrypt.encrypt` uses PKCS#1 v1.5 padding and returns base64 (`usegoogle.js:37240-37245`). **[observed]**
- Because it is 512-bit, plaintext must be < 53 bytes; a 10–32 char password fits (`usegoogle.js:39874-39881`). **[inferred]**
- Used for: login password (`43421`), register/repassword (`37523-37524`, `42889-42890`), OAuth-bind password (`39888`), change-password fields (`49524-49526`, `49646-49647`). **[observed]**

### 3.2 Login request

**[observed]** `usegoogle.js:43408-43424`:

```js
const formData = reactive({ name: "", password: "", loginType: "kvmDesktop", deviceId: "" });
...
const data = { ...formData };
data.password = RSAEncrypt(data.password);
const res = await basicApi.login(data);
loginSuccess.value = true;
setToken(res.info);
```

and `usegoogle.js:24880-24887`:

```js
login(data) {
  return basicHttp.post("/auth/login", data, {
    formData: true,
    headers: { "Content-Type": "multipart/form-data" }
  });
},
```

Request:

```
POST https://<env-host>/cloud-basic/cloud/v2/auth/login
Content-Type: multipart/form-data
fields:
  name            string   account email/username (field literally named "name")
  password        string   base64 RSA-PKCS#1v1.5(password, embedded 512-bit key)
  loginType       string   "kvmDesktop"          // fixed
  deviceId        string   stable machine id (machineIdSync(), main.js:68234-68236)
```

`deviceId` is filled before submit from `window.utils.getDeviceId()` = `machineIdSync()` (`usegoogle.js:43516-43525`, `main.js:68234`). **[observed]**

Response on success: `{ code: 0, info: "<user token>", msg: ... }` — the token is `res.info` and is immediately persisted to `localStorage["TOKEN"]` (`setToken`, `usegoogle.js:43426`). **[observed]** (`info` is a bare string because `setToken(res.info)` is used directly as the token.)

### 3.3 Two-factor (2FA) branch

**[observed]** `usegoogle.js:43446-43479`:

```js
const { code, info, msg } = error.data;
if (code === RequestErrorCodeEnum.USER_TWO_FAC_AUTH) {   // -2010
  const token = info;                                    // temporary 2FA token
  const msgData = JSON.parse(msg);                       // { username, email }
  ...
  router2.push({ name: "check2FA", query: { token, email, username } });
}
```

So a 2FA-enabled account gets HTTP-level error payload `code: -2010`, `info: <pending token>`, `msg: "<json string {username,email}>"` — **[observed]** (`iconfont.js:83361` for the enum value).

Second step **[observed]** `usegoogle.js:32767-32807` + `24921-24923`:

```js
const formData = reactive({
  token: "", code: "",
  deviceInfo: { name: "" },        // deviceInfo.name = os.hostname() (main.js:68230)
  email: "", phone: "", flag: true, loginDevice: "app"
});
...
const res = await basicApi.check2FA(data);   // POST /cloud-basic/cloud/v2/user/check
setToken(res.info);                          // final user token
```

```
POST /cloud-basic/cloud/v2/user/check
{ token: <pending token>, code: "<6-digit>", deviceInfo: { name: "<hostname>" },
  email: "<email>", phone: "", flag: true, loginDevice: "app" }
→ { code: 0, info: "<user token>" }
```

**[observed]** code must match `/^\d{6}$/` (`usegoogle.js:32788-32791`). Note `loginDevice` here is `"app"`, while the primary login uses `loginType: "kvmDesktop"`.

### 3.4 Token usage / post-login

After token acquisition the app calls `GET /cloud-basic/cloud/v2/user` (`basicApi.getUserInfo`, `usegoogle.js:24912-24915`) and stores `res.info` as the user object; then opens the WS. Fields consumed from `/user` **[observed]**: `id`, `username`, `email`, `hasPwd`, `authService[] { identityType, identifierKey }` (`usegoogle.js:41517-41532`, `49825-49871`, `53176-53183`).

Other auth endpoints **[observed]** (`usegoogle.js:24879-24965`):
`/auth/registerAndLogin`, `/user/auth/send` (email code), `/user/password/reset`, `/user/isAuthorize`, `/oauth/login`, `/oauth/bind`, `/oauth/activeBind`, `/oauth/unbind`, `/user/checkPassword`, `/user/resetPassword`, `/auth/desktop/login-code` (body `{params:{targetLoginDeviceType:"kvmWeb",deviceId,singleId}}` → `res.info.code`).

`singleId` = MD5 of the FingerprintJS component hash (`iconfont.js:52960-52988`), i.e. a browser/device fingerprint id; `loginDeviceType: "kvmDesktop"` identifies the desktop client for OAuth binds (`usegoogle.js:39888-39900`, `53503-53512`). `deviceId` in those OAuth calls is the *fingerprint* id (`Nr(email)`), not the machine id — both variants appear in the code. **[observed]**

`/auth/authentication` (password re-verify, `usegoogle.js:25097-25103`) posts `{...config, deviceId: machineIdSync()}` to `/cloud-api/cloud/auth/authentication`. `/auth/checkSecurity` (2FA verify, `25105-25112`) posts `{code,token,phone,email}` to `/cloud-api/cloud/auth/checkSecurity`. `/user/security` GET/PUT under `/cloud-api/cloud`. **[observed]**

---

## 4. Device list

**[observed]** `usedeviceimages.js:13-14, 47-51`:

```js
const devicePath = "/sdwan/m-kvm";
const deviceHttp = new HttpService(devicePath).instance;
...
getDeviceListApi(params) {
  return deviceHttp.get("/v4/device", { params });
},
```

**[observed]** `usegoogle.js:25530-25539` builds the query:

```js
const query = { searchText: state.searchText?.replaceAll(":", "").toLowerCase(), sort: state.filters.order };
if (state.status && state.status !== DeviceStatus.ALL) query.status = state.status;
```

`sort` values are `"<field>:<asc|desc>"` with fields `deviceName`, `latestAccessTime`, `deviceBindTime`; default `deviceBindTime:desc` (`usedeviceimages.js:261-268`). `status` values: `"001"` online, `"002"` offline, `"003"` invalid (`usedeviceimages.js:207-210`). **[observed]**

```
GET /sdwan/m-kvm/v4/device?searchText=<s>&sort=deviceBindTime:desc[&status=001]
token: <user token>
→ { code: 0, info: [ <device>, ... ], msg }
```

Response device object fields used by the UI **[observed]** (card/table/detail renderers `usegoogle.js:44934-45173`, `45391-45420`, `25674-25701`, `48010-48065`):

| field | type | meaning / where used |
|---|---|---|
| `id` | string | device id; used as `device.id`, React key, token store key, remote channel key |
| `mac` | string | MAC address (formatted via `ga()`), used in `/device/access` |
| `deviceName` | string | display name (renamable) |
| `model` | string | `rm1`, `rm1v2`, `rm1pe`, `rm10`, `rm10rc` (`iconfont.js:83270-83274`) |
| `version` | string | firmware version (gates remote control: `checkRemoteControlEnabled`) |
| `displayStatus` | string | `001` online / `002` offline / `003` invalid |
| `deviceIp` | string | LAN IP shown as "local IP" (only when online) |
| `ddns` | string | device cloud id shown as "deviceID" in detail view |
| `bindStatus` | — | binding state |
| `invalidType` | enum | `share` / other, when `displayStatus=003` |
| `shared` | bool | device shared to me |
| `sharerName` | string | owner name when shared |
| `latestAccessTime`, `deviceBindTime` | time | sort keys |

Other device endpoints under `/sdwan/m-kvm` **[observed]** (`usedeviceimages.js:16-174`): `/list`, `/v2/device/{id}`, `/device/update`, `/device/unbind`, `/device/discovery`, `/device/bind-status`, `/device/dynamic-code/bind-status`, `/device/bind-check`, `/device/bind`, `/device/bind-from-device`, `/device/dynamic-code/bind`, `/device-share/*`, `/device/{id}/delete-invalid`, `/restart`; `/sdwan/product/image?model=` for device artwork.

---

## 5. Remote access URL issuance

### 5.1 `/device/access`

**[observed]** `usedeviceimages.js:108-116`:

```js
getDeviceRemoteUrlApi(data) {
  return deviceHttp.get("/device/access", { params: { mac: data.mac, ddns: data.ddns } });
},
```

**[observed]** caller `usegoogle.js:25668-25702`:

```js
const res = await deviceApi.getDeviceRemoteUrlApi({ mac: device.mac });   // ddns omitted
...
window.utils.openRemoteWindow({
  channelIp: res.info.url,
  accessMode: DeviceAccessMode.REMOTE, ...
});
```

```
GET /sdwan/m-kvm/device/access?mac=<mac>[&ddns=<ddns>]
token: <user token>
→ { code: 0, info: { url: "https://<deviceKey>.<relay-domain>/..." }, msg }
```

Only `mac` is sent in the normal flow (ddns optional/undefined and dropped by axios). The relay URL is `info.url`. **[observed]** Other `info` fields are not read by the client — **[inferred]** they may exist (e.g. expiry) but are unused.

### 5.2 `/device/access-base-url`

**[observed]** `usedeviceimages.js:117-122`:

```js
getDeviceRemoteBaseUrlApi(params) {
  return deviceHttp.get("/device/access-base-url", { params });
},
```

It is **defined but never called** anywhere in the v1.6.0 bundles (grep finds only the definition). **[observed]** Its purpose — returning the relay base URL without allocating a per-device channel — and response `{ info: { url | baseUrl } }` are **[inferred]**.

### 5.3 How the relay URL is used

**[observed]** `remote.js:3070-3109`:

```js
let channelIp = props.channelUrl?.split("https://")[1];
const remoteUrl = computed(() => "https://" + state.channelIp);
...
const remoteOrigin = computed(() => remoteUrl.value.split("/connect")[0]);
const initCookie = () => {
  const params = {
    name: "auth_token",
    domain: remoteOrigin.value.split("//")[1],
    url: remoteUrl.value,
    value: remoteToken,          // device token (see 5.4)
    sameSite: "no_restriction",
    secure: true
  };
  window.utils.setCookie(params);
};
```

and `main.js:60-62` → `session.defaultSession.cookies.set(params)`.

**[observed]** iframe embedding `remote.js:3359-3371`:

```html
<iframe :src="remoteUrl" sandbox="allow-scripts allow-same-origin allow-pointer-lock"
        allow="camera; microphone; display-capture; cookies">
```

So the desktop app:
1. Requests `info.url` (a per-device relay URL on host `https://<deviceKey>.<relay-domain>/connect...`).
2. Sets cookie `auth_token=<device token>; domain=<relay host>; secure; SameSite=None` in the Electron session.
3. Loads that URL in an `<iframe>` inside its own `remote` window (the outer window is `view/remote/index.html`, params passed by IPC `openRemotePage`, not query string — `main.js:69268-69271`).
4. The relay host's **first DNS label is the device key**: `getDeviceKeyFromRemoteUrl(url) => url.split(".")[0]?.split("//")[1]` (`remote.js:2696-2702`), e.g. `https://rm1-abc123.relay.example/connect` → `rm1-abc123`.
5. Certificate errors are ignored for the remote window (`main.js:69167-69169`), and 401/403/404 HTML responses are surfaced as `remoteAccessDenied` with `statusCode` (`main.js:69184-69230`, `remote.js:3296-3317`: 403 → SESSION_TERMINATED, 401/404 → FAILED).

### 5.4 Where the device token comes from

**[observed]** `remote.js:3225-3231`:

```js
case WebviewMsgType.LOGIN_SUCCESS:
  saveRemoteToken(data.payload?.token);   // payload.token
  iframeHandler.sendIsPcClient();
```

`saveRemoteToken` writes into `ElectronStoreKeys.DEVICE_TOKENS` (`remote.js:3047-3069`, `3182-3187`) keyed by `deviceId`. So the device token is delivered **by the device web UI** in a `login_success` postMessage event; the app stores it and reuses it for subsequent connections (`token` computed getter). The webterm window reuses the same cookie (`remote.js:3209-3213`, `main.js:69340-69360`).

---

## 6. Shell ↔ device web UI postMessage bridge

**[observed]** enum `iconfont.js:83229-83249`:

```js
var WebviewMsgType = (WebviewMsgType2) => {
  WebviewMsgType2["HDMI_CHANGE"] = "hdmi_change";
  WebviewMsgType2["CONNECTION_CHANGE"] = "connection_change";
  WebviewMsgType2["LOAD_COMPLETE"] = "load_complete";
  WebviewMsgType2["FULLSCREEN"] = "fullscreen";
  WebviewMsgType2["LOGIN_SUCCESS"] = "login_success";
  WebviewMsgType2["OPEN_WEBTERM"] = "open_webterm";
  WebviewMsgType2["UPLOAD_FILE"] = "upload_file";
  WebviewMsgType2["DOWNLOAD_FILE"] = "download_file";
  WebviewMsgType2["OPEN_WINDOW_URL"] = "open_window_url";
  WebviewMsgType2["CANCEL_UPLOAD"] = "cancel_upload";
  WebviewMsgType2["MOUNTED"] = "mounted";
  WebviewMsgType2["DEVICE_KEY_ACCEPTED"] = "device_key_accepted";
  WebviewMsgType2["SCREENSHOT"] = "screenshot";
  WebviewMsgType2["IS_PC_CLIENT"] = "is_pc_client";
  WebviewMsgType2["SET_CLIENT_SETTING"] = "set_client_setting";
  WebviewMsgType2["REMOTE_KEYBOARD_EVENT"] = "remote_keyboard_event";
  WebviewMsgType2["SYNC_DEVICE_INFO"] = "sync_device_info";
  WebviewMsgType2["MOUSE_UP"] = "mouse_up";
  return WebviewMsgType2;
};
```

Envelope **[observed]** `remote.js:2734-2739`:

```js
sendMsg(action, payload) {
  this.sendMsgToIframe({ action, payload, deviceKey: this.deviceKey });
}
// wire format: JSON.stringify({action, payload, deviceKey}) via postMessage(..., "*")
```

Inbound messages are accepted only if `parsedData.deviceKey === this.deviceKey` (or the origin's first label matches) — `remote.js:2741-2763`. `deviceKey` is the first label of the relay host (or the device id in local mode, `remote.js:3082-3087`). Handshake: shell repeatedly posts `is_pc_client` every 200 ms until the device answers `device_key_accepted` (`remote.js:2707-2761`).

| action | direction | payload | code |
|---|---|---|---|
| `is_pc_client` | shell → device | `"V1.6.0 release1"` (app version string) | `remote.js:2711-2713` |
| `device_key_accepted` | device → shell | none; marks handshake done (`loadFinished=true`) | `remote.js:2758-2761` |
| `login_success` | device → shell | `{ token: "<device token>" }` → stored, then shell sends `is_pc_client` | `remote.js:3225-3231` |
| `mounted` | device → shell | none; triggers CONNECTED, then shell sends `set_client_setting` | `remote.js:3243-3250` |
| `set_client_setting` | shell → device | `{ language, theme }` (from Electron store) | `remote.js:3199-3204` |
| `screenshot` | device → shell | base64 image string; cached per deviceId | `remote.js:3251-3257` |
| `sync_device_info` | device → shell | device info object; only applied in LOCAL mode | `remote.js:3258-3268` |
| `remote_keyboard_event` | shell → device | `{ key: <KeyboardEvent.code>, state: <bool keydown> }` | `remote.js:3319-3332` |
| `mouse_up` | shell → device | none; sent on document `mouseup` | `remote.js:3283-3285` |
| `fullscreen` | both | device→shell `true/false` (request/exit); shell→device `false` on exit | `remote.js:3130-3149`, `3218-3224` |
| `open_webterm` | device → shell | none; shell opens `<remoteOrigin>/webterm/` window | `remote.js:3208-3217` |
| `download_file` | device → shell | `{ url: "<relative path>" }`; shell downloads `remoteOrigin + url` | `remote.js:3240-3242` |
| `open_window_url` | device → shell | URL string; forwarded to main as `OPEN_SUBSCRIPTION_URL` | `remote.js:3232-3239` |
| `hdmi_change`, `connection_change`, `load_complete`, `upload_file`, `cancel_upload` | — | declared in enum; no handler in this bundle's switch | `remote.js:3205-3269` |

Notes:
- `mouse_move` / `mouse_down` are **not** in this build's enum; only `mouse_up` exists. **[observed]** Mouse motion/buttons are handled inside the device web UI itself; the shell only forwards keyboard events and a global mouse-up (to release stuck drags). **[inferred]**
- There is no `mouse_down`/`mouse_move` postMessage in v1.6.0 — a native client should replicate `remote_keyboard_event` + `mouse_up` and let the embedded UI handle pointer input.

---

## 7. Minimal native-client recipe ("log in and connect remotely")

1. `POST https://m-kvm-api.astrowarp.net/cloud-basic/cloud/v2/auth/login` (multipart) with `name`, `password` = base64(RSA-PKCS#1v1.5(password, embedded key)), `loginType=kvmDesktop`, `deviceId=<machine id>`.
2. If `code == -2010`: read `info` (pending token) and `JSON.parse(msg)` for `{username,email}`; `POST /cloud-basic/cloud/v2/user/check` with `{token,code,deviceInfo:{name},email,phone:"",flag:true,loginDevice:"app"}` → `info` is the real token.
3. Store token; send it as `token:` header on every subsequent call. Optionally `GET /cloud-basic/cloud/v2/user` to confirm.
4. `GET /sdwan/m-kvm/v4/device?sort=deviceBindTime:desc` → array of devices; pick `displayStatus=="001"`.
5. `GET /sdwan/m-kvm/device/access?mac=<mac>` → `info.url` = relay URL `https://<deviceKey>.<relay-domain>/connect...`.
6. Open that URL in a webview with cookie `auth_token` initially empty; the device UI answers `login_success {token}`; then set cookie `auth_token=<token>` for the relay host (Secure, SameSite=None) and reload/continue. Complete the `is_pc_client` → `device_key_accepted` handshake with `deviceKey` = first DNS label of the relay host, then send `set_client_setting` after `mounted`.
7. Optional: `wss://<api-host>/ws/websocket/kvm/<userId>/<token>` for `device.statusUpdate`, `deviceShare.inviteInfo`, notices.

Caveats **[inferred]**: the 512-bit RSA key is fixed in the app, so a native client must embed the same base64 DER key; multipart field order/encoding follows standard form-data; `code`/`msg` error strings are server-localized.
