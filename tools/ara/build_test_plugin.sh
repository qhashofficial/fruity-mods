#!/bin/bash
# Builds Celemony's ARATestPlugIn (VST3), ARATestHost and ARAMiniHost for arm64 with Ninja (no Xcode) and puts the
# plug-in in <sdk>/plugins, never in a folder FL scans. The SDKs must already be cloned there (see the ARA design
# doc for the commits): ARA_SDK (with submodules) and vst3sdk (recursive, tag v3.7.11_build_10).
# Usage: tools/ara/build_test_plugin.sh [--release] [sdk_dir]        (default ~/Dev/ara-sdk)
#   --release  a Release build (asserts off) in <sdk>/build-release, the plug-in in <sdk>/plugins-release
set -eu
CONFIG=Debug; BUILD=build; PLUGINS=plugins
if [ "${1:-}" = --release ]; then CONFIG=Release; BUILD=build-release; PLUGINS=plugins-release; shift; fi
SDK="${1:-$HOME/Dev/ara-sdk}"
[ -d "$SDK/ARA_SDK/ARA_Examples" ] && [ -d "$SDK/vst3sdk/pluginterfaces" ] || { echo "SDKs missing in $SDK" >&2; exit 1; }

# The examples' CMake accepts only Xcode on macOS, and TestHost always links the AU host code, which it compiles
# only with Apple's AudioUnitSDK (not needed for VST3). Two edits, applied once.
/usr/bin/python3 - "$SDK/ARA_SDK/ARA_Examples/CMakeLists.txt" <<'PY'
import sys
p = sys.argv[1]
s = open(p).read()
edits = [
    ('        message(FATAL_ERROR "CMake support for Apple platforms is currently limited to Xcode, add \'-G Xcode\'.")',
     '        message(STATUS "Non-Xcode generator on macOS (local patch for a build without Xcode).")'),
    ('if(ARA_ENABLE_AUDIO_UNIT)\n    target_sources(ARAExamplesCommon PRIVATE\n'
     '        "${CMAKE_CURRENT_SOURCE_DIR}/ExamplesCommon/PlugInHosting/AudioUnitLoader.h"',
     'if(APPLE)  # local patch: TestHost\'s CompanionAPIs.cpp always uses the AU loader on macOS\n'
     '    enable_language(OBJC)\n    target_sources(ARAExamplesCommon PRIVATE\n'
     '        "${CMAKE_CURRENT_SOURCE_DIR}/ExamplesCommon/PlugInHosting/AudioUnitLoader.h"'),
]
for old, new in edits:
    if new in s:
        continue
    if s.count(old) != 1:
        sys.exit("ARA_Examples/CMakeLists.txt is not the 2.3.0 one: patch the build by hand")
    s = s.replace(old, new)
open(p, "w").write(s)
PY

SYSROOT="$(cd "$(xcrun --show-sdk-path)" && pwd -P)"  # the versioned name (MacOSX15.5.sdk): the examples' CMake checks it
# The VST3 SDK's CMake asks xcodebuild for Xcode's version; the Command Line Tools have no xcodebuild.
XCODE_VERSION=16.4 SDKROOT="$SYSROOT" cmake -S "$SDK/ARA_SDK/ARA_Examples" -B "$SDK/$BUILD" -G Ninja \
  -DXCODE_VERSION=16.4 -DCMAKE_BUILD_TYPE=$CONFIG -DARA_SETUP_DEBUGGING=OFF \
  -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_SYSROOT="$SYSROOT" -DARA_VST3_SDK_DIR="$SDK/vst3sdk" \
  -DCMAKE_POLICY_VERSION_MINIMUM=3.5 --log-level=ERROR -Wno-dev -Wno-deprecated >/dev/null
ninja -C "$SDK/$BUILD" ARATestPlugInVST3 ARATestHost ARAMiniHost ARATestChunkWriter >/dev/null

# ARA_SETUP_DEBUGGING=OFF keeps the build from copying the plug-in into ~/Library/Audio/Plug-Ins. Xcode would fill
# in the plist's $(...) keys; Ninja leaves them, and CFBundle then finds no executable.
out="$SDK/$PLUGINS/ARATestPlugIn.vst3"
mkdir -p "$SDK/$PLUGINS"
rm -rf "$out"
cp -R "$SDK/$BUILD/bin/$CONFIG/ARATestPlugIn.vst3" "$out"
plist="$out/Contents/Info.plist"
plutil -replace CFBundleExecutable -string ARATestPlugIn "$plist"
plutil -replace CFBundleIdentifier -string org.ara-audio.examples.ARATestPlugInVST3 "$plist"
plutil -replace CFBundleName -string ARATestPlugIn "$plist"
plutil -replace CFBundlePackageType -string BNDL "$plist"
plutil -replace CFBundleDevelopmentRegion -string English "$plist"
plutil -replace LSMinimumSystemVersion -string 11.0 "$plist"
codesign --force --sign - "$out" 2>/dev/null
echo "$out"
