#!/bin/bash
# A release in <out dir>: FruityMods-<version>-macos-arm64.zip (Fruity Mods.app with the platform and the
# first-party mods inside), its .sha256, catalog.json and get.sh with the version and the repository filled in.
# Usage: tools/make_dist.sh <Fruity Mods.app> <out dir> <owner/name>
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP=$1 OUT=$2 REPO=$3
VERSION=$(tr -d ' \n' < "$ROOT/VERSION")
NAME="FruityMods-$VERSION-macos-arm64"
RES="$APP/Contents/Resources"
[ -f "$RES/platform/platform.json" ] && [ -f "$RES/platform/fruitymods.dylib" ] || { echo "make_dist.sh: no platform in $APP" >&2; exit 1; }
rm -rf "$OUT" && mkdir -p "$OUT"
ditto -c -k --norsrc --noextattr --keepParent "$APP" "$OUT/$NAME.zip"
(cd "$OUT" && shasum -a 256 "$NAME.zip" > "$NAME.zip.sha256")
/usr/bin/python3 - "$RES" "$OUT" "$NAME.zip" <<'PY'
import datetime, glob, hashlib, json, os, sys
res, out, zipname = sys.argv[1:4]
platform = json.load(open(os.path.join(res, "platform", "platform.json")))
data = open(os.path.join(out, zipname), "rb").read()
mods = []
for path in sorted(glob.glob(os.path.join(res, "mods", "*", "mod.json"))):
    m = json.load(open(path))
    mods.append({k: m[k] for k in ("id", "name", "version", "description", "channel") if k in m} | {"source": "bundled"})
catalog = {"catalog": 1, "updated": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
           "app": {"version": platform["version"], "commit": platform.get("commit", ""), "macos_min": platform.get("macos_min", "13.0"),
                   "abi": platform.get("abi", ""), "fl_builds": platform.get("fl_builds", []), "url": zipname,
                   "sha256": hashlib.sha256(data).hexdigest(), "size": len(data)},
           "mods": mods}
open(os.path.join(out, "catalog.json"), "w").write(json.dumps(catalog, indent=2) + "\n")
PY
sed -e "s|@VERSION@|$VERSION|g" -e "s|@REPO@|$REPO|g" "$ROOT/installer/get.sh" > "$OUT/get.sh"
chmod +x "$OUT/get.sh"
ls -l "$OUT"
