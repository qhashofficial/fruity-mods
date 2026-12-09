#!/bin/bash
# Assembles Fruity Mods.app: the release binary, Info.plist with the version and the commit, the icon, the platform and
# mods built in build/ (when they are there), an ad-hoc signature. Nothing is installed anywhere. Prints the bundle's
# path; stops at the first step that fails.
# Usage: app/bundle.sh [<out.app>]   (default build/Fruity Mods.app)
# Env: PLATFORM_DIR and MODS_DIR replace build/platform and build/mods.
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${1:-$ROOT/build/Fruity Mods.app}"
PLATFORM_DIR="${PLATFORM_DIR:-$ROOT/build/platform}"
MODS_DIR="${MODS_DIR:-$ROOT/build/mods}"
VERSION=$(tr -d ' \n' < "$ROOT/VERSION")
COMMIT=$(git -C "$ROOT" rev-parse --short HEAD 2> /dev/null || echo unknown)

swift build -c release --arch arm64 --package-path "$ROOT/app" > /dev/null
BIN="$(swift build -c release --arch arm64 --package-path "$ROOT/app" --show-bin-path)/FruityMods"

# The icon from the artwork in assets/icon (tools/make_icon.m: Apple's icon grid, transparent corners, the
# small-size drawing for 32 and 16 px).
ICON="$ROOT/build/AppIcon.icns"
if [ ! -f "$ICON" ] || [ "$ROOT/assets/icon/fruity-mods-source.png" -nt "$ICON" ] ||
   [ "$ROOT/assets/icon/fruity-mods-source-small.png" -nt "$ICON" ]; then
  mkdir -p "$ROOT/build"
  clang -arch arm64 -fobjc-arc -O2 -framework Foundation -framework CoreGraphics -framework ImageIO \
    -o "$ROOT/build/make_icon" "$ROOT/tools/make_icon.m"
  rm -rf "$ROOT/build/AppIcon.iconset"
  "$ROOT/build/make_icon" "$ROOT/assets/icon/fruity-mods-source.png" "$ROOT/build/AppIcon.iconset" \
    "$ROOT/assets/icon/fruity-mods-source-small.png"
  iconutil -c icns -o "$ICON" "$ROOT/build/AppIcon.iconset"
fi

NEW="$OUT.new"
rm -rf "$NEW"
mkdir -p "$NEW/Contents/MacOS" "$NEW/Contents/Resources"
cp "$BIN" "$NEW/Contents/MacOS/FruityMods"
# No build paths (they name the builder's home) in a shipped binary: debug symbols off before signing.
strip -S -x "$NEW/Contents/MacOS/FruityMods"
sed -e "s/@VERSION@/$VERSION/g" -e "s/@COMMIT@/$COMMIT/g" "$ROOT/app/Resources/Info.plist" > "$NEW/Contents/Info.plist"
printf 'APPL????' > "$NEW/Contents/PkgInfo"
cp "$ICON" "$NEW/Contents/Resources/AppIcon.icns"
[ ! -f "$PLATFORM_DIR/platform.json" ] || cp -R "$PLATFORM_DIR" "$NEW/Contents/Resources/platform"
if [ -d "$MODS_DIR" ]; then
  for m in "$MODS_DIR"/*/; do
    [ -f "$m/mod.json" ] || continue
    mkdir -p "$NEW/Contents/Resources/mods"
    cp -R "${m%/}" "$NEW/Contents/Resources/mods/"
  done
fi
# The standalone uninstaller (setup copies it into the support folder), when installer/uninstall.sh is Fruity Mods' own.
if grep -q "Fruity Mods" "$ROOT/installer/uninstall.sh" 2> /dev/null; then cp "$ROOT/installer/uninstall.sh" "$NEW/Contents/Resources/"; fi
codesign -s - --force "$NEW" 2> /dev/null
rm -rf "$OUT"
mv "$NEW" "$OUT"
echo "$OUT"
