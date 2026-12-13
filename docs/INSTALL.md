# Install and run

## Requirements

Runtime: GTK 3, Mesa (EGL/OpenGL for the Impeller rasterizer) and `libpulse0`
(linked by libwebrtc for audio; present on any desktop install).

- Linux x86_64 with GTK 3 (any current desktop distribution)
- For building: Flutter 3.50+ with Linux desktop support, clang, cmake,
  ninja, pkg-config, libgtk-3-dev, and libpulse-dev (needed for microphone
  publishing; remote audio playback works with the runtime `libpulse0`)

## Run from a release tarball

```bash
tar xzf glkvm-<version>-linux-x86_64.tar.gz
cd glkvm-<version>-linux-x86_64
./install.sh                 # installs under ~/.local, no root
glkvm
```

On Debian/Ubuntu the same release also ships a package that installs under
`/opt/glkvm` with a desktop entry and `/usr/bin/glkvm`:

```bash
sudo apt install ./glkvm-<version>-linux-x86_64.deb

```

`install.sh` honours `PREFIX` if you prefer another location. The desktop entry
and icon are installed alongside the binary so GLKVM shows up in the application
menu.

## Run from source

```bash
cd apps/glkvm
flutter pub get
flutter build linux --release
./build/linux/x64/release/bundle/glkvm
```

## After connecting

The session opens in a tab; the + button above the tab strip opens another
device, and each tab keeps its own controller. The wrench menu holds send-keys
chords, macros (with JSON export/import), the type-text panel and target
keyboard layout, the mouse jiggler, OCR, device settings, frame recording,
stream scaling and the fps/bitrate/RTT overlay, and a panic action that releases
every held key. Ctrl+Alt+Shift+R releases all held keys globally. Virtual media
supports browsing local files, upload progress with cancel, downloads and
remote URLs, and recorded frames can be replayed from the tools menu. The
appearance button on the connect screen switches between dark, light and
follow-system themes.

## Finding a device

Press **Scan network** on the connect screen. The client browses mDNS for the
device's Bonjour hostname and probes the local `/24` on port 443, listing only
endpoints that answer the kvmd API. Pick a device to prefill the address field.

From a shell (useful when the UI is not available):

```bash
cd apps/glkvm
dart run tool/discover.dart                        # mDNS + local /24
dart run tool/discover.dart --subnet 192.168.8.0/24
```

If your device is reachable on a non-standard port or behind a proxy that
terminates TLS, set `GLKVM_SCAN_PORT=<port>` (and `GLKVM_SCAN_HTTP=1` for plain
HTTP) before starting the client; discovery will probe that port and scheme.
`GLKVM_SCAN_SUBNETS=10.0.0.0/24,192.168.8.0/24` replaces the automatic local
subnet list, which is useful when the client runs on a different network segment.

The scan takes roughly 15 seconds for 254 addresses. If your device is on another
subnet or behind a port forward, type its address instead. Details in
`docs/DISCOVERY.md`.

## Connecting

1. Enter the device address. A bare host (`192.168.1.50`) is treated as HTTPS,
   which is what the device serves; prefix with `http://` if the device runs
   plain HTTP behind a proxy.
2. Enter the kvmd user and password. The password is used once and never
   written to disk; only the address and user are persisted in
   `~/.config/glkvm-linux/settings.json`.
3. Click **Connect**. The session opens with the stream, input capture, power
   controls, screenshot capture and a diagnostics log. The connect screen,
   discovery page, session toolbar and tools menu are shown in the README; the
   screenshots come from the release build.

For remote access, use **Sign in with GL account**, pick a bound device and
enter that device's kvmd password when prompted.

## 2FA devices

If the device has 2FA enabled, enter the six-digit code in the "2FA code
(optional)" field; the client appends it to the password exactly as the vendor
web UI does.

## Unattended start

```bash
GLKVM_AUTOCONNECT='admin:secret@192.168.1.50:443' glkvm
```

The value is `user:password@host[:port]`; an explicit scheme
(`https://host:8443`) is also accepted. With it set, the client skips the
connect page and opens the session immediately. Passwords containing `:` work
(the first `:` separates user from password).

## Hardware-free demo

```bash
cd apps/glkvm
dart run tool/fake_device.dart --port 8090
```

Then connect the app to `http://127.0.0.1:8090` with user `admin`, password
`secret`. The fake device implements auth, `/api/info`, `/api/ws` and the Janus
handshake; it sends no RTP, so the video area stays black while every client
code path runs.

## Troubleshooting

- **Certificate errors**: devices use a self-signed certificate; the client
  accepts it and does not verify the chain (see `SECURITY.md`).
- **`HID: ws` in the status bar**: the WebRTC data channel did not open, so
  input goes over the `/api/ws` JSON path. Input still works; the datachannel is
  faster and lower latency.
- **No video**: check the HDMI source state in `/api/info` (status bar shows
  `no signal`), and try the other codec from the toolbar.
