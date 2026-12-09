#!/bin/bash
# The platform's boundaries: no platform file imports a mod's header, no mod imports another mod's header, no source
# file under platform/ or mods/ passes 800 lines (tests excluded), FL's offsets, paint boxes and vector renderer each
# stay in their one place, and the built dylibs, when make has built them, export and call only what they may.
# Usage: tests/boundaries.sh   (make test-boundary). Prints PASS/FAIL lines; exit status = number of failures.
cd "$(dirname "$0")/.." || exit 1
failed=0
check() {  # check <what> <offending lines>
  if [ -z "$2" ]; then echo "PASS $1"; else echo "FAIL $1:"; printf '%s\n' "$2" | sed 's/^/  /'; failed=$((failed + 1)); fi
}
sources() { find "$@" -type f \( -name '*.m' -o -name '*.h' \) -not -path '*/tests/*' 2>/dev/null; }
# A header named by an #import "x.h" in `file` that exists under `owner` and nowhere in `allowed`.
foreign() {  # foreign <file> <owner dirs...> -- <allowed dirs...>
  local file=$1; shift
  local owner=() allowed=()
  while [ "$1" != -- ]; do owner+=("$1"); shift; done; shift
  allowed=("$@")
  sed -n 's/^#import "\([^"]*\)".*/\1/p' "$file" | while read -r h; do
    [ -n "$(sources "${allowed[@]}" | grep -m1 "/$h\$")" ] && continue
    [ -n "$(sources "${owner[@]}" | grep -m1 "/$h\$")" ] && echo "$file imports $h"
  done
}

out=$(for f in $(sources platform); do foreign "$f" mods -- platform sdk/include; done)
check "no platform file imports a mod's header" "$out"

out=$(for m in mods/*/; do
  m=${m%/}
  others=$(ls -d mods/*/ | sed 's:/$::' | grep -vx "$m")
  for f in $(sources "$m"); do foreign "$f" $others -- "$m" platform sdk/include; done
done)
check "no mod imports another mod's header" "$out"

out=$(for f in $(sources platform mods); do n=$(wc -l < "$f"); [ "$n" -gt 800 ] && echo "$f: $n lines"; done)
check "no source file under platform/ or mods/ passes 800 lines" "$out"

# Functions the platform dropped stay out of its exports: driving FL through its own menus (…ByMenu), opening undo
# groups on FL's own entries, and knob and menu helpers nothing called.
if [ -f build/platform/fruitymods.dylib ]; then
  out=$(nm -gU build/platform/fruitymods.dylib | awk '{print $NF}' |
    grep -E '^_(FLMUndoBeginOnFLEntry|FLMUndoGroupOpen|FLMMenuAddChecked|FLMKnobDraw|FLMSlotKnobDraw|FLM[A-Za-z]*ByMenu)$')
  check "the platform has none of the removed old-path functions" "$out"
fi

# FL's offsets live in the anchors files, one per FL build: none written into the platform's code. Dev commands
# (platform/dev) are exempt.
offsets='(\(uint8_t \*\)[^;]*\+ 0x[0-9a-fA-F]{2,}|AT\([^,]+, 0x[0-9a-fA-F]+|\[0x[0-9a-fA-F]+ / 8\]|NSInteger [gk][A-Za-z]+ = 0x|int k[A-Za-z]+\[\] = \{0x)'
out=$(grep -nE "$offsets" platform/core/*.m platform/hook/*.m platform/fl/*.m platform/ui/*.m | grep -vE '^[^:]+:[0-9]+:\s*//')
check "no FL offset in the platform's code outside the anchors files" "$out"

# One implementation of FL's paint box and canvas: only fl_paint.m makes boxes; no anchors file holds a second set of
# FL's drawing functions under another prefix.
# Splice's host panel makes FL's TVectorPanel, a control holding a native view (no paint box, no canvas).
out=$(grep -lE 'paintbox_vmt|vmt_create' $(sources platform mods) | grep -v -e '^platform/fl/fl_paint.m$' -e '^mods/splice/host_panel.m$'
      grep -lE '"(paint|radial)\.[a-z_]+": \{' platform/anchors/*.json mods/*/anchors/*.json 2> /dev/null)
check "FL's paint boxes are made in fl_paint.m alone" "$out"

# FL's vector renderer (the Agg2D interface on a paint bitmap) is called in fl_vector.m alone.
out=$(grep -lE '"dib_vector|"vector_[a-z_]+"' $(sources platform mods) | grep -v '^platform/fl/fl_vector.m$')
check "FL's vector renderer is called in fl_vector.m alone" "$out"

# Built mods (make mods): each exports fm_mod_main and nothing else but its Objective-C classes; a first-party mod calls
# nothing the platform doesn't export (else the loader's dlopen refuses it).
for lib in build/mods/*/*.dylib; do
  [ -f "$lib" ] || continue
  out=$(nm -gU "$lib" | awk '{print $NF}' | grep -v -e '^_OBJC_' -e '^_fm_mod_main$')
  check "$lib exports fm_mod_main only" "$out"
  if grep -q internal_abi "$(dirname "$lib")/mod.json"; then
    tests/native/mod_imports.sh "$lib" build/platform/fruitymods.dylib | grep -q '^PASS' || {
      echo "FAIL $lib calls functions the platform doesn't export:"; tests/native/mod_imports.sh "$lib" build/platform/fruitymods.dylib | sed 's/^/  /'
      failed=$((failed + 1)); continue; }
    echo "PASS $lib calls only functions the platform exports"
  fi
done

echo "boundaries: $failed failed"
exit "$failed"
