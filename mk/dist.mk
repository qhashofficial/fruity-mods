# Releases: dist/ holds FruityMods-<version>-macos-arm64.zip (Fruity Mods.app with the platform, its anchors
# and maps, and the first-party mods inside), its .sha256, catalog.json and get.sh. RELEASE_REPO=owner/name sets the
# GitHub repository get.sh downloads from.
RELEASE_REPO ?= qhashofficial/fruity-mods
dist: all maps app
	tools/make_dist.sh "build/Fruity Mods.app" dist "$(RELEASE_REPO)"

# Installs this checkout's release as a user gets it; the app's update channel becomes dist/ (Local build).
install: dist
	installer/get.sh --from dist

# Copies sdk/ into a checkout of the SDK repository and commits it there; nothing is edited there by hand.
sdk-export:
	@[ -n "$(SDK)" ] || { echo "make sdk-export SDK=<a git checkout of fruity-mods-sdk>"; exit 1; }
	tools/sdk_export.sh "$(SDK)"

test-install: dist
	tests/install/test_install.sh

EXTRA_TESTS += test-install
.PHONY: dist install sdk-export test-install
