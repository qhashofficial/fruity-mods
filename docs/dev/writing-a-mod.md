# Writing a mod

Draft. Parts marked **planned** are not in the tree yet. The reference is [the SDK's README](../../sdk/README.md),
[`fruitymods.h`](../../sdk/include/fruitymods.h) (every function has a comment) and
[manifest.md](../../sdk/docs/manifest.md); this page is the walk through.

A mod is a folder with `mod.json` and one library. The library includes one header, exports one function and links
against nothing of Fruity Mods: the platform hands it a table of functions, `FMHost`. You need the SDK folder
(`sdk/` here, or the SDK repository), `clang` and a Fruity Mods install with FL Studio.

## 1. Start from the template

```
cp -R sdk/template ~/counter && cd ~/counter
# in mod.json: "id": "counter", "name": "Counter"; rename template.c to counter.c
make SDK=/path/to/sdk                 # builds counter.dylib
dest="$HOME/Library/Application Support/Fruity Mods/mods/counter"   # the folder's name is the id
mkdir -p "$dest" && cp mod.json counter.dylib "$dest/"
```

Start FL from the Fruity Mods app. The mod has a section in FL's **Mods** menu and a page in **Mods > Settings…**.
A mod loads at FL's start: after a rebuild, copy and restart FL.

## 2. The entry point

```c
#include <stdio.h>
#include "fruitymods.h"

static const FMHost *host;
static int opened;

static void show(void *ctx, int track) {
    char text[64];
    snprintf(text, sizeof text, "%d projects opened", opened);
    if (host->setting_bool(host, "counter.loud", 0)) host->bubble(host, text);
    else host->hint(host, text);
}

static void project_opened(void *ctx, FMEvent event, const char *path) {
    opened++;
    host->log(host, FM_LOG_INFO, path ? path : "a new project");
}

int fm_mod_main(const FMHost *h) {
    host = h;
    host->command(host, "show", "Show how many projects were opened", show, 0);
    host->menu_item(host, "Show count", "show", 0, 0);
    host->on(host, FM_EVENT_PROJECT_OPENED, project_opened, 0);
    return 0;
}
```

The platform calls `fm_mod_main` once, on FL's main thread, before FL's engine has loaded. Register there and return
0; a non-zero result turns the mod off for the run. Every later call into your mod is a callback you registered, on
FL's main thread. Return from callbacks fast: FL waits.

- A **command** is `<id>.<name>`. Menu items, shortcuts and track-menu items run commands.
- **Settings** are declared in `mod.json`; the platform builds the page and holds the values. Keys start with `<id>.`:

```json
"settings": [{"key": "counter.loud", "label": "Show in a bubble", "type": "bool", "default": false,
              "help": "Off: the count goes to FL's hint bar."}]
```

- **Events** arrive through `host->on`. `FM_EVENT_SETTING_CHANGED` also fires when the user changes a value in the
  manager while FL runs.

## 3. Capabilities

Anything beyond commands, settings and the basic events is a capability. Name it in `mod.json`
(`"capabilities": ["undo"]`); the platform starts that service before your entry point. Whether it works on the
running FL build is known once FL's engine has loaded:

```c
static void ready(void *ctx) {
    if (!host->has(host, FM_CAP_UNDO)) host->log(host, FM_LOG_INFO, "no undo on this FL build");
}
/* in fm_mod_main: */ host->on_engine_loaded(host, ready, 0);
```

| Capability | Gives you |
|---|---|
| `undo` | `undo_begin` and `undo_end`: what you change between them is one entry in FL's history; history events |
| `track_menu` | items in the Playlist's track menu, with the track they were opened on |
| `mixer_events`, `clip_events` | FL changed the mixer; FL edited Playlist clips |
| `paint` | FL's editors (current tool, presses in the grid), surfaces FL lays out and paints, FL's own drawing and theme colors |
| `raw` | anchors and hooks: FL's internals |

One user action is one undo step: wrap what a command changes in one `undo_begin` and `undo_end`.

[Radial Tools](../../mods/radial) is the worked example for `paint`: it claims a press in the editor's grid with
`editor_on_press`, shows a surface with `surface_new` and `surface_show`, draws with `paint_sector` and `paint_tool`
in FL's colors, and switches the tool with `editor_set_tool`.

## 4. Stay portable, or go raw

Everything except `raw` holds on every FL build the platform supports, and on every OS and CPU it will run on: the
template compiles for Windows unchanged. Keep OS calls out of your mod and it is recompiled, not ported. If you do
need the OS (a native view, a plug-in host), keep that code in files of its own behind a header of your own.

`raw` is different. `anchor`, `anchor_field`, `resolve_method`, `hook_method` and `hook_anchor` reach FL's
internals, and those move with every FL build. A raw mod:

- lists the builds it was made for in `fl_builds`; on another build the gate refuses it with a reason;
- ships its own anchors in `anchors/<build>.json` (format and rules: [anchors.md](anchors.md));
- gets one hook per method or anchor: when another mod hooked it first, `hook_*` returns 0. Handle that;
- calls FL's original from its replacement, on FL's main thread, and never keeps FL's objects across a project load
  without checking them again.

Planned: `targets` in `mod.json` to ship one mod for several OS and CPU pairs, and `anchors/<target>/<build>.json`.

Before you reach for `raw`, ask for the capability: open an issue that says what your mod needs from FL. A service
in the platform is renewed for each FL build once, for every mod.

## 5. Test without FL

Your mod only talks to the table, so a test can be the host. Fill an `FMHost` with your own functions, call
`fm_mod_main`, then call what the mod registered:

```c
static FMTrackCallback run; static void *run_ctx; static char said[128];
static int command(const FMHost *h, const char *n, const char *hint, FMTrackCallback r, void *ctx) { run = r; run_ctx = ctx; return 1; }
static void hint(const FMHost *h, const char *text) { snprintf(said, sizeof said, "%s", text); }
/* … one stand-in per function the mod calls … */
int main(void) {
    FMHost h = {0};
    h.size = sizeof h; h.command = command; h.hint = hint; /* … */
    if (fm_mod_main(&h) || !run) return 1;
    run(run_ctx, 0);
    return strcmp(said, "0 projects opened") != 0;
}
```

Keep your decisions in functions that take plain values (Radial's ring geometry is one file with no FL in it) and
test those directly. `tests/sdk_build.sh` and `mods/radial/tests/` in this repository do both.

## 6. When it doesn't load

- The manager's Library and the mod's page in **Mods > Settings…** show the gate's reason: a wrong `id`, an `api`
  the platform doesn't have, an FL build outside `fl_builds`, a missing dependency, a library that won't open.
- The log is `~/Library/Logs/Fruity Mods/fruitymods.log`; your lines carry `[<id>]`. Set the log level to debug in
  the Fruity Mods settings page for per-event lines.
- If FL quits while your mod starts, the manager says which mod was loading and offers to turn it off.
- `nm -gU yourmod.dylib` must list `_fm_mod_main` and nothing else of yours. Build with `-fvisibility=hidden`.

## 7. Rules inside FL

- No constructors, no `+load`: `fm_mod_main` is the only way in.
- Objective-C class names start with the manifest's `objc_prefix`; all mods share one class name space.
- Never read, map or change anything to do with FL's licensing. Never change FL's files on disk.
- A project saved with your mod must open in plain FL as an ordinary project.
- Add no lock, allocation or wait to FL's audio thread.

## 8. Compatibility

`FMHost` only grows at its end. `mod.json`'s `api` names the API you built against; before 1.0 the platform's minor
must match it. To run on a platform older than your header, check a newer field first:

```c
if (FM_HAS(host, editor_active)) active = host->editor_active(host);
```

## 9. Share it

Zip the folder (`mod.json`, the library, `anchors/`) and publish it from your own repository. Users copy it into the
`mods` folder. Planned: a catalog in this repository, one JSON entry per mod added by pull request, so the manager
lists and installs it; the manager will say before the install that a mod runs inside FL with full access.
