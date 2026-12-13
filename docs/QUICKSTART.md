# Quick start

Two audiences: people who want to run the client, and developers who want to
build and change it.

## What it looks like

![discovery](discovery.png)

Discovery confirms each candidate against the kvmd API before listing it.

![session tools](session-tools.png)

The wrench menu holds send-keys chords, macros, the type-text panel, the mouse
jiggler, keyboard options, frame recording and session info.

## Users: run the client

You need Linux x86_64 with GTK 3, Mesa and `libpulse0` (install
`libgtk-3-0 libpulse0 mesa-utils` on Debian/Ubuntu; most desktops already have
them).

1. Download `glkvm-<version>-linux-x86_64.tar.gz` from the
   [releases page](https://github.com/palindsay/glkvm-linux/releases).
2. Unpack and install per user (no root):

   ```bash
   tar xzf glkvm-1.5.0-linux-x86_64.tar.gz
   cd glkvm-1.5.0-linux-x86_64
   ./install.sh
   ```

   Debian/Ubuntu users can install the `.deb` instead:
   `sudo apt install ./glkvm-1.5.0-linux-x86_64.deb`.

3. Start it: `glkvm` (or the desktop entry "GLKVM").

Then:

- **Find the device**: press **Scan network**. The client browses mDNS and scans
  the local `/24` for endpoints that answer the kvmd API. Pick the device to
  prefill its address, or type an address such as `192.168.8.50` manually.
- **Sign in**: user `admin` (or `root`) and the device's web password. If the
  device uses TOTP, put the six-digit code in the 2FA field; it is appended to
  the password the way kvmd expects.
- **Control the machine**: the toolbar has power, reset, H.264/H.265, keyframe
  refresh, screenshot, immersive mode, audio mute, absolute/relative mouse and
  virtual media. Power off and reset ask for confirmation.
- **Keyboard tools**: the wrench menu sends common chords (`Ctrl+Alt+Del`,
  `Ctrl+Alt+F2`, ...), runs saved macros, types a pasted block of text on the
  target, starts the mouse jiggler and shows session info. Macros are stored in
  `~/.config/glkvm-linux/settings.json` next to the host and user name.
- **Hide the toolbar**: the chevron on the left collapses it; the arrow at the
  top brings it back.
- **Recover a dropped session**: it reconnects on its own up to three times. If
  it gives up, use Reconnect.
- **Keyboard quirks**: the wrench menu has bad-link mode (no stuck keys on a
  lossy link) and Ctrl/Command swapping for macOS targets.
- **Microphone**: the mic button publishes your local audio when the device
  supports it.
- **Upload an image**: in Virtual media, type the local path of an ISO/IMG and
  press Upload.
- **Record frames**: the wrench menu captures one JPEG every five seconds into
  `~/glkvm-recordings/`.
- **OCR**: Recognize text reads the current frame (optionally a crop) and copies
  the result to your clipboard.
- **Layouts**: Keyboard options selects the target layout used for typed text.
- **More machines**: the + button above the session opens another tab; close a
  tab with its x.
- **Scaling and HUD**: the wrench menu switches fit/fill/1:1 and toggles the
  fps/bitrate/RTT overlay.
- **Virtual media**: browse local files, upload with progress (cancel works
  mid-transfer), download stored images, or attach a remote URL.
- **Appearance**: the brightness button on the connect screen switches dark,
  light and follow-system themes.
- **Play recordings**: the wrench menu replays recorded frame sets with a
  scrubber.
- **Panic from anywhere**: Ctrl+Alt+Shift+R releases every held key even when
  the remote canvas does not have focus.

Settings, macros, keyboard preferences, recent hosts and the theme live in
`~/.config/glkvm-linux/settings.json`; the password is never stored.

## Developers: build from source

Prerequisites: Flutter 3.50.2 or newer, Dart 3.14.2 or newer, GTK 3 development
headers, Mesa, and `libpulse-dev`.

```bash
git clone https://github.com/palindsay/glkvm-linux.git
cd glkvm-linux

# Protocol kernel (pure Dart, no Flutter)
cd packages/kvm_core && dart pub get && dart test && cd ../..

# Desktop app
cd apps/glkvm && flutter pub get && flutter build linux --release
./build/linux/x64/release/bundle/glkvm
```

Hardware-free run against the bundled fake device:

```bash
cd apps/glkvm
dart run tool/fake_device.dart --port 8090
# in another shell
GLKVM_AUTOCONNECT='admin:secret@http://127.0.0.1:8090' \
  ./build/linux/x64/release/bundle/glkvm
```

Check discovery without the UI:

```bash
cd apps/glkvm
dart run tool/discover.dart --http --port 8090 --subnet 127.0.0.1/32 --no-mdns
```

## Developers: verify a change

```bash
make verify          # format, analyzers, kernel + app tests, discovery smoke,
                     # datachannel integration test, release build, headless launch
make test            # kernel and app test suites only
make goldens         # regenerate visual-regression goldens after a UI change
```

CI runs the same gates on every push to `main`. See `CONTRIBUTING.md` for the
evidence rules on protocol changes and `docs/TESTING.md` for what the suites
cover.

## Troubleshooting

- **No video, black area**: check the status bar. `no signal` means the target
  is off or its HDMI source is down; `HID: ws` means the SCTP data channel did
  not open and input fell back to the JSON transport (still functional).
- **Device not found by scan**: the scan only probes port 443 with HTTPS. Use
  `GLKVM_SCAN_PORT`/`GLKVM_SCAN_HTTP` for a port-forwarded device, or type the
  address manually.
- **Certificate warning on first connect**: expected. Devices serve a
  self-signed certificate; see `SECURITY.md` for the trade-off.
- **Audio silent**: unmute in the toolbar; audio is negotiated with the gateway
  and played through PulseAudio.
