#!/bin/bash
# Screenshots of every screen for app/README.md, into app/docs/screenshots/, drawn by the built app itself
# (FRUITYMODS_SNAPSHOT) in a demo home: a fake FL Studio, a demo platform and mods, recent projects, backups and a log,
# all in a temporary folder. The fake FL Studio and the build folder sit inside the demo home, so every path the
# window shows starts with ~ and no temporary path gets into a screenshot. The real support folder, FL Studio and its
# settings are never touched; the open tool is /usr/bin/true, so nothing can be launched. Prints each picture's
# path.
# Usage: app/tools/screenshots.sh [<Fruity Mods.app>]   (default build/Fruity Mods.app; make app first)
set -eu
cd "$(dirname "$0")/../.."
APP="$(cd "$(dirname "${1:-build/Fruity Mods.app}")" && pwd)/$(basename "${1:-build/Fruity Mods.app}")"
OUT="$PWD/app/docs/screenshots"
S=$(mktemp -d "${TMPDIR:-/tmp}/fruitymods-demo.XXXXXX") && S=$(cd "$S" && pwd)
trap 'rm -rf "$S"' EXIT
H="$S/home"
REAL_HOME=$(eval echo "~$(id -un)")   # cfprefsd keeps preferences in the account's home whatever $HOME says
DIST="$H/Dev/fruity-mods/build/dist"
mkdir -p "$H/Applications" "$S/bundle/platform" "$DIST" "$OUT"
export HOME="$H" CFFIXED_USER_HOME="$H" FLMODS_SEARCH_DIRS="$H/Applications" FLMODS_APPS_DIR="$H/Applications" \
  FLMODS_BUNDLE_DIR="$S/bundle" FLMODS_FL_REG="$S/reg.xml" FLMODS_OPEN_TOOL=/usr/bin/true
unset FLMODS_SUPPORT_DIR FLMODS_LOG_DIR
SUPPORT="$H/Library/Application Support/Fruity Mods"
FM="$APP/Contents/MacOS/FruityMods"
COMMIT=$(git rev-parse --short HEAD)

# A fake FL Studio and a platform that supports it.
FL="$H/Applications/FL Studio 2026.app"
mkdir -p "$FL/Contents/Libs"
printf 'demo engine' > "$FL/Contents/Libs/FLEngine_x64.dylib"
printf '<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>com.image-line.flstudio</string><key>CFBundleVersion</key><string>26.2.0.5708</string></dict></plist>\n' > "$FL/Contents/Info.plist"
ENGINE=$(shasum -a 256 "$FL/Contents/Libs/FLEngine_x64.dylib" | cut -d ' ' -f 1)
cat > "$S/bundle/platform/platform.json" <<EOF
{"version": "0.1.0", "commit": "$COMMIT", "abi": "0.2", "internal_abi": "3f9a1c2b7d4e", "macos_min": "13.0",
 "fl_builds": [{"build": "26.2.0.5708", "engine_sha256": "$ENGINE"}],
 "settings": [{"key": "platform.backup_on_open", "label": "Back up projects when they are opened", "type": "bool", "default": true,
               "help": "FL Studio with mods copies a project before opening it. A failed copy never stops the project from opening."},
              {"key": "platform.backup_keep", "label": "Backups kept per project", "type": "choice", "default": "10",
               "options": [["5", "5"], ["10", "10"], ["25", "25"], ["50", "50"], ["0", "All"]]},
              {"key": "log_level", "label": "Log detail", "type": "choice", "default": "info",
               "options": [["info", "Normal"], ["debug", "Detailed, for finding problems"]]}]}
EOF
printf 'demo' > "$S/bundle/platform/fruitymods.dylib"
mod() {  # mod <id> <json>
  mkdir -p "$S/bundle/mods/$1"
  printf '%s\n' "$2" > "$S/bundle/mods/$1/mod.json"
  printf 'demo' > "$S/bundle/mods/$1/$1.dylib"
}
mod sync '{"manifest": 1, "id": "sync", "name": "Sync Workflow", "version": "0.1.0", "channel": "nightly", "commit": "'"$COMMIT"'", "api": "0.2", "internal_abi": "3f9a1c2b7d4e", "order": 10, "author": "Fruity Mods",
 "description": "Playlist track N plays through mixer track N. Channel groups, volume and pan knobs and meters on the track headers, the chain panel, and names and colors kept in step between the Playlist and the mixer.",
 "settings": [{"key": "ableton_mode", "label": "Sync mode", "type": "bool", "default": true, "help": "Playlist tracks and mixer channels stay in step: track N plays on mixer track N."},
              {"key": "chain_panel", "label": "Chain panel", "type": "bool", "default": true, "help": "The selected track'"'"'s mixer effects, shown in the Playlist."},
              {"key": "header_knobs", "label": "Track knobs", "type": "bool", "default": true, "help": "Volume, pan and stereo separation on the Playlist'"'"'s track headers."},
              {"key": "bus_color", "label": "Bus color", "type": "color", "default": "#5FA8D3", "help": "The color of a new bus."},
              {"key": "bus_dock", "label": "Bus in the mixer", "type": "choice", "default": "middle", "options": [["middle", "In order"], ["left", "Dock left"], ["right", "Dock right"]]},
              {"type": "section", "label": "Shortcuts", "help": "ctrl+<key> or ctrl+shift+<key>"},
              {"key": "shortcuts/create_bus", "label": "Create channel group", "type": "shortcut", "default": "ctrl+g"}]}'
mod ara '{"manifest": 1, "id": "ara", "name": "ARA2 Support", "version": "0.1.0", "commit": "'"$COMMIT"'", "api": "0.2", "internal_abi": "3f9a1c2b7d4e", "order": 20, "author": "Fruity Mods",
 "description": "Edit audio clips in an ARA plug-in such as Melodyne: the plug-in on a mixer track edits every audio clip that plays through it, at its place in the Playlist."}'
mod radial '{"manifest": 1, "id": "radial", "name": "Radial Tools", "version": "0.1.0", "api": "0.2", "order": 30, "author": "Fruity Mods",
 "description": "Ctrl + middle mouse button opens a ring of FL Studio'"'"'s tools at the pointer; move and release to pick one.",
 "settings": [{"key": "radial.trigger", "label": "Opens with", "type": "choice", "default": "ctrl+middle", "options": [["ctrl+middle", "Ctrl + middle button"], ["middle", "Middle button"]]}]}'

# Installed as the installer would: platform, Sync (nightly) and ARA, Local build channel; a newer build in the catalog
# afterwards.
printf '{"catalog": 1, "updated": "2026-12-08T06:00:00Z", "app": {"version": "0.1.0", "commit": "%s", "url": "FruityMods-0.1.0-macos-arm64.zip", "sha256": "aaaa", "size": 0}, "mods": []}\n' "$COMMIT" > "$DIST/catalog.json"
"$FM" setup --fl "$FL" --with sync,ara --nightly --catalog "$DIST" > /dev/null
printf '{"catalog": 1, "updated": "2026-12-08T09:30:00Z", "app": {"version": "0.1.0", "commit": "9c41e07", "url": "FruityMods-0.1.0-macos-arm64.zip", "sha256": "bbbb", "size": 0}, "mods": []}\n' > "$DIST/catalog.json"

# Recent projects: FL's own list and the platform's journal, with a few backups.
P="$H/Music/FL Projects"
songs=("Night Drive" "Basement Tape 3" "Sunday Keys" "Ünder the Bridge (vox edit)" "Club Mix 128" "Sketch 0412")
{
  printf '<?xml version="1.0" encoding="utf-8"?>\n<XMLReg><Key Name="Key1"><Key Name="HKEY_CURRENT_USER"><Key Name="Software"><Key Name="Image-Line"><Key Name="FL Studio 26"><Key Name="MRU">\n'
  for i in "${!songs[@]}"; do printf '<Value Name="%d" Type="2">%s/%s.flp</Value>\n' "$i" "$P" "${songs[i]}"; done
  printf '</Key></Key></Key></Key></Key></Key></XMLReg>\n'
} > "$S/reg.xml"
now=$(date -u +%s)
iso() { date -u -r "$1" +%Y-%m-%dT%H:%M:%SZ; }
backup() {  # backup <song> <count>
  local path="$P/$1.flp" dir
  dir="$SUPPORT/Project Backups/$1 $(printf %s "$path" | shasum -a 256 | cut -c1-8)"
  mkdir -p "$dir"
  for ((k = 0; k < $2; k++)); do printf 'flp' > "$dir/$(date -r $((now - k * 86400 - 3600)) '+%Y-%m-%d %H.%M.%S').flp"; done
}
backup "Night Drive" 4
backup "Sunday Keys" 2
mkdir -p "$SUPPORT/state"
printf '[{"path": "%s", "opened": "%s"}, {"path": "%s", "opened": "%s"}]\n' "$P/Night Drive.flp" "$(iso $((now - 3600)))" \
  "$P/Sunday Keys.flp" "$(iso $((now - 90000)))" > "$SUPPORT/state/recent.json"
"$FM" disable ara > /dev/null

# A log as FL Studio with mods writes it.
LOG="$H/Library/Logs/Fruity Mods"
mkdir -p "$LOG"
{
  echo "$(iso $((now - 3700))) Fruity Mods 0.1.0 ($COMMIT) in FL Studio 26.2.0.5708"
  echo "$(iso $((now - 3700))) loader: sync 0.1.0 loaded"
  echo "$(iso $((now - 3700))) loader: ara turned off"
  echo "$(iso $((now - 3699))) anchors: 212 of 212 verified for 26.2.0.5708"
  echo "$(iso $((now - 3698))) [sync] hooks installed: 14"
  echo "$(iso $((now - 3650))) project: backed up Night Drive.flp (4 kept)"
  echo "$(iso $((now - 3600))) project opened: Night Drive.flp"
  echo "$(iso $((now - 3400))) [sync] channel group created on track 5"
  echo "$(iso $((now - 3100))) settings: bus_dock changed by Fruity Mods"
} > "$LOG/fruitymods.log"

# A copy of the app under its own bundle id: the window's remembered frame goes to that id, removed at the end.
DEMO_ID=org.fruitymods.manager.screenshots
cp -R "$APP" "$S/Fruity Mods.app"
plutil -replace CFBundleIdentifier -string "$DEMO_ID" "$S/Fruity Mods.app/Contents/Info.plist"
codesign -s - --force "$S/Fruity Mods.app" 2> /dev/null
FM="$S/Fruity Mods.app/Contents/MacOS/FruityMods"
for screen in launch library projects settings about; do
  FRUITYMODS_SCREEN=$screen FRUITYMODS_SNAPSHOT="$OUT/$screen.png" "$FM" -ApplePersistenceIgnoreState YES > /dev/null 2>&1
  sips -Z 1600 "$OUT/$screen.png" > /dev/null
  echo "$OUT/$screen.png"
done
defaults delete "$DEMO_ID" > /dev/null 2>&1 || true
rm -f "$REAL_HOME/Library/Preferences/$DEMO_ID.plist"
