#!/bin/bash
# Copies sdk/ into a checkout of the SDK repository and commits it there as "SDK for Fruity Mods API <major.minor>"
# (this repository's sdk/ is the source of truth; nobody edits the copy). Usage: tools/sdk_export.sh <checkout>
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
dest=$1
git -C "$dest" rev-parse --git-dir > /dev/null 2>&1 || { echo "sdk_export.sh: $dest isn't a git checkout" >&2; exit 1; }
abi=$(awk '/#define FM_ABI_MAJOR/ {M=$3} /#define FM_ABI_MINOR/ {m=$3} END {print M "." m}' "$ROOT/sdk/include/fruitymods.h")
rsync -a --delete --exclude .git "$ROOT/sdk/" "$dest/"
git -C "$dest" add -A
git -C "$dest" diff --cached --quiet && { echo "sdk_export.sh: $dest has this SDK already"; exit 0; }
git -C "$dest" commit -q -m "SDK for Fruity Mods API $abi"
echo "sdk_export.sh: committed in $dest: SDK for Fruity Mods API $abi"
