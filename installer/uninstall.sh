#!/bin/bash
# Removes Fruity Mods: Fruity Mods.app, and in its support folder platform/, mods/, state/, backups/ and this script.
# settings.json, data/ and Project Backups/ stay unless --purge, which also removes the support folder whole and the
# logs. Standalone: it works when the app is gone (setup copies it into the support folder).
#   "$HOME/Library/Application Support/Fruity Mods/uninstall.sh" [--purge]
# Env (tests): FLMODS_SUPPORT_DIR, FLMODS_LOG_DIR, FLMODS_APPS_DIR.
# Refuses with "uninstall.sh: <why>" on stderr and exit 1 while FL Studio with mods runs, or for a folder not named
# "Fruity Mods".
set -eu
die() { echo "uninstall.sh: $*" >&2; exit 1; }
purge=0
case "${1:-}" in
  --purge) purge=1 ;;
  "") ;;
  *) die "unknown option $1 (the only one is --purge)" ;;
esac
SUPPORT="${FLMODS_SUPPORT_DIR:-$HOME/Library/Application Support/Fruity Mods}"
LOGS="${FLMODS_LOG_DIR:-$HOME/Library/Logs/Fruity Mods}"
for p in "$SUPPORT" "$LOGS"; do
  case "$p" in */"Fruity Mods") ;; *) die "refusing to remove from $p: not a \"Fruity Mods\" folder" ;; esac
done
for f in "$SUPPORT"/state/run/*.json; do  # FL Studio with mods has the platform's files open
  [ -e "$f" ] || continue
  pid=$(basename "$f" .json)
  [ "$(ps -p "$pid" -o comm= 2> /dev/null | sed 's:.*/::')" = OsxFL ] && die "quit FL Studio with mods first (pid $pid)"
done
if [ -n "${FLMODS_APPS_DIR:-}" ]; then dirs=("$FLMODS_APPS_DIR"); else dirs=(/Applications "$HOME/Applications"); fi
for d in "${dirs[@]}"; do  # only our app, told by its bundle id
  app="$d/Fruity Mods.app"
  [ "$(plutil -extract CFBundleIdentifier raw -o - "$app/Contents/Info.plist" 2> /dev/null)" = org.fruitymods.manager ] && rm -rf "$app"
done
if [ "$purge" = 1 ]; then
  rm -rf "$SUPPORT" "$LOGS"
  echo "Fruity Mods removed, with its settings, data, project backups and logs."
else
  rm -rf "$SUPPORT/platform" "$SUPPORT/mods" "$SUPPORT/state" "$SUPPORT/backups" "$SUPPORT/settings.json.lock" "$SUPPORT/uninstall.sh"
  echo "Fruity Mods removed. Its settings, data and project backups stay in $SUPPORT (--purge removes them)."
fi
