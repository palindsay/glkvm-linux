#!/usr/bin/env bash
# Full verification gate: format, analyzers, kernel tests + coverage, app tests,
# discovery smoke, WebRTC datachannel integration test, release build and a
# headless launch screenshot.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

echo "== dependencies"
(cd packages/kvm_core && dart pub get >/dev/null)
(cd apps/glkvm && flutter pub get >/dev/null)

echo "== format gate"
# Use the Dart bundled with the pinned Flutter SDK so the gate matches CI.
DART_BIN="$(dirname "$(command -v flutter)")/dart"
"$DART_BIN" --version
"$DART_BIN" format --output=none --set-exit-if-changed packages/kvm_core apps/glkvm

echo "== kernel analyze"
(cd packages/kvm_core && dart analyze)

echo "== kernel tests + coverage"
(cd packages/kvm_core && rm -rf coverage && dart test --coverage=coverage)
if ! dart pub global list | grep -q coverage; then
  dart pub global activate coverage >/dev/null
fi
(cd packages/kvm_core && dart pub global run coverage:format_coverage \
  --lcov --in=coverage --out=coverage/lcov.info \
  --packages=.dart_tool/package_config.json --report-on=lib >/dev/null)
python3 - <<'PY'
total = hit = 0
for line in open('packages/kvm_core/coverage/lcov.info'):
    if line.startswith('DA:'):
        _, count = line[3:].split(',')[:2]
        total += 1
        hit += int(count) > 0
print(f'kernel line coverage: {100 * hit / total:.1f}% ({hit}/{total})')
PY

echo "== app analyze"
(cd apps/glkvm && flutter analyze --no-fatal-infos)

echo "== app tests"
(cd apps/glkvm && flutter test)

echo "== discovery smoke"
(
  cd apps/glkvm
  dart run tool/fake_device.dart --port 8091 >/dev/null 2>&1 &
  FAKE_PID=$!
  trap 'kill $FAKE_PID >/dev/null 2>&1 || true' EXIT
  sleep 2
  dart run tool/discover.dart --http --port 8091 --subnet 127.0.0.1/32 --no-mdns \
    | tee /tmp/discovery-smoke.txt
  grep -q 'found: GLKVM' /tmp/discovery-smoke.txt
)

echo "== integration test (datachannel)"
pkill -f "Xvfb :97" >/dev/null 2>&1 || true
Xvfb :97 -screen 0 1280x800x24 >/dev/null 2>&1 &
XVFB97=$!
trap 'kill $XVFB97 >/dev/null 2>&1 || true' EXIT
sleep 2
(cd apps/glkvm && DISPLAY=:97 flutter test integration_test/hid_channel_test.dart -d linux)
kill $XVFB97 >/dev/null 2>&1 || true

echo "== release build"
(cd apps/glkvm && flutter build linux --release)

echo "== headless launch"
BUNDLE="$ROOT/apps/glkvm/build/linux/x64/release/bundle"
DISPLAY_NUM=:98
pkill -f "Xvfb $DISPLAY_NUM" >/dev/null 2>&1 || true
Xvfb "$DISPLAY_NUM" -screen 0 1400x900x24 >/dev/null 2>&1 &
XVFB_PID=$!
sleep 2
(cd "$BUNDLE" && DISPLAY=$DISPLAY_NUM GDK_BACKEND=x11 ./glkvm >/dev/null 2>&1 &
 APP_PID=$!
 sleep 8
 WIN=$(DISPLAY=$DISPLAY_NUM xdotool search --name '^glkvm$' | head -1)
 if [ -z "${WIN:-}" ]; then
   echo "FAIL: no window found"; kill $APP_PID; exit 1
 fi
 DISPLAY=$DISPLAY_NUM import -window "$WIN" "$ROOT/docs/verify-launch.png"
 kill $APP_PID)
kill $XVFB_PID >/dev/null 2>&1 || true
echo "screenshot: docs/verify-launch.png"
echo "OK"
