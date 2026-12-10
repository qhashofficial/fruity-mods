#!/bin/bash
# The app's command line in a temporary home: setup, install, list, disable, launch, an unsupported FL, a nightly mod,
# update from a second dist, uninstall. FL is a fake app, `open` and `pgrep` are stubs: the real FL is never looked at or started,
# nothing outside the temporary folder changes.
# Usage: app/Tests/app_cli.sh [<Fruity Mods.app>]   (default build/Fruity Mods.app, from make app)
# Env: KEEP=1 keeps the temporary folder. Prints PASS/FAIL lines and a total; exit 0 when every check passed.
cd "$(dirname "$0")/../.." || exit 1
SRC_APP="${1:-build/Fruity Mods.app}"
[ -x "$SRC_APP/Contents/MacOS/FruityMods" ] || { echo "FAIL app_cli: no $SRC_APP (make app)"; exit 1; }
T=$(mktemp -d "${TMPDIR:-/tmp}/fruitymods-cli.XXXXXX") && T=$(cd "$T" && pwd) || exit 1
trap '[ -n "$KEEP" ] || rm -rf "$T"' EXIT
pass=0 fail=0
ok() { if "$@"; then pass=$((pass + 1)); echo "PASS $name"; else fail=$((fail + 1)); echo "FAIL $name"; fi; }
json() { /usr/bin/python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print(eval(sys.argv[2]))' "$T/out" "$1"; }

export HOME="$T/home" CFFIXED_USER_HOME="$T/home" FLMODS_APPS_DIR="$T/Applications" FLMODS_SEARCH_DIRS="$T/FLApps"
export FLMODS_OPEN_TOOL="$T/bin/open" PATH="$T/bin:$PATH"
unset FLMODS_SUPPORT_DIR FLMODS_LOG_DIR FLMODS_BUNDLE_DIR FLMODS_FL_REG
SUPPORT="$HOME/Library/Application Support/Fruity Mods"
mkdir -p "$HOME" "$T/bin" "$T/Applications" "$T/FLApps"
printf '#!/bin/sh\nfor a in "$@"; do printf "%%s\\n" "$a"; done > "%s/open.args"\n' "$T" > "$T/bin/open"
printf '#!/bin/sh\nexit 1\n' > "$T/bin/pgrep"
chmod +x "$T/bin/open" "$T/bin/pgrep"

# A fake FL Studio and an app whose platform.json supports it.
FL="$T/FLApps/FL Studio 2026.app"
mkdir -p "$FL/Contents/Libs"
printf 'engine bytes' > "$FL/Contents/Libs/FLEngine_x64.dylib"
plist() { printf '<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>com.image-line.flstudio</string><key>CFBundleVersion</key><string>%s</string></dict></plist>\n' "$1" > "$FL/Contents/Info.plist"; }
plist 26.2.0.5708
ENGINE=$(shasum -a 256 "$FL/Contents/Libs/FLEngine_x64.dylib" | cut -d ' ' -f 1)
make_app() {  # make_app <out.app> <commit> <ara bytes>; its sync is a nightly mod
  rm -rf "$1"; mkdir -p "$1/Contents/MacOS" "$1/Contents/Resources/platform" "$1/Contents/Resources/mods/ara" "$1/Contents/Resources/mods/sync"
  cp "$SRC_APP/Contents/MacOS/FruityMods" "$1/Contents/MacOS/"
  cp "$SRC_APP/Contents/Info.plist" "$1/Contents/"
  printf '{"version": "0.1.0", "commit": "%s", "abi": "0.2", "internal_abi": "aaaaaaaaaaaa", "macos_min": "13.0", "fl_builds": [{"build": "26.2.0.5708", "engine_sha256": "%s"}], "settings": []}\n' "$2" "$ENGINE" > "$1/Contents/Resources/platform/platform.json"
  printf 'platform %s' "$2" > "$1/Contents/Resources/platform/fruitymods.dylib"
  printf '{"manifest": 1, "id": "ara", "name": "ara", "version": "0.1.0", "api": "0.2", "internal_abi": "aaaaaaaaaaaa"}\n' > "$1/Contents/Resources/mods/ara/mod.json"
  printf '{"manifest": 1, "id": "sync", "name": "sync", "version": "0.1.0", "channel": "nightly", "api": "0.2", "internal_abi": "aaaaaaaaaaaa"}\n' > "$1/Contents/Resources/mods/sync/mod.json"
  printf '%s' "$3" > "$1/Contents/Resources/mods/ara/ara.dylib"
  printf 'sync' > "$1/Contents/Resources/mods/sync/sync.dylib"
  codesign -s - --force "$1" 2> /dev/null
}
APP="$T/Applications/Fruity Mods.app"
make_app "$APP" 1111111 "ara one"
FM="$APP/Contents/MacOS/FruityMods"

name=setup_installs_platform
"$FM" setup --fl "$FL" > "$T/out" 2>&1
ok grep -q '"commit": "1111111"' "$SUPPORT/platform/platform.json"
name=setup_steps_in_order; ok test "$(cat "$T/out")" = "$(printf '  ✓ FL Studio 2026 26.2.0.5708 found, supported\n  ✓ Platform installed')"
name=setup_records_fl; ok grep -q '"app.fl_app"' "$SUPPORT/settings.json"

name=install_ara; "$FM" install ara > /dev/null 2>&1; ok test -f "$SUPPORT/mods/ara/mod.json"
"$FM" list --json > "$T/out" 2> /dev/null
name=list_json_ara_on; ok test "$(json '[(m["id"], m["enabled"], m["state"]) for m in d["mods"]]')" = "[('ara', True, 'on')]"
name=list_json_fl; ok test "$(json '(d["fl"]["build"], d["fl"]["supported"], d["platform"]["commit"], d["running"])')" = "('26.2.0.5708', True, '1111111', None)"

"$FM" disable ara > /dev/null 2>&1
"$FM" list --json > "$T/out" 2> /dev/null
name=disable_turns_off; ok test "$(json '(d["mods"][0]["state"], d["mods"][0]["reason"], d["mods"][0]["enabled"])')" = "('off', 'turned off', False)"
"$FM" enable ara > /dev/null 2>&1

name=launch_arguments
"$FM" launch > /dev/null 2>&1
printf '%s\n' -n -a "$FL" --env "DYLD_INSERT_LIBRARIES=$SUPPORT/platform/fruitymods.dylib" --env "FLMODS_SUPPORT_DIR=$SUPPORT" \
  --args -ApplePersistenceIgnoreState YES > "$T/expected"
ok cmp -s "$T/expected" "$T/open.args"

name=launch_twice_starts_one
rm -f "$T/open.args"
"$FM" launch > "$T/out" 2>&1
ok test ! -e "$T/open.args" -a -n "$(grep "still starting" "$T/out")"
rm -f "$SUPPORT/state/launching"   # the first start's window: over

name=launch_project_arguments
P="$T/My Songs/Ünï \"q\".flp"
"$FM" launch "$P" > /dev/null 2>&1
printf '%s\n' -n -a "$FL" --env "DYLD_INSERT_LIBRARIES=$SUPPORT/platform/fruitymods.dylib" --env "FLMODS_SUPPORT_DIR=$SUPPORT" \
  --env "FLMODS_OPEN_PROJECT=$P" "$P" --args -ApplePersistenceIgnoreState YES > "$T/expected"
ok cmp -s "$T/expected" "$T/open.args"

name=launch_unsupported_build
rm -f "$T/open.args" "$SUPPORT/state/launching"
plist 26.9.0.1
"$FM" launch > /dev/null 2> "$T/err"; code=$?
ok test "$code" = 1 -a "$(wc -l < "$T/err" | tr -d ' ')" = 1 -a ! -e "$T/open.args"
name=launch_unsupported_says_why; ok grep -q "FL Studio 26.9.0.1 isn't supported by this Fruity Mods" "$T/err"
plist 26.2.0.5708

# An id is a folder name under mods/, never a path.
for bad in "" .. ../.. ../platform; do
  name="remove_refuses_${bad:-empty}"; "$FM" remove "$bad" > /dev/null 2> "$T/err"; code=$?
  ok test "$code" = 1 -a -f "$SUPPORT/settings.json" -a -d "$SUPPORT/mods/ara" -a -d "$SUPPORT/platform"
done
name=disable_refuses_a_path; "$FM" disable ../x > /dev/null 2>&1; ok test $? = 1

# A build outside Applications never opens the account's real folders: it stops before reading anything.
case "$SRC_APP" in
  /Applications/* | "$(eval echo "~$(id -un)")"/Applications/*) ;;
  *)
    REAL=$(eval echo "~$(id -un)")
    name=dev_build_refuses_the_real_home
    HOME="$REAL" CFFIXED_USER_HOME="$REAL" "$SRC_APP/Contents/MacOS/FruityMods" list > /dev/null 2> "$T/err"; code=$?
    ok test "$code" = 70 -a -n "$(grep "isn't the installed Fruity Mods.app" "$T/err")"
    name=dev_build_refuses_the_real_support_folder
    FLMODS_SUPPORT_DIR="$REAL/Library/Application Support/Fruity Mods" "$SRC_APP/Contents/MacOS/FruityMods" list > /dev/null 2>&1
    ok test $? = 70 ;;
esac

name=install_unknown_fails; "$FM" install nope > /dev/null 2> "$T/err"; ok test $? = 1 -a "$(wc -l < "$T/err" | tr -d ' ')" = 1

# A nightly mod: a new install needs --nightly or Nightly mods on; once installed it stays, whatever the setting.
"$FM" remove ara > /dev/null 2>&1
name=setup_with_nightly_refused; "$FM" setup --with ara,sync > /dev/null 2> "$T/err"; code=$?
ok test "$code" = 1 -a "$(wc -l < "$T/err" | tr -d ' ')" = 1 -a ! -e "$SUPPORT/mods/ara" -a ! -e "$SUPPORT/mods/sync"
name=setup_with_nightly_says_why
ok grep -q "^FruityMods setup: sync is a nightly mod, still in development: add --nightly, or turn on Nightly mods in the app's Settings$" "$T/err"
name=setup_with_released_only; "$FM" setup --with ara > /dev/null 2>&1; ok test $? = 0 -a -f "$SUPPORT/mods/ara/mod.json"
name=install_nightly_refused; "$FM" install sync > /dev/null 2> "$T/err"; code=$?
ok test "$code" = 1 -a "$(wc -l < "$T/err" | tr -d ' ')" = 1 -a ! -e "$SUPPORT/mods/sync" -a -n "$(grep "add --nightly" "$T/err")"
name=install_nightly_with_flag; "$FM" install sync --nightly > /dev/null 2>&1; ok test $? = 0 -a -f "$SUPPORT/mods/sync/mod.json"
name=setup_with_installed_nightly; "$FM" setup --with sync > /dev/null 2>&1; ok test $? = 0 -a -f "$SUPPORT/mods/sync/mod.json"
name=nightly_setting_still_off; ok test -z "$(grep app.nightly "$SUPPORT/settings.json")"
name=setup_nightly_turns_it_on; "$FM" setup --nightly > /dev/null 2>&1; ok grep -q '"app.nightly" : true' "$SUPPORT/settings.json"
"$FM" remove sync > /dev/null 2>&1
name=install_nightly_with_the_setting; "$FM" install sync > /dev/null 2>&1; ok test $? = 0 -a -f "$SUPPORT/mods/sync/mod.json"
"$FM" list --json > "$T/out" 2> /dev/null
name=list_json_channel; ok test "$(json 'sorted((m["id"], m["channel"]) for m in d["mods"])')" = "[('ara', ''), ('sync', 'nightly')]"

# A second dist: the same app with another platform commit and another ARA.
mkdir -p "$T/dist2/stage"
make_app "$T/dist2/stage/Fruity Mods.app" 2222222 "ara two"
(cd "$T/dist2/stage" && ditto -c -k --keepParent "Fruity Mods.app" "$T/dist2/FruityMods-0.1.0-macos-arm64.zip")
SHA=$(shasum -a 256 "$T/dist2/FruityMods-0.1.0-macos-arm64.zip" | cut -d ' ' -f 1)
printf '{"catalog": 1, "updated": "2026-12-08T06:00:00Z", "app": {"version": "0.1.0", "commit": "2222222", "macos_min": "13.0", "abi": "0.2", "fl_builds": [], "url": "FruityMods-0.1.0-macos-arm64.zip", "sha256": "%s", "size": 0}, "mods": [{"id": "ara", "name": "ARA", "version": "0.1.0", "source": "bundled"}]}\n' "$SHA" > "$T/dist2/catalog.json"
name=update_from_dist; "$FM" update --from "$T/dist2" > "$T/out" 2>&1; ok test $? = 0
"$FM" list --json > "$T/out" 2> /dev/null
name=update_platform_follows; ok test "$(json 'd["platform"]["commit"]')" = 2222222
name=update_ara_follows; ok test "$(cat "$SUPPORT/mods/ara/ara.dylib")" = "ara two"
name=update_app_replaced; ok grep -q "platform 2222222" "$APP/Contents/Resources/platform/fruitymods.dylib"
name=update_again_nothing; "$FM" update --from "$T/dist2" > "$T/out" 2>&1; ok grep -q "up to date" "$T/out"

name=uninstall_keeps_settings
"$FM" uninstall > /dev/null 2>&1
ok test -f "$SUPPORT/settings.json" -a ! -e "$SUPPORT/platform" -a ! -e "$SUPPORT/mods" -a ! -e "$SUPPORT/state" -a ! -e "$APP"
name=uninstall_purge_leaves_nothing
make_app "$APP" 1111111 "ara one"
"$FM" uninstall --purge > /dev/null 2>&1
ok test ! -e "$SUPPORT" -a ! -e "$HOME/Library/Logs/Fruity Mods" -a ! -e "$APP"

echo "app cli: $pass passed, $fail failed"
[ "$fail" = 0 ]
