#!/bin/bash
# Native tests: builds and runs the pure logic tests, then runs the fake FL once per scenario. build/test/OsxFL, the
# fake FL, gets build/platform/fruitymods.dylib through DYLD_INSERT_LIBRARIES and talks to build/test/peer, a fake FL
# script, over test MIDI ports "FL Mods Test <pid>-<scenario>" (never "FL Mods", so the real FL script is never
# reached). Every process is started here and stopped by its own PID; logs and settings go to a temp dir.
# Usage: tests/native/run.sh   (make test-native, which first builds the platform, the mods and Sync's test build)
# Env: PYTHON (default /opt/homebrew/bin/python3.12). Prints PASS/FAIL lines, then a total; exit status 0 when all pass.
cd "$(dirname "$0")/../.." || exit 1
# The tests' MIDI ports make a running FL Studio re-init its scripts: they run with FL closed.
if pgrep -f "/FL Studio[^/]*[.]app/Contents/MacOS/OsxFL" > /dev/null; then echo "native: quit FL Studio first" >&2; exit 75; fi
PYTHON=${PYTHON:-/opt/homebrew/bin/python3.12}
mkdir -p build/test
INC="-I platform/core -I platform/hook -I platform/fl -I platform/ui -I platform/dev -I sdk/include -I mods/sync -I mods/ara"
DYLIB=build/platform/fruitymods.dylib
SYNC=build/test/mods/sync/sync.dylib   # Sync with its symbols visible (make build/test/mods/sync/sync.dylib)
# The fake FL: its own scenarios and each mod's (mods/*/tests/host_*.m, if any), with an Info.plist naming FL's build.
clang -arch arm64 -fobjc-arc -Wall -Werror $INC -I tests/native -framework Cocoa -framework CoreMIDI -sectcreate __TEXT __info_plist tests/native/host.plist \
  -o build/test/OsxFL tests/native/host.m tests/native/host_platform.m $(ls mods/*/tests/host_*.m 2>/dev/null) || exit 1
clang -arch arm64 -fobjc-arc -Wall -Werror -framework Foundation -framework CoreMIDI -o build/test/peer tests/native/peer.m || exit 1
cp build/test/OsxFL build/test/NotFL
# Pure logic tests load the platform (and Sync's tests Sync) through their relative install names: run from here.
clang -arch arm64 -fobjc-arc -Wall -Werror $INC -framework Foundation -o build/test/logic mods/sync/tests/logic.m $DYLIB $SYNC || exit 1
clang -arch arm64 -fobjc-arc -Wall -Werror $INC -framework Foundation -o build/test/undo_logic tests/native/undo_logic.m $DYLIB $SYNC || exit 1
clang -arch arm64 -fobjc-arc -Wall -Werror $INC -framework Foundation -o build/test/platform_logic tests/native/platform_logic.m $DYLIB || exit 1
clang -arch arm64 -fobjc-arc -Wall -Werror $INC -framework Foundation -o build/test/overlay_logic mods/sync/tests/overlay_logic.m $DYLIB $SYNC || exit 1
clang -arch arm64 -fobjc-arc -Wall -Werror $INC -framework Foundation -o build/test/unsync_logic mods/sync/tests/unsync_logic.m $DYLIB $SYNC || exit 1
clang -arch arm64 -fobjc-arc -Wall -Werror $INC -framework Foundation -o build/test/instr_logic mods/sync/tests/instr_logic.m $DYLIB $SYNC || exit 1
clang -arch arm64 -fobjc-arc -Wall -Werror $INC -framework Foundation -o build/test/pattern_logic mods/sync/tests/pattern_logic.m $DYLIB $SYNC || exit 1
clang -arch arm64 -fobjc-arc -Wall -Werror $INC -framework Foundation -o build/test/chain_logic mods/sync/tests/chain_logic.m $DYLIB $SYNC || exit 1
clang -arch arm64 -fobjc-arc -Wall -Werror $INC -framework Cocoa -o build/test/mods_view tests/native/mods_view.m $DYLIB || exit 1
# The Splice mod's pure decisions: its own source alone, nothing of FL or the platform.
clang -arch arm64 -fobjc-arc -Wall -Werror -I mods/splice -framework Foundation -o build/test/splice_logic mods/splice/tests/logic.m mods/splice/splice_logic.m || exit 1
# Its Audio Unit host against Apple's DLS synth: no device opened, no window shown.
clang -arch arm64 -fobjc-arc -Wall -Werror -I mods/splice -framework Cocoa -framework AudioToolbox -o build/test/splice_au_host mods/splice/tests/au_host_test.m mods/splice/au_host.m mods/splice/splice_logic.m || exit 1
# Its container view: the key hand-over to the host window and the mouse-over callback, in a window never shown.
clang -arch arm64 -fobjc-arc -Wall -Werror -I mods/splice -framework Cocoa -o build/test/splice_container mods/splice/tests/container_test.m mods/splice/container_view.m || exit 1
# Its filter on FL's cursor pointer, against stand-ins for MacVcl's two functions.
clang -arch arm64 -fobjc-arc -Wall -Werror -I mods/splice -framework Cocoa -o build/test/splice_cursor mods/splice/tests/cursor_test.m mods/splice/fl_cursor.m || exit 1
# Its mark: the mask from an image made in memory, the tint, FL's tab layout port. No FL, no file.
clang -arch arm64 -fobjc-arc -Wall -Werror -I mods/splice -framework Foundation -framework CoreGraphics -framework ImageIO -o build/test/splice_logo mods/splice/tests/logo_test.m mods/splice/logo_mask.m || exit 1
# The mods scenario's fake mod: a dylib on the public SDK, linked against nothing of ours, like a third party's.
clang -arch arm64 -dynamiclib -Wall -Werror -fvisibility=hidden -I sdk/include -o build/test/fakemod.dylib tests/native/fakemods/fake.c || exit 1
tmp=$(mktemp -d "${TMPDIR:-/tmp}/flmods-test.XXXXXX") || exit 1
trap 'rm -rf "$tmp"' EXIT

# The script's own encoding of a message with every kind of escape, for the byte-for-byte check.
TEST_PY_HEX=$(PYTHONPATH=tools/dev/script "$PYTHON" -c 'from flmods.protocol import encode
print(encode({"a": 1, "name": "Bas ü 🥁 /\"\\\t\x01\x7f"}).hex())') || exit 1
export TEST_PY_HEX

passed=0
failed=0

# run <scenario> <peer mode|none> [VAR=value ...]: one fake FL (and peer) with fresh log and support
# dirs; $SETTINGS_FILE, when set, is the settings.json the fake FL starts with.
run() {
  local scenario=$1 mode=$2 host=build/test/OsxFL peer="" status
  shift 2
  local dir="$tmp/$scenario" port="FL Mods Test $$-$scenario"
  mkdir -p "$dir/log" "$dir/support"
  [ -n "$SETTINGS_FILE" ] && printf '%s' "$SETTINGS_FILE" > "$dir/support/settings.json"
  case "$scenario" in  # Sync installed as a mod, except where the platform runs alone
    guard | plain | noports | engine | quit | exit | settings_edges | keys_plugin | open_hook) ;;
    *) mkdir -p "$dir/support/mods" && cp -R build/test/mods/sync "$dir/support/mods/sync" ;;
  esac
  [ "$scenario" = radial ] && cp -R build/mods/radial "$dir/support/mods/radial"
  if [ "$scenario" = backup ]; then  # a project the app opens with mods, with spaces, a quote and non-ASCII letters
    mkdir -p "$dir/projects/a b"
    printf 'FLhd project bytes' > "$dir/projects/a b/Ünï \"q\".flp"
    set -- "$@" "FLMODS_OPEN_PROJECT=$dir/projects/a b/Ünï \"q\".flp"
  fi
  if [ "$scenario" = engine ]; then  # FL's engine: an empty dylib by FL's name and a map that matches it; a mod that fails
    mkdir -p "$dir/engine" "$dir/maps" "$dir/support/mods/fake" "$dir/support/mods/fails"
    printf 'int flengine_fake;\n' > "$dir/engine/e.c"
    clang -arch arm64 -dynamiclib -o "$dir/engine/FLEngine_x64.dylib" "$dir/engine/e.c" || return
    printf '# build=26.2.0.5708 sha256=%s\n' "$(shasum -a 256 "$dir/engine/FLEngine_x64.dylib" | cut -d ' ' -f 1)" > "$dir/maps/26.2.0.5708.tsv"
    for m in fake fails; do
      cp build/test/fakemod.dylib "$dir/support/mods/$m/$m.dylib"
      printf '{"manifest": 1, "id": "%s", "name": "%s", "version": "1.0.0", "api": "0.2", "settings": [{"key": "%s.flag", "label": "Flag", "type": "bool", "default": true}]}' $m $m $m > "$dir/support/mods/$m/mod.json"
    done
    set -- "$@" "TEST_ENGINE=$dir/engine/FLEngine_x64.dylib" "FLMODS_MAP_DIR=$dir/maps"
  fi
  if [ "$scenario" = open_hook ]; then  # FL's engine with FL's open of a file, and the anchors file naming it
    mkdir -p "$dir/engine" "$dir/anchors"
    clang -arch arm64 -dynamiclib -o "$dir/engine/FLEngine_x64.dylib" tests/native/fake_engine.c || return
    local off; off=$(nm "$dir/engine/FLEngine_x64.dylib" | awk '$3 == "_fake_open" {print $1}')
    printf '{"build": "26.2.0.5708", "engine_sha256": "%s", "items": {"project_open_ui": {"kind": "function", "offset": "0x%s", "signature": "%s"}}}' \
      "$(shasum -a 256 "$dir/engine/FLEngine_x64.dylib" | cut -d ' ' -f 1)" "$off" \
      "$(xxd -s "0x$off" -l 16 -p "$dir/engine/FLEngine_x64.dylib")" > "$dir/anchors/26.2.0.5708.json"
    set -- "$@" "TEST_ENGINE=$dir/engine/FLEngine_x64.dylib" "FLMODS_ANCHORS_DIR=$dir/anchors"
  fi
  if [ "$scenario" = mods ] || [ "$scenario" = runstate ]; then  # a mod that loads and one made for another FL build
    mkdir -p "$dir/support/mods/fake" "$dir/support/mods/old"
    cp build/test/fakemod.dylib "$dir/support/mods/fake/fake.dylib"
    cat > "$dir/support/mods/fake/mod.json" <<'JSON'
{"manifest": 1, "id": "fake", "name": "Fake mod", "version": "1.2.0", "description": "A mod for the tests.", "api": "0.2",
 "settings": [{"key": "fake.flag", "label": "A flag", "type": "bool", "default": true, "help": "Help of the flag."},
              {"key": "fake.mode", "label": "A mode", "type": "choice", "default": "a", "options": [["a", "first"], ["b", "second"]],
               "help": "Help of the mode."}]}
JSON
    printf '%s' '{"manifest": 1, "id": "old", "name": "Old mod", "version": "0.3.0", "api": "0.2", "fl_builds": ["25.1.0.1000"]}' > "$dir/support/mods/old/mod.json"
  fi
  [ "$scenario" = guard ] && host=build/test/NotFL
  env "$@" FLMODS_MIDI_NAME="$port" FLMODS_LOG_DIR="$dir/log" FLMODS_SUPPORT_DIR="$dir/support" \
    TEST_PEER_OUT="$dir/peer.out" DYLD_INSERT_LIBRARIES="$PWD/$DYLIB" \
    "$host" "$scenario" > "$dir/host.out" 2>&1 &
  local host_pid=$!
  if [ "$scenario" = settings_external ]; then  # another program's write, once the fake FL has read its settings
    ( for _ in $(seq 100); do [ -f "$dir/support/ready" ] && break; sleep 0.05; done
      "$PYTHON" - "$dir/support/settings.json" <<'PY'
import json, os, sys
path = sys.argv[1]
values = json.load(open(path)) if os.path.exists(path) else {}  # FL writes nothing until a setting changes
values.update({"x.y": 1, "log_level": "debug"})
open(path + ".new", "w").write(json.dumps(values))
os.replace(path + ".new", path)
PY
    ) &
  fi
  if [ "$mode" != none ]; then
    FLMODS_MIDI_NAME="$port" build/test/peer "$mode" > "$dir/peer.out" 2>&1 &
    peer=$!
  fi
  # The host stops itself after 15 s; this covers a hang before its main() runs. Stopping the
  # watchdog stops its sleep too.
  ( trap 'kill $sleeper; exit' TERM; sleep 30 & sleeper=$!; wait $sleeper; kill "$host_pid" ) >/dev/null 2>&1 &
  local watchdog=$!
  wait "$host_pid"
  status=$?
  kill "$watchdog" 2>/dev/null
  wait "$watchdog" 2>/dev/null
  if [ -n "$peer" ]; then
    kill "$peer" 2>/dev/null
    wait "$peer" 2>/dev/null
  fi
  echo "== $scenario"
  cat "$dir/host.out"
  if grep -q 'is implemented in both' "$dir/host.out"; then echo "FAIL an Objective-C class is in two images" | tee -a "$dir/host.out"; fi
  passed=$((passed + $(grep -c '^PASS' "$dir/host.out")))
  failed=$((failed + $(grep -c '^FAIL' "$dir/host.out")))
  if [ "$status" -ne 0 ]; then
    grep -q '^FAIL' "$dir/host.out" || { echo "FAIL fake FL exited with status $status"; failed=$((failed + 1)); }
    echo "-- fruitymods.log"; cat "$dir/log/fruitymods.log" 2>/dev/null
    [ -n "$peer" ] && { echo "-- peer"; cat "$dir/peer.out"; }
  fi
}

for pure in platform_logic logic undo_logic overlay_logic unsync_logic instr_logic pattern_logic chain_logic mods_view splice_logic splice_au_host splice_container splice_cursor splice_logo; do
  echo "== $pure"
  mkdir -p "$tmp/$pure-support"
  FLMODS_LOG_DIR="$tmp/$pure-log" FLMODS_SUPPORT_DIR="$tmp/$pure-support" build/test/$pure > "$tmp/$pure.out" 2>&1
  status=$?
  cat "$tmp/$pure.out"
  passed=$((passed + $(grep -c '^PASS' "$tmp/$pure.out")))
  failed=$((failed + $(grep -c '^FAIL' "$tmp/$pure.out")))
  if [ "$status" -ne 0 ] && ! grep -q '^FAIL' "$tmp/$pure.out"; then
    echo "FAIL $pure tests exited with status $status"
    failed=$((failed + 1))
  fi
done

run guard none
run hello normal FLMODS_DEV=1
run timeout late FLMODS_DEV=1
run stale nohello FLMODS_DEV=1
run restart restart FLMODS_DEV=1
run selftest split FLMODS_DEV=1 FLMODS_SELFTEST=echo
run settings none
run mods none
run keys none
run menu none
run strip_rule none
run noports none
run plain none
run radial none
run backup none
run open_request none
run settings_external none
run runstate none
run engine none
run open_hook none
run settings_edges none
run keys_plugin none
run quit none
run exit none
if ls "$tmp/exit/support/state/run/"*.json > /dev/null 2>&1; then
  echo "FAIL FL's exit() leaves its run-state file"; failed=$((failed + 1))
else
  echo "PASS FL's exit() removes its run-state file"; passed=$((passed + 1))
fi
SETTINGS_FILE='{not json' run corrupt none
SETTINGS_FILE='{"ableton_mode": true, "bus_color": 5, "future_option": 7,
  "shortcuts": {"create_bus": "ctrl+b", "future_cmd": "ctrl+f"}}' run unknown none

echo "native: $passed passed, $failed failed"
[ "$failed" -eq 0 ]
