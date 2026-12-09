#!/bin/sh
# Checks that every FLM function a mod's dylib calls is exported by the platform's dylib: else the loader's dlopen
# refuses the mod.
# Usage: tests/native/mod_imports.sh <mod.dylib> <fruitymods.dylib>
# Prints PASS, or FAIL with the missing functions and exit status 1.
mod="$1"; core="$2"
calls=$(nm -u "$mod" | grep '^_FLM' | sort -u)
exports=$(nm -gU "$core" | awk '{print $3}' | sort -u)
missing=$(printf '%s\n' "$calls" | while read -r s; do
  [ -n "$s" ] && ! printf '%s\n' "$exports" | grep -qx "$s" && echo "$s"
done)
if [ -n "$missing" ]; then
  echo "FAIL $(basename "$mod") calls what $(basename "$core") doesn't export:" $missing
  exit 1
fi
echo "PASS $(basename "$core") exports the $(printf '%s\n' "$calls" | grep -c .) FLM functions $(basename "$mod") calls"
