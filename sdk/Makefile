# The SDK's make fragment. The top-level Makefile includes it through mk/sdk.mk (the guard keeps a second include
# harmless); it also runs alone: `make -C sdk`. Its tests join `make test` through EXTRA_TESTS.
ifndef FM_SDK_MK
FM_SDK_MK := 1
FM_ROOT := $(abspath $(dir $(lastword $(MAKEFILE_LIST)))/..)

# The template against the header alone, FMHost's grow-only layout, the shared gate and backup cases.
test-sdk:
	PYTHON=$(or $(PYTHON),python3) $(FM_ROOT)/tests/sdk_build.sh

# Radial Tools (mods/radial), built as a third party would: the header alone, nothing of the platform linked. The
# shipped build/mods/radial comes from the platform's generic mod rule; this copy is for the tests.
RADIAL_SRC := $(wildcard $(FM_ROOT)/mods/radial/*.m)
RADIAL_DYLIB := $(FM_ROOT)/build/sdk/radial/radial.dylib
FM_CLANG := clang -arch arm64 -mmacosx-version-min=13.0 -fobjc-arc -Wall -Werror -I $(FM_ROOT)/sdk/include
$(RADIAL_DYLIB): $(RADIAL_SRC) $(wildcard $(FM_ROOT)/mods/radial/*.h) $(FM_ROOT)/sdk/include/fruitymods.h
	mkdir -p $(@D)
	$(FM_CLANG) -dynamiclib -fvisibility=hidden -framework Cocoa -install_name radial.dylib -o $@ $(RADIAL_SRC)

# The ring's geometry, the manifest and anchors, the mod on a fake FMHost; it exports fm_mod_main and imports nothing
# of the platform.
test-radial: $(RADIAL_DYLIB)
	$(FM_CLANG) -framework Foundation -I $(FM_ROOT)/mods/radial -o $(FM_ROOT)/build/sdk/radial/radial_test \
	  $(FM_ROOT)/mods/radial/tests/radial_test.m $(FM_ROOT)/mods/radial/geometry.m $(FM_ROOT)/mods/radial/palette.m $(FM_ROOT)/mods/radial/rules.m
	$(FM_ROOT)/build/sdk/radial/radial_test $(RADIAL_DYLIB) $(FM_ROOT)/mods/radial
	@x=$$(nm -gU $(RADIAL_DYLIB) | awk '{print $$3}' | tr '\n' ' '); \
	  if [ "$$x" = "_fm_mod_main " ]; then echo "PASS radial: exports _fm_mod_main only"; else echo "FAIL radial: exports $$x"; exit 1; fi
	@x=$$(nm -u $(RADIAL_DYLIB) | grep -E '^_(FLM|FM)' | tr '\n' ' '); \
	  if [ -z "$$x" ]; then echo "PASS radial: imports nothing of the platform"; else echo "FAIL radial: imports $$x"; exit 1; fi

EXTRA_TESTS += test-sdk test-radial
.PHONY: test-sdk test-radial
endif
