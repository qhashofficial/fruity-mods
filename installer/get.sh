#!/bin/bash
# Installs or updates Fruity Mods: checks the Mac, gets the release zip (the latest on GitHub, or --from a folder or a
# zip), verifies its sha256, puts Fruity Mods.app in Applications and runs its setup (the platform, a move from
# FL Mods, the mods named by --with), then opens it. tools/make_dist.sh fills in the version and the repository below.
#   curl -fsSL https://github.com/@REPO@/releases/latest/download/get.sh | bash
# Usage: get.sh [--from <folder or zip>] [--fl <FL Studio app>] [--with a,b] [--no-open]
# Env (tests): FLMODS_APPS_DIR (instead of /Applications), and the app's own (see app/README.md).
# A failed check stops it with "get.sh: <why>" on stderr and exit 1.
set -eu
VERSION="@VERSION@" REPO="@REPO@"
die() { echo "get.sh: $*" >&2; exit 1; }
from="" open=1 setup=()
while [ $# -gt 0 ]; do
  case "$1" in
    --from) from=${2:?--from needs a folder or a zip}; shift ;;
    --fl | --with) setup+=("$1" "${2:?$1 needs a value}"); shift ;;
    --no-open) open=0 ;;
    *) die "unknown option $1 (--from, --fl, --with, --no-open)" ;;
  esac
  shift
done
[ "$(uname -m)" = arm64 ] || die "Fruity Mods needs a Mac with Apple silicon"
[ "$(sw_vers -productVersion | cut -d . -f 1)" -ge 13 ] || die "Fruity Mods needs macOS 13 or later"
work=$(mktemp -d "${TMPDIR:-/tmp}/fruitymods-get.XXXXXX")
trap 'rm -rf "$work"' EXIT

if [ -z "$from" ]; then  # the latest release: plain HTTPS, else the gh CLI (a private repository)
  zip="$work/FruityMods-$VERSION-macos-arm64.zip"
  for f in "$zip" "$zip.sha256"; do
    curl -fsSL -o "$f" "https://github.com/$REPO/releases/latest/download/$(basename "$f")" 2> /dev/null ||
      gh release download --repo "$REPO" --pattern "$(basename "$f")" --dir "$work" --clobber ||
      die "couldn't download $(basename "$f")"
  done
elif [ -d "$from" ]; then
  zip=$(ls "$from"/FruityMods-*-macos-arm64.zip 2> /dev/null | tail -1)
  [ -n "$zip" ] || die "no FruityMods-*-macos-arm64.zip in $from"
  # A folder with a catalog (dist/ of a checkout): the app's update channel becomes that folder.
  [ -f "$from/catalog.json" ] && setup+=(--catalog "$(cd "$from" && pwd)")
else
  zip=$from
fi
[ -f "$zip" ] || die "no $zip"
[ -f "$zip.sha256" ] || die "no $(basename "$zip").sha256 beside the zip"
[ "$(shasum -a 256 "$zip" | cut -d ' ' -f 1)" = "$(cut -d ' ' -f 1 < "$zip.sha256")" ] || die "$(basename "$zip") doesn't match its sha256"
setup+=(--app-sha256 "$(cut -d ' ' -f 1 < "$zip.sha256")")   # the app knows its release: no "update ready" for it
ditto -x -k "$zip" "$work/unpacked" || die "couldn't unpack $(basename "$zip")"
new="$work/unpacked/Fruity Mods.app"
[ -x "$new/Contents/MacOS/FruityMods" ] || die "no Fruity Mods.app in $(basename "$zip")"
xattr -dr com.apple.quarantine "$new" 2> /dev/null || true

apps=${FLMODS_APPS_DIR:-/Applications}
[ -w "$apps" ] || apps="$HOME/Applications"
mkdir -p "$apps"
app="$apps/Fruity Mods.app"
# setup from the unpacked app first (the installer may use the real folders): when it stops (FL runs while FL Mods
# waits to be moved over), the installed app is still the previous one.
FLMODS_REAL_FOLDERS=1 "$new/Contents/MacOS/FruityMods" setup ${setup[@]+"${setup[@]}"} || die "setup stopped: $app wasn't replaced"
[ -e "$app" ] && mv "$app" "$work/previous.app"   # a running copy keeps the files it has open
mv "$new" "$app"
echo "Fruity Mods installed in $apps"
[ "$open" = 0 ] || open "$app"
