# Fruity Mods SDK

Write a mod for FL Studio 2026 on macOS (Apple Silicon) that runs inside FL through the Fruity Mods platform. A mod is
a folder with `mod.json` and one dylib. The dylib includes `include/fruitymods.h`, exports one function,
`fm_mod_main`, and links against nothing of Fruity Mods: the platform hands it a table of functions, `FMHost`.

- `include/fruitymods.h`: the whole API, with a comment on every function.
- `template/`: a working mod to copy (one command, one setting, one menu item, one event).
- `docs/manifest.md`: every field of `mod.json`.

## Getting started

```
sdk="$PWD"                                  # this folder
cp -R template ~/hello && cd ~/hello        # then set "id": "hello" (and the name) in mod.json
make SDK="$sdk"                             # builds hello.dylib; clang from the Command Line Tools is enough
dest="$HOME/Library/Application Support/Fruity Mods/mods/hello"   # the folder's name is the id
mkdir -p "$dest" && cp mod.json hello.dylib "$dest/"
```

Start FL with mods from the Fruity Mods app. Your mod has a section in FL's `Mods` menu and a page in
`Mods > Settings…`. When it doesn't load, the app's Library and that settings page say why (the gate, below). Log lines
go to `~/Library/Logs/Fruity Mods/fruitymods.log`, prefixed with `[<id>]`.

Build flags that matter: `-arch arm64 -dynamiclib -fvisibility=hidden` (only `fm_mod_main` is exported; the header
marks it visible) and `-mmacosx-version-min=13.0`. A mod may use AppKit and any system framework.

## What a mod does in fm_mod_main

It registers, and returns 0:

- commands (`host->command`): named `<id>.<name>`, runnable from menus, shortcuts and FL's track menu;
- Mods menu items (`host->menu_item`), track menu items (`host->track_menu_item`, capability `track_menu`);
- event callbacks (`host->on`) and work for when FL's engine has loaded (`host->on_engine_loaded`).

Settings are declared in `mod.json`, not in code: the platform builds the settings page and the defaults from them.
The mod reads them with `setting_bool`, `setting_number`, `setting_string` and changes them with `setting_set`; keys
start with `<id>.`. `FM_EVENT_SETTING_CHANGED` tells it when a value changed (in FL or in the app).

Everything happens on FL's main thread. Return quickly from callbacks: FL waits for them.

## Capabilities

Listed in `mod.json`'s `capabilities`; the platform starts the service before `fm_mod_main`, and `host->has(host,
name)` says whether it works on the running FL build (from the engine-loaded callback on).

| Name | Gives |
|---|---|
| `undo` | `undo_begin`/`undo_end` (one FL history entry for what the mod does), the history events |
| `track_menu` | `track_menu_item` |
| `mixer_events` | `FM_EVENT_MIXER_CHANGED` |
| `clip_events` | `FM_EVENT_CLIPS_EDITED` |
| `raw` | `anchor`, `anchor_field`, `resolve_method`, `hook_method`, `hook_anchor`: FL's internals |
| `paint` | FL's editors (the Playlist and the Piano roll) and FL's drawing: `editor_*` (the current tool, switching it, the tools shown, presses in the grid, FL's colors of the editor, the editor FL's keys go to), `surface_*` (an FL paint box on the editor), `paint_*` (FL's disc, tool buttons, ring sectors and lines by FL's vector renderer, text in FL's menu font) and `theme_color` |

The raw tier is per FL build. A mod using it lists the builds in `fl_builds` and may ship
`anchors/<build>.json` (the platform's anchor format: an offset and a byte signature per name, checked against the
running FL before use). Every other part of the API holds on every FL build the platform supports.

## ABI

- `FMHost` only grows at its end. A field never moves or changes meaning inside a major version; enums only gain
  values at their end; every struct that crosses the boundary starts with its size.
- `mod.json`'s `api` names the API the mod was built for. While the major is 0, the minor must match the platform's
  exactly (the table may still change). From 1.0 on: the same major, and the platform's minor at least the mod's.
- A mod that wants to run on a platform older than its header checks `FM_HAS(host, field)` before using a newer field.
- The API is 0.2 until the SDK is published; it becomes 1.0 then.

## The gate

The platform loads mods in dependency order, then by `order`, then by id, and refuses one with a reason when:

1. `mod.json` is missing or not a JSON object;
2. `id` doesn't match `[a-z][a-z0-9_]{1,23}` or isn't the folder's name;
3. the user turned it off;
4. `api` doesn't fit (above);
5. `platform` names a newer platform than the running one;
6. `internal_abi` (first-party mods only) differs from the platform's;
7. `fl_builds` doesn't hold the running FL build, or the mod uses `raw` without listing any;
8. a mod named in `depends` isn't loaded;
9. the dylib doesn't open, has no `fm_mod_main`, or `fm_mod_main` returns non-zero.

A mod that doesn't load never stops FL or another mod.

## Rules inside FL

- No constructors and no `+load`: `fm_mod_main` is the only way in.
- Every Objective-C class name starts with the manifest's `objc_prefix`: all mods share one class name space.
- Never read, map or change anything to do with FL's licensing. Never change FL's files on disk.
- One user action is one undo step; a mod adds no latency to FL's audio.

Licence: MIT (`LICENSE`).
