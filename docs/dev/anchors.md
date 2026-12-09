# Anchors and FL builds

Draft. Parts marked **planned** are not in the tree yet.

Fruity Mods reads FL Studio's internals, so every FL build needs its own data: an **RTTI map** (FL's published
methods) and **anchor files** (everything unpublished). Supporting a new FL build means producing that data and
proving it. No platform code changes unless FL itself changed how something works.

## What is where

| File | Holds |
|---|---|
| `platform/maps/<target>/<build>.tsv` | class, method, code offset and method-record offset of every published method, made by `tools/rtti_map.py` |
| `platform/anchors/<target>/<build>.json` | the anchors the platform's services use |
| `mods/<id>/anchors/<target>/<build>.json` | anchors only that mod uses |

Planned: the `<target>` folder (`macos-arm64`) and maps checked into the repository. Today the files are
`anchors/<build>.json`, and `make maps` builds the map from the FL Studio on your Mac. A flat `anchors/<build>.json`
keeps loading as `macos-arm64`.

All anchor files of a build share one name space. A name already taken is refused and logged, so a mod prefixes its
own (`ara_…`, `splice_…`).

## An anchor file

```json
{
  "build": "26.2.0.5708",
  "target": "macos-arm64",
  "engine": "FLEngine_x64.dylib",
  "engine_sha256": "aa5fd2ee…",
  "items": {
    "undo_step_back": {
      "kind": "function",
      "offset": "0x536d00",
      "signature": "fd7bbfa9fd030091f34fbfa9f30300aa",
      "note": "Undo one step = GotoLevel(mgr, level+1 or 1)",
      "route": "reached from the published TShortcutsModule.EditUndoActionExecute"
    }
  }
}
```

| Field | Meaning |
|---|---|
| `kind` | `function`, `call_site`, `global_pointer`, `global_int`, `global_byte`, `global_data` (an address in the engine image) or `field` (an offset inside one of FL's objects) |
| `offset` | hexadecimal; from the image's start, or inside the object for a `field` |
| `signature` | for code: the bytes at the offset, at least as many as an inline hook overwrites (16 on arm64) |
| `note` | what it is: the function's parameters, the field's type and owner. Required for a new anchor |
| `rtti` | planned: `Class.name` when FL publishes the method or field, so the tools derive the offset |
| `route` | planned: how to find it again from a published name or a string in the binary |

`target`, `engine`, `rtti` and `route` are planned additions; files without them stay valid.

When FL's engine loads, the platform compares the engine file's SHA-256 with the file's and every signature with the
bytes in memory. A file for another engine is not used. An anchor whose bytes differ is unavailable. The log says
`anchors loaded for FL <build>: N ok, M refused`.

## Rules for code that uses anchors

- Code names an anchor; it never contains an offset. `tests/boundaries.sh` fails the build on an offset in the
  platform's code.
- Ask once and keep the answer where a function runs per paint or on the audio thread.
- A missing anchor is a normal state on some build. A service checks its anchors when it starts and reports itself
  unavailable; it never falls back to a guess.
- One name means the same thing on every target and build. When FL changes a function's parameters, that is a new
  anchor name and code that handles both.
- Nothing about FL's licensing, registration or activation, ever. `tools/rtti_map.py` skips those names on purpose,
  and a pull request that adds such an anchor is closed.

## Adding an FL build

You need that build of FL Studio installed. The tools only read it.

1. **Check the install.** `tools/fl_check.sh "/Applications/FL Studio 2026.app"` confirms the entitlements the
   launcher relies on and the published names the platform hooks.
2. **Make the map.** `tools/rtti_map.py "<FL app>/Contents/Libs/FLEngine_x64.dylib" -o <build>.tsv`. Its first line
   holds the build and the engine's SHA-256.
3. **Start the anchor file** from the newest supported build's: same names, same notes, the new `build` and
   `engine_sha256`.
4. **Carry the anchors over.**
   - Published methods and fields come from the map (`rtti_map.py --fields` lists published fields).
   - A function whose signature occurs once in the new engine is at that place. `tools/anchors/port.py` (planned)
     does this search and lists what it couldn't place.
   - The rest you find by hand: follow each anchor's `route` from a published method in a disassembler.
     `tools/ghidra/ApplyRttiLabels.java` labels the engine with the map's names first.
   - Field offsets have no signature. Confirm each one in a function that reads it, and say which in `route`.
5. **Verify.** `tools/anchors/verify.py <engine> <files…>` (planned) checks the hash, every signature, duplicate
   names, and that every anchor name the sources mention is in a file. Until it exists, the platform's log line is
   the check.
6. **Run it.** Start FL with mods. The log must show no refused anchor and `RTTI map loaded`. Then go through the
   smoke checklist of [porting.md](porting.md) and the guide of each mod you touched.
7. **List the build**: each mod's `fl_builds` in `mod.json`. `platform.json` takes its builds from the anchors
   folder at build time.

Send the map, the anchor files and your checklist results as one pull request. Say which anchors you could not find;
a service that loses one is off on that build, the rest keeps working.

## Adding an anchor for a new feature

Put it in your mod's file when only your mod uses it, in the platform's when a platform service does. Give it a
`note` and a `route`. Add it for every supported build, or make the feature report itself unavailable where it is
missing. An SDK mod on the `raw` capability ships `anchors/` in its own folder and lists `fl_builds`.

## A new target

On another OS or CPU every offset differs, and the map tool must learn the binary format and FL's compiler there:
see [porting.md](porting.md). The anchor names and notes carry over; they are the list of what to find.
