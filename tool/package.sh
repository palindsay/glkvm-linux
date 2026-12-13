#!/usr/bin/env bash
# Builds a relocatable release tarball for Linux x86_64.
#
#   tool/package.sh            -> dist/glkvm-<version>-linux-x86_64.tar.gz
#
# The tarball contains the release bundle, a desktop entry, an icon and an
# install script that works without root (per-user install).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

VERSION="$(grep '^version:' apps/glkvm/pubspec.yaml | awk '{print $2}' | cut -d+ -f1)"
NAME="glkvm-$VERSION-linux-x86_64"
STAGE="$ROOT/dist/$NAME"

echo "== building release ($VERSION)"
(cd apps/glkvm && flutter build linux --release)

rm -rf "$STAGE"
mkdir -p "$STAGE"
cp -r apps/glkvm/build/linux/x64/release/bundle/. "$STAGE/app/"
cp packaging/glkvm.desktop packaging/glkvm.svg "$STAGE/"
cp README.md LICENSE "$STAGE/"
mkdir -p "$STAGE/docs"
cp docs/*.png "$STAGE/docs/"

cat > "$STAGE/install.sh" <<'EOS'
#!/usr/bin/env bash
# Installs GLKVM for the current user. No root required.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
PREFIX="${PREFIX:-$HOME/.local}"
APP="$PREFIX/share/glkvm"
mkdir -p "$APP" "$PREFIX/bin" "$PREFIX/share/applications" \
         "$PREFIX/share/icons/hicolor/scalable/apps"
cp -r "$HERE/app/." "$APP/"
ln -sf "$APP/glkvm" "$PREFIX/bin/glkvm"
cp "$HERE/glkvm.svg" "$PREFIX/share/icons/hicolor/scalable/apps/glkvm.svg"
sed "s|^Exec=glkvm|Exec=$APP/glkvm|" "$HERE/glkvm.desktop" \
    > "$PREFIX/share/applications/glkvm.desktop"
command -v update-desktop-database >/dev/null && \
    update-desktop-database "$PREFIX/share/applications" || true
echo "Installed to $APP (run: glkvm)"
EOS
chmod +x "$STAGE/install.sh"

tar -C "$ROOT/dist" -czf "$ROOT/dist/$NAME.tar.gz" "$NAME"
echo "== $(du -h "$ROOT/dist/$NAME.tar.gz" | cut -f1) $ROOT/dist/$NAME.tar.gz"

if command -v dpkg-deb >/dev/null 2>&1; then
  DEBROOT="$ROOT/dist/deb-$NAME"
  rm -rf "$DEBROOT"
  mkdir -p "$DEBROOT/DEBIAN" "$DEBROOT/opt/glkvm" "$DEBROOT/usr/bin" \
           "$DEBROOT/usr/share/applications" \
           "$DEBROOT/usr/share/icons/hicolor/scalable/apps"
  cp -r "$STAGE/app/." "$DEBROOT/opt/glkvm/"
  ln -s /opt/glkvm/glkvm "$DEBROOT/usr/bin/glkvm"
  cp packaging/glkvm.svg \
     "$DEBROOT/usr/share/icons/hicolor/scalable/apps/glkvm.svg"
  sed "s|^Exec=glkvm|Exec=/opt/glkvm/glkvm|" packaging/glkvm.desktop \
      > "$DEBROOT/usr/share/applications/glkvm.desktop"
  cat > "$DEBROOT/DEBIAN/control" <<EOC
Package: glkvm
Version: $VERSION
Section: net
Priority: optional
Architecture: amd64
Maintainer: Phil Lindsay <plindsay@users.noreply.github.com>
Description: Native Linux client for GL.iNet GLKVM devices
 GLKVM for Linux connects directly to GL.iNet KVM devices (GL-RM1 Comet,
 RM10/RMQ1/RM4PE) over the LAN or the GL cloud relay: live H.264/H.265
 WebRTC video, HID keyboard and mouse, ATX power control, virtual media,
 OCR and session diagnostics.
EOC
  dpkg-deb --build --root-owner-group "$DEBROOT" \
      "$ROOT/dist/$NAME.deb" >/dev/null
  echo "== $(du -h "$ROOT/dist/$NAME.deb" | cut -f1) $ROOT/dist/$NAME.deb"
else
  echo "== dpkg-deb not found, skipping .deb"
fi
