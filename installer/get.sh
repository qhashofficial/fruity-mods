#!/bin/bash
# Installs or updates Fruity Mods: checks the Mac, gets the release zip (the latest on GitHub, or --from a folder or a
# zip), verifies its sha256, runs the new app's setup (FL Studio, a move from FL Mods, the platform, the mods named by
# --with), puts Fruity Mods.app in Applications, then opens it. tools/make_dist.sh fills in the version and the
# repository below.
# --with refuses a nightly mod (still in development) unless --nightly, which also turns Nightly mods on.
#   curl -fsSL https://github.com/@REPO@/releases/latest/download/get.sh | bash
# Usage: get.sh [--from <folder or zip>] [--fl <FL Studio app>] [--with a,b] [--nightly] [--no-open]
# Env (tests): FLMODS_APPS_DIR (instead of /Applications), and the app's own (see app/README.md).
# Prints a title, one "✓" line per step in the order they happen (setup prints its own the same way) and a closing
# line. A failed step stops it with one "✗ <why>" line on stderr and exit 1. Color and bold only on a terminal.
set -eu
VERSION="@VERSION@" REPO="@REPO@"
if [ -t 1 ]; then bold=$'\033[1m' green=$'\033[32m' off=$'\033[0m'; else bold="" green="" off=""; fi
if [ -t 2 ]; then red=$'\033[31m' off2=$'\033[0m'; else red="" off2=""; fi
ok() { printf '  %s✓%s %s\n' "$green" "$off" "$*"; }
die() { printf '  %s✗%s %s\n' "$red" "$off2" "$*" >&2; exit 1; }
from="" open=1 setup=()
while [ $# -gt 0 ]; do
  case "$1" in
    --from) from=${2:?--from needs a folder or a zip}; shift ;;
    --fl | --with) setup+=("$1" "${2:?$1 needs a value}"); shift ;;
    --nightly) setup+=(--nightly) ;;
    --no-open) open=0 ;;
    *) die "unknown option $1 (--from, --fl, --with, --nightly, --no-open)" ;;
  esac
  shift
done
printf '%sFruity Mods installer%s\n' "$bold" "$off"
[ "$(uname -m)" = arm64 ] || die "Fruity Mods needs a Mac with Apple silicon"
macos=$(sw_vers -productVersion)
[ "${macos%%.*}" -ge 13 ] || die "Fruity Mods needs macOS 13 or later, this Mac has $macos"
ok "Mac checked: Apple silicon, macOS $macos"
work=$(mktemp -d "${TMPDIR:-/tmp}/fruitymods-get.XXXXXX")
trap 'rm -rf "$work"' EXIT

if [ -z "$from" ]; then  # the latest release: plain HTTPS, else the gh CLI (a private repository)
  zip="$work/FruityMods-$VERSION-macos-arm64.zip" got=downloaded
  for f in "$zip" "$zip.sha256"; do
    curl -fsSL -o "$f" "https://github.com/$REPO/releases/latest/download/$(basename "$f")" 2> /dev/null ||
      gh release download --repo "$REPO" --pattern "$(basename "$f")" --dir "$work" --clobber 2> /dev/null ||
      die "couldn't download $(basename "$f"): check the internet connection and run the line again"
  done
elif [ -d "$from" ]; then
  zip=$(ls "$from"/FruityMods-*-macos-arm64.zip 2> /dev/null | tail -1) got="from $from"
  [ -n "$zip" ] || die "no FruityMods-*-macos-arm64.zip in $from"
  # A folder with a catalog (dist/ of a checkout): the app's update channel becomes that folder.
  [ -f "$from/catalog.json" ] && setup+=(--catalog "$(cd "$from" && pwd)")
else
  zip=$from got="from $from"
fi
[ -f "$zip" ] || die "no $zip"
[ -f "$zip.sha256" ] || die "no $(basename "$zip").sha256 beside the zip"
[ "$(shasum -a 256 "$zip" | cut -d ' ' -f 1)" = "$(cut -d ' ' -f 1 < "$zip.sha256")" ] || die "$(basename "$zip") doesn't match its sha256"
setup+=(--app-sha256 "$(cut -d ' ' -f 1 < "$zip.sha256")")   # the app knows its release: no "update ready" for it
ditto -x -k "$zip" "$work/unpacked" || die "couldn't unpack $(basename "$zip")"
new="$work/unpacked/Fruity Mods.app"
[ -x "$new/Contents/MacOS/FruityMods" ] || die "no Fruity Mods.app in $(basename "$zip")"
xattr -dr com.apple.quarantine "$new" 2> /dev/null || true
ok "Fruity Mods $(plutil -extract CFBundleShortVersionString raw -o - "$new/Contents/Info.plist" 2> /dev/null || echo "$VERSION") $got, checksum ok"

apps=${FLMODS_APPS_DIR:-/Applications}
[ -w "$apps" ] || apps="$HOME/Applications"
mkdir -p "$apps"
app="$apps/Fruity Mods.app"
# setup from the unpacked app first (the installer may use the real folders): when it stops (FL runs while FL Mods
# waits to be moved over), the installed app is still the previous one. Its own error line becomes ours.
if ! FLMODS_REAL_FOLDERS=1 "$new/Contents/MacOS/FruityMods" setup ${setup[@]+"${setup[@]}"} 2> "$work/setup.err"; then
  why=$(tail -1 "$work/setup.err") && why=${why#FruityMods setup: }
  why="$(printf %s "${why:0:1}" | tr '[:lower:]' '[:upper:]')${why:1}"
  [ -e "$app" ] && die "${why:-Setup stopped}; the installed Fruity Mods.app is unchanged"
  die "${why:-Setup stopped}; Fruity Mods.app wasn't installed"
fi
verb=installed
if [ -e "$app" ]; then mv "$app" "$work/previous.app"; verb=updated; fi   # a running copy keeps the files it has open
mv "$new" "$app"
ok "App $verb in $app"
if [ "$open" = 0 ]; then
  echo "Done. Open Fruity Mods and add mods from its Library."
else
  echo "Done. Fruity Mods is opening: add mods from its Library."
  open "$app"
fi
