#!/bin/bash
# The release as a user gets it: installer/get.sh from dist/ (or from its zip) into a temporary home with a fake FL
# Studio, and the step lines it prints; a nightly mod refused without --nightly; a second run; a zip that doesn't match
# its sha256; uninstall.sh with and without --purge; the move from an FL Mods install, and that move refused while FL
# runs; a refused setup keeping the previous app; catalog.json's channels; make sdk-export. pgrep and open are stubs:
# the real FL is never looked at.
# Usage: tests/install/test_install.sh [<dist folder>]   (default dist, from make dist)
# Prints PASS/FAIL lines, then a total; exit status 0 when all pass.
cd "$(dirname "$0")/../.." || exit 1
DIST=$(cd "${1:-dist}" && pwd) || exit 1
ls "$DIST"/FruityMods-*-macos-arm64.zip > /dev/null 2>&1 || { echo "FAIL install: no release in $DIST (make dist)"; exit 1; }
T=$(mktemp -d "${TMPDIR:-/tmp}/fruitymods-install.XXXXXX") && T=$(cd "$T" && pwd) || exit 1
trap 'rm -rf "$T"' EXIT
pass=0 fail=0
check() {  # check <what> <command...>
  local what=$1
  shift
  if "$@"; then echo "PASS $what"; pass=$((pass + 1)); else echo "FAIL $what"; fail=$((fail + 1)); fi
}

mkdir -p "$T/bin" "$T/FLApps"
printf '#!/bin/sh\nexit 1\n' > "$T/bin/pgrep"   # no FL runs
printf '#!/bin/sh\nexit 0\n' > "$T/bin/open"
chmod +x "$T/bin/pgrep" "$T/bin/open"
FL="$T/FLApps/FL Studio 2026.app"
mkdir -p "$FL/Contents/Libs"
printf 'engine bytes' > "$FL/Contents/Libs/FLEngine_x64.dylib"
printf '<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>com.image-line.flstudio</string><key>CFBundleVersion</key><string>26.2.0.5708</string></dict></plist>\n' \
  > "$FL/Contents/Info.plist"

home() {  # a fresh home: HOME, the apps folder, FL's search folders
  export HOME="$T/$1" CFFIXED_USER_HOME="$T/$1" FLMODS_APPS_DIR="$T/$1/Applications" FLMODS_SEARCH_DIRS="$T/FLApps"
  export FLMODS_OPEN_TOOL="$T/bin/open" PATH="$T/bin:$PATH"
  unset FLMODS_SUPPORT_DIR FLMODS_LOG_DIR FLMODS_BUNDLE_DIR FLMODS_FL_REG
  mkdir -p "$FLMODS_APPS_DIR"
  SUPPORT="$HOME/Library/Application Support/Fruity Mods" APP="$FLMODS_APPS_DIR/Fruity Mods.app"
}
listing() { ls -A "$1" 2> /dev/null | tr '\n' ' '; }

echo "== install from dist"
home one
installer/get.sh --from "$DIST" --fl "$FL" --no-open --with radial,sync > "$T/out" 2> "$T/err"
check "--with a nightly mod without --nightly: refused in one line on stderr, saying how" test $? != 0 \
  -a "$(wc -l < "$T/err" | tr -d ' ')" = 1 -a -n "$(grep "^  ✗ Sync Workflow is a nightly mod, still in development: add --nightly" "$T/err")"
check "and nothing was installed" test ! -e "$APP" -a ! -e "$SUPPORT/platform" -a ! -e "$SUPPORT/mods"
installer/get.sh --from "$DIST" --fl "$FL" --no-open --with sync --nightly > "$T/out" 2>&1
check "get.sh runs" test $? = 0
check "and says each step in the order it happens" test "$(sed -e "s|$DIST|DIST|" -e "s|$FLMODS_APPS_DIR|APPS|" \
  -e 's/macOS [0-9.]*$/macOS N/' "$T/out")" = "$(printf '%s\n' "Fruity Mods installer" "  ✓ Mac checked: Apple silicon, macOS N" \
  "  ✓ Fruity Mods $(tr -d ' \n' < VERSION) from DIST, checksum ok" \
  "  ! FL Studio 2026 found: FL Studio 26.2.0.5708 is supported, but this copy's engine isn't the one Fruity Mods was made for" \
  "  ✓ Platform installed" "  ✓ Sync Workflow installed" "  ✓ App installed in APPS/Fruity Mods.app" \
  "Done. Open Fruity Mods and add mods from its Library.")"
check "the app is in the apps folder" test -x "$APP/Contents/MacOS/FruityMods"
check "the platform and Sync in the support folder" test -f "$SUPPORT/platform/fruitymods.dylib" -a -f "$SUPPORT/platform/platform.json" \
  -a -f "$SUPPORT/mods/sync/sync.dylib" -a -f "$SUPPORT/mods/sync/mod.json"
check "the platform's anchors and maps came with it" test -d "$SUPPORT/platform/anchors" -a -d "$SUPPORT/platform/maps"
check "the standalone uninstaller is in the support folder" grep -q "Fruity Mods" "$SUPPORT/uninstall.sh"
check "the update channel is dist/ (Local build)" grep -q "\"app.local_catalog\" : \"$DIST\"" "$SUPPORT/settings.json"
check "--nightly turned Nightly mods on" grep -q '"app.nightly" : true' "$SUPPORT/settings.json"
cp "$SUPPORT/settings.json" "$T/settings.before"
installer/get.sh --from "$DIST" --fl "$FL" --no-open --with sync --nightly > "$T/out2" 2>&1
check "the same line again runs" test $? = 0
check "and says the app was updated, the platform up to date" test -n "$(grep "^  ✓ Platform up to date$" "$T/out2")" \
  -a -n "$(grep "^  ✓ App updated in $FLMODS_APPS_DIR/Fruity Mods.app$" "$T/out2")"
check "and leaves settings.json byte for byte" cmp -s "$T/settings.before" "$SUPPORT/settings.json"

echo "== from a zip without a catalog: the app's release is recorded"
home six
zip=$(ls "$DIST"/FruityMods-*-macos-arm64.zip | tail -1)
installer/get.sh --from "$zip" --fl "$FL" --no-open > "$T/out" 2>&1
check "get.sh from a zip runs" test $? = 0
check "installed.json records the zip's sha256, so the first update check offers nothing" \
  grep -q "\"sha256\" : \"$(cut -d ' ' -f 1 < "$zip.sha256")\"" "$SUPPORT/state/installed.json"

echo "== a zip that doesn't match its sha256"
home two
mkdir -p "$T/bad"
cp "$DIST"/FruityMods-*.zip "$DIST"/FruityMods-*.zip.sha256 "$T/bad/"
zip=$(ls "$T/bad"/FruityMods-*.zip)
printf 'X' | dd of="$zip" bs=1 seek=100 conv=notrunc 2> /dev/null
installer/get.sh --from "$T/bad" --fl "$FL" --no-open > "$T/out" 2>&1
check "refused: doesn't match its sha256" test $? != 0 -a -n "$(grep "doesn't match its sha256" "$T/out")"
check "nothing installed" test ! -e "$APP" -a ! -e "$SUPPORT"

echo "== uninstall"
home three
installer/get.sh --from "$DIST" --fl "$FL" --no-open --with sync --nightly > "$T/out" 2>&1
mkdir -p "$SUPPORT/data/ara" "$SUPPORT/Project Backups/Song 1a2b3c4d" "$SUPPORT/backups/sync-0.1.0" "$HOME/Library/Logs/Fruity Mods"
touch "$HOME/Library/Logs/Fruity Mods/fruitymods.log"
# FL Studio with mods: a process named OsxFL with a run-state file
printf '#include <unistd.h>\nint main(void) { sleep(30); return 0; }\n' | clang -x c -o "$T/OsxFL" -
"$T/OsxFL" &
fl_pid=$!
mkdir -p "$SUPPORT/state/run" && printf '{"pid": %s}\n' "$fl_pid" > "$SUPPORT/state/run/$fl_pid.json"
"$SUPPORT/uninstall.sh" > "$T/out" 2>&1
check "uninstall.sh refuses while FL Studio with mods runs" test $? != 0 -a -n "$(grep "quit FL Studio with mods first" "$T/out")" -a -d "$SUPPORT/platform"
kill "$fl_pid" 2> /dev/null; wait "$fl_pid" 2> /dev/null
"$SUPPORT/uninstall.sh" > "$T/out" 2>&1
check "uninstall.sh runs" test $? = 0
check "the app, platform/, mods/, state/, backups/ removed" test ! -e "$APP" -a ! -e "$SUPPORT/platform" -a ! -e "$SUPPORT/mods" \
  -a ! -e "$SUPPORT/state" -a ! -e "$SUPPORT/backups"
check "settings.json, data/ and Project Backups/ kept" test "$(listing "$SUPPORT")" = "data Project Backups settings.json "
installer/get.sh --from "$DIST" --fl "$FL" --no-open > "$T/out" 2>&1
"$SUPPORT/uninstall.sh" --purge > "$T/out" 2>&1
check "uninstall.sh --purge removes the support and log folders" test ! -e "$SUPPORT" -a ! -e "$HOME/Library/Logs/Fruity Mods" -a ! -e "$APP"

echo "== the move from FL Mods"
home four
OLD="$HOME/Library/Application Support/FL Mods"
mkdir -p "$OLD" "$FLMODS_APPS_DIR/FL Modio.app"
printf '{"ableton_mode": false, "someone_elses": 7}\n' > "$OLD/settings.json"
printf '#!/bin/bash\nrm -rf "%s"\ntouch "%s"\n' "$FLMODS_APPS_DIR/FL Modio.app" "$T/old-uninstall-ran" > "$OLD/uninstall.sh"
cp "$OLD/settings.json" "$T/old-settings"
printf '#!/bin/sh\nexit 0\n' > "$T/bin/pgrep"   # FL runs
installer/get.sh --from "$DIST" --fl "$FL" --no-open > "$T/out" 2>&1
check "with FL running: stops, Quit FL Studio first" test $? != 0 -a -n "$(grep "Quit FL Studio first" "$T/out")"
check "and both folders are as they were" test -d "$OLD" -a -e "$FLMODS_APPS_DIR/FL Modio.app" -a ! -e "$SUPPORT/settings.json" \
  -a ! -e "$SUPPORT/platform" -a ! -e "$T/old-uninstall-ran"
check "and no app was put in the apps folder" test ! -e "$APP"
printf '#!/bin/sh\nexit 1\n' > "$T/bin/pgrep"   # FL closed
installer/get.sh --from "$DIST" --fl "$FL" --no-open --with sync > "$T/out" 2>&1
check "FL closed: get.sh runs, --with sync too (the move installs what FL Mods had)" test $? = 0
check "the old install's own uninstall.sh ran (its launcher gone)" test -e "$T/old-uninstall-ran" -a ! -e "$FLMODS_APPS_DIR/FL Modio.app"
subset() { /usr/bin/python3 -c 'import json,sys; a=json.load(open(sys.argv[1])); b=json.load(open(sys.argv[2])); sys.exit(any(b.get(k) != v for k, v in a.items()))' "$1" "$2"; }
check "settings.json carries the old one, every key and value (setup adds the chosen FL)" subset "$T/old-settings" "$SUPPORT/settings.json"
check "Sync installed, FL Mods gone" test -f "$SUPPORT/mods/sync/mod.json" -a ! -e "$OLD"
installer/get.sh --from "$DIST" --fl "$FL" --no-open --with sync > "$T/out" 2>&1
check "an installed nightly mod stays: --with it again runs without --nightly" test $? = 0 -a -f "$SUPPORT/mods/sync/mod.json"
check "and Nightly mods stays off" test -z "$(grep app.nightly "$SUPPORT/settings.json")"

echo "== setup stops: the installed app stays the previous one"
home five
installer/get.sh --from "$DIST" --fl "$FL" --no-open > "$T/out" 2>&1
printf 'previous' > "$APP/Contents/previous-marker"
mkdir -p "$HOME/Library/Application Support/FL Mods"
printf '#!/bin/sh\nexit 0\n' > "$T/bin/pgrep"   # FL runs
installer/get.sh --from "$DIST" --fl "$FL" --no-open > "$T/out" 2>&1
check "refused, and says the installed app is unchanged" test $? != 0 \
  -a -n "$(grep "^  ✗ Quit FL Studio first: .*; the installed Fruity Mods.app is unchanged$" "$T/out")"
check "the previous app is still installed" test -f "$APP/Contents/previous-marker"
printf '#!/bin/sh\nexit 1\n' > "$T/bin/pgrep"

echo "== catalog.json"
channels() {  # each mod's channel, as catalog.json lists it or as mods/<id>/mod.json says
  /usr/bin/python3 -c 'import glob, json, sys
mods = json.load(open(sys.argv[1]))["mods"] if sys.argv[1:] else [json.load(open(p)) for p in glob.glob("mods/*/mod.json")]
print(sorted((m["id"], m.get("channel", "")) for m in mods))' "$@"
}
check "catalog.json carries each mod's channel (Sync: nightly)" test "$(channels "$DIST/catalog.json")" = "$(channels)" \
  -a -n "$(channels | grep "('sync', 'nightly')")"
check "each mod.json's channel is absent or nightly" /usr/bin/python3 -c 'import glob, json, sys
sys.exit(any(json.load(open(p)).get("channel", "nightly") != "nightly" for p in glob.glob("mods/*/mod.json")))'

echo "== make sdk-export"
git init -q "$T/sdk-repo"
make --no-print-directory sdk-export SDK="$T/sdk-repo" > "$T/out" 2>&1
check "sdk/ copied into the SDK checkout and committed there" \
  test -n "$(git -C "$T/sdk-repo" log --format=%s -1 2> /dev/null | grep '^SDK for Fruity Mods API ')" -a \
  -n "$(cmp -s "$T/sdk-repo/include/fruitymods.h" sdk/include/fruitymods.h && echo same)"

echo "install: $pass passed, $fail failed"
[ "$fail" = 0 ]
