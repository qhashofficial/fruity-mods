#!/bin/bash
# The RTTI map of one supported FL build (tools/rtti_map.py) from the FL Studio app on this Mac with that build and the
# engine its anchors file names. FL is only read. Usage: tools/platform_map.sh <build> <out.tsv>
# Env: FLMODS_FL_APPS (colon-separated apps), else the FL Studio apps in /Applications, ~/Applications and Spotlight's.
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PYTHON=${PYTHON:-/opt/homebrew/bin/python3.12}
build=$1 out=$2
sha=$(plutil -extract engine_sha256 raw -o - "$ROOT/platform/anchors/$build.json")
candidates() {
  if [ -n "${FLMODS_FL_APPS:-}" ]; then tr ':' '\n' <<< "$FLMODS_FL_APPS"; return; fi
  for a in /Applications/FL\ Studio*.app "$HOME"/Applications/FL\ Studio*.app; do [ -d "$a" ] && echo "$a"; done
  mdfind "kMDItemCFBundleIdentifier == 'com.image-line.flstudio'" 2> /dev/null || true
}
while IFS= read -r app; do
  engine="$app/Contents/Libs/FLEngine_x64.dylib"
  [ -f "$engine" ] && [ "$(plutil -extract CFBundleVersion raw -o - "$app/Contents/Info.plist" 2> /dev/null)" = "$build" ] || continue
  [ "$(shasum -a 256 "$engine" | cut -d ' ' -f 1)" = "$sha" ] || continue
  mkdir -p "$(dirname "$out")"
  "$PYTHON" "$ROOT/tools/rtti_map.py" "$engine" -o "$out.new" && mv -f "$out.new" "$out"
  exit 0
done < <(candidates)
echo "platform_map.sh: no FL Studio $build with the engine of platform/anchors/$build.json on this Mac (FLMODS_FL_APPS=<app>)" >&2
exit 1
