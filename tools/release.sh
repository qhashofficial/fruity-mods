#!/bin/bash
# Publishes the release in dist/ (make dist RELEASE_REPO=<owner/name>) on GitHub with gh: creates the release
# v<VERSION> at this checkout's commit and uploads the zip, its .sha256, catalog.json (what the app's update compares)
# and get.sh (what the one-line install downloads). Publishing needs the maintainer's go: it asks before running anything.
# Usage: tools/release.sh --repo <owner/name> [--dry-run] [--yes]
#   --dry-run  checks dist/ and prints the command, runs nothing;  --yes: no question
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
die() { echo "release.sh: $*" >&2; exit 1; }
repo= dry=0 yes=0
while [ $# -gt 0 ]; do
  case $1 in
    --repo) [ $# -ge 2 ] || die "--repo needs <owner/name>"; repo=$2; shift ;;
    --dry-run) dry=1 ;;
    --yes) yes=1 ;;
    *) die "usage: tools/release.sh --repo <owner/name> [--dry-run] [--yes]" ;;
  esac
  shift
done
case $repo in */*) ;; *) die "--repo <owner/name> is needed" ;; esac

VERSION=$(tr -d ' \n' < VERSION)
NAME="FruityMods-$VERSION-macos-arm64"
files=("dist/$NAME.zip" "dist/$NAME.zip.sha256" dist/catalog.json dist/get.sh)
for f in "${files[@]}"; do [ -f "$f" ] || die "no $f: run make dist RELEASE_REPO=$repo"; done
[ "$(plutil -extract app.version raw -o - dist/catalog.json)" = "$VERSION" ] || die "dist/ holds another version than $VERSION: run make dist"
(cd dist && shasum -a 256 -c "$NAME.zip.sha256" > /dev/null) || die "dist/$NAME.zip doesn't match its .sha256"
grep -qF "REPO=\"$repo\"" dist/get.sh ||
  die "dist/get.sh doesn't download from $repo: run make dist RELEASE_REPO=$repo"
[ -z "$(git status --porcelain)" ] || [ "$dry" = 1 ] || die "uncommitted changes: the release is tagged at a commit"
target=$(git rev-parse HEAD)

builds=$(n=$(plutil -extract app.fl_builds raw -o - dist/catalog.json); for ((i = 0; i < n; i++)); do
  plutil -extract "app.fl_builds.$i.build" raw -o - dist/catalog.json; done | tr '\n' ' ')
notes="Fruity Mods $VERSION for FL Studio builds ${builds% } on Apple Silicon Macs (macOS $(plutil -extract app.macos_min raw -o - dist/catalog.json) or later).

Install or update (with FL Studio closed):

    curl -fsSL https://github.com/$repo/releases/latest/download/get.sh | bash"
cmd=(gh release create "v$VERSION" --repo "$repo" --target "$target" --title "Fruity Mods $VERSION" --notes "$notes" "${files[@]}")

if [ "$dry" = 1 ]; then
  printf '%q ' "${cmd[@]}"
  echo
  exit 0
fi
if [ "$yes" = 0 ]; then
  printf 'Publish Fruity Mods %s on github.com/%s (public download)? [y/N] ' "$VERSION" "$repo"
  read -r answer < /dev/tty || answer=
  case $answer in [yY]*) ;; *) die "not published" ;; esac
fi
"${cmd[@]}"
