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
