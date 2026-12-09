# Builds the platform (build/platform/) and every mod (build/mods/<id>/) with `make`, FL's RTTI maps with `make maps`,
# and runs the tests with `make test`. app/Makefile and mk/*.mk add the app, the release and the SDK; their tests join
# `make test` through EXTRA_TESTS. PYTHON=<python 3> replaces the Homebrew Python the scripts run with.
PYTHON ?= /opt/homebrew/bin/python3.12

# The platform's sources, one folder per service group (docs/dev/architecture.md, "Platform and mods").
PLATFORM_DIRS := platform/core platform/hook platform/fl platform/ui platform/dev
PLATFORM_SRC := $(wildcard $(addsuffix /*.m,$(PLATFORM_DIRS)))
PLATFORM_HDR := $(wildcard $(addsuffix /*.h,$(PLATFORM_DIRS)))
INC := $(addprefix -I ,$(PLATFORM_DIRS)) -I sdk/include
# The internal API's identity: the platform's headers hashed. First-party mods are stamped with it and the loader
# refuses one stamped by another build.
INTERNAL_ABI := $(shell cat $(sort $(PLATFORM_HDR)) | shasum -a 256 | cut -c1-12)
# Test targets the fragments in mk/ add; `make test` runs them too.
EXTRA_TESTS :=
# The oldest macOS the platform and the mods run on (they use AppKit API from macOS 13). platform/platform.json's
# macos_min and installer/get.sh's check name the same version.
MACOS_MIN := 13.0
# A folder holding Celemony's ARA SDK (ARA_SDK/), which mods/ara builds against, and the test plug-in test-ara loads.
ARA_SDK ?= $(HOME)/Dev/ara-sdk
ARA_PLUGIN ?= $(ARA_SDK)/plugins/ARATestPlugIn.vst3
CLANG_CORE := clang -arch arm64 -mmacosx-version-min=$(MACOS_MIN) -dynamiclib -fobjc-arc -Wall -Werror -framework Cocoa -framework CoreMIDI -framework QuartzCore \
  -DFLM_VERSION='"$(shell tr -d ' \n' < VERSION)"' -DFLM_COMMIT='"$(shell git rev-parse --short HEAD 2>/dev/null)"' -DFLM_INTERNAL_ABI='"$(INTERNAL_ABI)"'
# A first-party mod (its mod.json has internal_abi): the platform's headers, the platform's functions found when the
# loader opens it (-undefined dynamic_lookup).
CLANG_INTERNAL := clang -arch arm64 -mmacosx-version-min=$(MACOS_MIN) -dynamiclib -fobjc-arc -Wall -Werror -undefined dynamic_lookup \
  -framework Cocoa -framework QuartzCore $(INC)
# A mod on the public SDK: the header alone, nothing of ours to link against.
CLANG_SDK := clang -arch arm64 -mmacosx-version-min=$(MACOS_MIN) -dynamiclib -fobjc-arc -Wall -Werror -framework Cocoa -I sdk/include
# Every mods/<id>/ with a mod.json is a mod; MOD_FLAGS_<id> adds its own flags.
MODS := $(notdir $(patsubst %/mod.json,%,$(wildcard mods/*/mod.json)))
MOD_FLAGS_ara := -I$(ARA_SDK)/ARA_SDK -framework AudioToolbox -framework AVFAudio
MOD_FLAGS_splice := -framework AudioToolbox -framework ImageIO

.DEFAULT_GOAL := all

-include mk/*.mk app/Makefile

all: platform mods

# The platform alone: fruitymods.dylib, and beside it platform.json, which is platform/platform.json with the version,
# the commit, the internal ABI and the FL builds of platform/anchors stamped in.
build/platform/fruitymods.dylib: $(PLATFORM_SRC) $(PLATFORM_HDR) VERSION
	mkdir -p $(@D)
	$(CLANG_CORE) $(INC) -install_name $@ -o $@.new $(PLATFORM_SRC)
	mv -f $@.new $@  # a new inode: a running FL keeps the copy it mapped

build/platform/platform.json: platform/platform.json $(wildcard platform/anchors/*.json) build/platform/fruitymods.dylib
	mkdir -p $(@D)
	$(PYTHON) -c 'import glob, json, sys; m = json.load(open(sys.argv[1])); \
	  builds = [json.load(open(a)) for a in sorted(glob.glob("platform/anchors/*.json"))]; \
	  m.update(version=sys.argv[2], commit=sys.argv[3], internal_abi=sys.argv[5], \
	           fl_builds=[{"build": b["build"], "engine_sha256": b["engine_sha256"]} for b in builds]); \
	  open(sys.argv[4], "w").write(json.dumps(m, indent=2) + "\n")' $< "$(shell tr -d ' \n' < VERSION)" "$(shell git rev-parse --short HEAD 2>/dev/null)" $@ $(INTERNAL_ABI)

# Its anchors beside it (FLMPlatformDir()/anchors), and the RTTI maps of the supported builds, made from the FL on this
# Mac with that build (tools/platform_map.sh: FL is only read).
PLATFORM_BUILDS := $(notdir $(basename $(wildcard platform/anchors/*.json)))
build/platform/anchors/%.json: platform/anchors/%.json
	mkdir -p $(@D)
	cp $< $@
build/platform/maps/%.tsv: platform/anchors/%.json tools/rtti_map.py
	PYTHON=$(PYTHON) tools/platform_map.sh $* $@

platform: build/platform/fruitymods.dylib build/platform/platform.json $(foreach b,$(PLATFORM_BUILDS),build/platform/anchors/$(b).json)
	@rm -f build/platform/sync.mod.json build/platform/fruitymods-core.dylib  # left by an earlier build layout
maps: $(foreach b,$(PLATFORM_BUILDS),build/platform/maps/$(b).tsv)

# build/mods/<id>/: the dylib (only fm_mod_main exported), mod.json with the internal ABI stamped in, anchors/.
# $(1): the mod's id, $(2): the output folder, $(3): extra flags.
define mod_build
	mkdir -p $(2)
	$(if $(shell grep -l internal_abi mods/$(1)/mod.json),$(CLANG_INTERNAL),$(CLANG_SDK)) $(MOD_FLAGS_$(1)) $(3) \
	  -install_name $(2)/$(1).dylib -o $(2)/$(1).dylib.new $(wildcard mods/$(1)/*.m mods/$(1)/*.c)
	mv -f $(2)/$(1).dylib.new $(2)/$(1).dylib
	sed 's/@INTERNAL_ABI@/$(INTERNAL_ABI)/' mods/$(1)/mod.json > $(2)/mod.json
	if [ -d mods/$(1)/anchors ]; then mkdir -p $(2)/anchors && cp mods/$(1)/anchors/*.json $(2)/anchors/; fi
endef
define mod_rules
build/mods/$(1)/$(1).dylib: $(wildcard mods/$(1)/*.m mods/$(1)/*.c mods/$(1)/*.h mods/$(1)/anchors/*.json) mods/$(1)/mod.json $(PLATFORM_HDR)
	$$(call mod_build,$(1),build/mods/$(1),-fvisibility=hidden)
endef
$(foreach m,$(MODS),$(eval $(call mod_rules,$(m))))
mods: $(foreach m,$(MODS),build/mods/$(m)/$(m).dylib)
ara: build/mods/ara/ara.dylib

# Sync with its symbols visible, for its pure tests and the fake FL's scenarios (the shipped one exports fm_mod_main
# only).
build/test/mods/sync/sync.dylib: $(wildcard mods/sync/*.m mods/sync/*.h) mods/sync/mod.json $(PLATFORM_HDR)
	$(call mod_build,sync,build/test/mods/sync,)

# Fruity Mods' app icon from the artwork in assets/icon (tools/make_icon.m: transparent corners, Apple's icon grid;
# the small-size drawing for 32 and 16 px). tools/draw_icon.swift draws both artworks.
build/make_icon: tools/make_icon.m
	mkdir -p build
	clang -arch arm64 -fobjc-arc -Wall -Werror -O2 -framework Foundation -framework CoreGraphics -framework ImageIO -o $@ $<

build/AppIcon.icns: assets/icon/fruity-mods-source.png assets/icon/fruity-mods-source-small.png build/make_icon
	rm -rf build/AppIcon.iconset
	build/make_icon $< build/AppIcon.iconset assets/icon/fruity-mods-source-small.png
	iconutil -c icns -o $@ build/AppIcon.iconset

test: test-py test-native test-mods test-boundary $(EXTRA_TESTS)

test-py:
	PYTHONPATH=tools/dev/script $(PYTHON) -m unittest discover -s tests/py -t .

test-native: platform mods build/test/mods/sync/sync.dylib
	PYTHON=$(PYTHON) tests/native/run.sh

# The boundary: the platform links alone with no FLM symbol left undefined; tests/boundaries.sh (imports, file sizes,
# what every mod exports and calls).
test-boundary: platform mods
	nm -u build/platform/fruitymods.dylib | grep -q _FLM && echo "FAIL the platform leaves FLM symbols undefined" && exit 1 || echo "PASS the platform leaves no FLM symbol undefined"
	tests/boundaries.sh

# The mod loader against fake mods on the SDK: the gate's refusals, failed starts, the load order.
FAKE_MOD := clang -arch arm64 -mmacosx-version-min=$(MACOS_MIN) -dynamiclib -Wall -Werror -fvisibility=hidden -I sdk/include
test-mods: platform
	mkdir -p build/test/mods-log build/test/mods-support
	$(FAKE_MOD) -o build/test/fakemod.dylib tests/native/fakemods/fake.c
	$(FAKE_MOD) -DFAKE_NO_ENTRY -o build/test/fakemod-noentry.dylib tests/native/fakemods/fake.c
	clang -arch arm64 -fobjc-arc -Wall -Werror $(INC) -framework Foundation -o build/test/loader tests/native/loader.m build/platform/fruitymods.dylib
	FLMODS_LOG_DIR=build/test/mods-log FLMODS_SUPPORT_DIR=build/test/mods-support build/test/loader build/test/fakemod.dylib \
	  build/test/fakemod-noentry.dylib

# The ARA host against ARATestPlugIn (tools/ara/build_test_plugin.sh builds it): no FL, no MIDI ports. Then: every
# platform function the ARA mod calls is exported by the platform (else the loader refuses ARA).
test-ara: build/mods/ara/ara.dylib build/platform/fruitymods.dylib
	mkdir -p build/test/ara-log
	clang -arch arm64 -dynamiclib -mmacosx-version-min=11.0 -Wl,-no_fixup_chains -Wall -Werror -framework AudioToolbox \
	  -o build/test/auwrapper_x64.dylib mods/ara/tests/auwrapper_shim.c
	clang -arch arm64 -fobjc-arc -Wall -Werror $(INC) -I mods/ara -I$(ARA_SDK)/ARA_SDK -framework AppKit -framework AudioToolbox -o build/test/ara_host \
	  mods/ara/tests/ara_host.m mods/ara/tests/ara_au.m mods/ara/ara_host.m mods/ara/ara_vst3.m mods/ara/ara_plug.m mods/ara/ara_au.m \
	  mods/ara/ara_sample.m platform/core/log.m platform/core/paths.m
	FLMODS_LOG_DIR=build/test/ara-log FLMODS_SUPPORT_DIR=build/test/ara-support build/test/ara_host "$(ARA_PLUGIN)"
	tests/native/mod_imports.sh build/mods/ara/ara.dylib build/platform/fruitymods.dylib

.PHONY: all platform maps mods ara test test-py test-native test-boundary test-mods test-ara
