# Architecture

Draft of the target. The tree is on its way there: the table at the end says what is built and what is planned.

Fruity Mods has three parts. The **platform** is a library that runs inside FL Studio. **Mods** are folders with a
`mod.json` and a library the platform loads. The **manager** (`Fruity Mods.app` and its command line) installs,
configures and starts FL with the platform inside.

```
Fruity Mods.app / fruitymods (command line)      <support>/   (macOS: ~/Library/Application Support/Fruity Mods)
  installs ─────────────────────────────────▶      platform/   the library, platform.json, anchors/, maps/
  launches FL with the platform library            mods/<id>/  mod.json, the mod's library, anchors/
        ▼                                          settings.json, state/, data/<id>/
FL Studio (a second process, the user's own FL profile; FL on disk untouched)
  platform
    ├─ mods on the public SDK   one C header, a table of functions
    └─ first-party mods         the platform's own headers, built with it
```

The manager and the platform share files in the support folder (`settings.json`, `state/run/<pid>.json`,
`state/recent.json`) and one request, "open this project". No socket.

## Four axes

Growth happens along four axes, and each has one place:

| Axis | Place | Guide |
|---|---|---|
| a mod | `mods/<id>/`, or your own repository | [writing-a-mod.md](writing-a-mod.md) |
| an FL build | `platform/anchors/<target>/<build>.json`, `platform/maps/<target>/<build>.tsv`, and each mod's `anchors/` | [anchors.md](anchors.md) |
| an operating system | `platform/os/<os>/`, `launcher/<os>/`, a `HostOS` in the manager | [porting.md](porting.md) |
| a CPU | `platform/hook/arch/<arch>/` | [porting.md](porting.md) |

A target is `<os>-<arch>`. `macos-arm64` is the one that exists.

## Layers of the platform

```
core/   loader and gate, manifests, settings, commands, events, the SDK table, log, run state      portable C
hook/   anchor table, method hooks, inline hooks      ── arch.h ──▶ hook/arch/<arch>
fl/     FL's own functions behind named anchors       ── abi.h ───▶ fl/abi/<compiler>; native_view.h ─▶ fl/vcl_<os>
ui/     menu model, shortcuts, settings pages         portable C
os/     files, libraries, memory, threads, the shell  ── os.h ────▶ os/<os>
dev/    the dev command channel (only with FLMODS_DEV=1)
```

- `core`, `hook`, `fl` and `ui` include no OS header. They ask the OS through `os.h`.
- `os/<os>` knows nothing of FL.
- Every header that crosses a layer or a module is plain C: UTF-8 strings, structs that start with their size,
  callbacks with a context pointer. On macOS the same headers also declare Objective-C wrappers under the names the
  first-party mods use.
- `tests/boundaries.sh` fails the build when a layer includes what it may not, when a mod includes another mod, when a
  mod exports more than its entry point, when an FL offset appears in code, or when a file passes 800 lines.

The platform holds no feature. With no mod loaded it adds the Mods menu, its settings window, a badge that marks the
modded FL and the run-state file. A hook sits in FL only when a loaded mod asked for the service behind it.

## Hooks and anchors

FL Studio's engine is compiled Pascal. The platform reaches it two ways, both tied to the exact FL build:

- **Published methods**, through the RTTI map of the build (`tools/rtti_map.py` makes it from FL's engine). A hook
  swaps the code pointer in the class's method table. FL binds form handlers by name when it creates its forms, so
  these hooks are registered before FL's engine runs.
- **Anchors**: unpublished functions, globals and field offsets, by name, in one JSON file per target and build.
  Every function anchor carries the first bytes of its function, and the file carries the engine's SHA-256. An anchor
  whose bytes don't match is unavailable; nothing is guessed. Inline hooks patch anchored functions.

One hook per target: a second hook on the same method or anchor is refused and logged.

A service whose anchors are missing reports itself unavailable, and the mods that need it say so to the user. FL
keeps running.

Rules that hold everywhere: FL on disk is never modified; FL's licensing is never read, mapped or touched; work
happens through FL's own functions on FL's main thread; one user action is one undo step; the audio thread gets no
lock, no allocation and no added latency.

## Mods and the two APIs

A mod exports one function, `fm_mod_main`. The loader calls it once on FL's main thread, before FL's engine has
loaded. There the mod registers commands, menu items, event callbacks and hooks. Mods never include or call each
other; what two mods share is a platform service.

The loader reads every `mods/*/mod.json`, orders by dependencies, then `order`, then id, and passes each through the
**gate**. A refusal has a reason the user sees in FL and in the manager. A mod that fails never stops FL or another
mod. The manager evaluates the same rules; both run the cases in `tests/shared_cases.json`.

| | Public SDK | Internal API |
|---|---|---|
| For | anyone | first-party mods in this repository, until they move to the SDK |
| Interface | [`sdk/include/fruitymods.h`](../../sdk/include/fruitymods.h): the table `FMHost` | the platform's headers |
| Linking | against nothing of ours | platform functions resolved at load |
| Versioning | `api` in `mod.json`; the table only grows, `FM_HAS` checks a field | a hash of the platform's headers stamped into `mod.json` by the build; must match |
| Portability | everything but the `raw` capability holds on every FL build, CPU and OS the platform supports | per target |

The SDK is the contract. The internal API is a debt: a list of the platform functions each first-party mod imports is
checked in, and the build fails when that list grows (planned). A platform service joins the SDK as a capability
when a mod needs it.

## The manager

`FruityModsKit` holds the logic (catalog, install and update, the gate, settings, launch, recent projects) and uses
Foundation only. Its OS calls go through one protocol, `HostOS`. Two frontends sit on it: the command line
`fruitymods`, whose `--json` output is the contract for any other frontend, and the SwiftUI window for macOS.

## Build and tests

| Command | Does |
|---|---|
| `make` | the platform and every mod under `mods/`, in `build/` |
| `make app` | `build/Fruity Mods.app`, ad-hoc signed |
| `make test` | every suite below; needs no FL Studio |
| `make dist`, `make install` | the release files in `dist/`; install them as a user would |
| `cmake --preset <target> && ctest` | the portable parts and the conformance suites on any target (planned) |

Suites: the fake-FL scenarios (`tests/native`: a stand-in executable gets the platform injected and plays FL), each
mod's pure logic tests (`mods/<id>/tests`), the loader and gate on fake mods, `tests/boundaries.sh`, the SDK
template and Radial Tools built as a third party would, the manager's unit and command-line tests, the installer in
a temporary home, and the conformance suites of [porting.md](porting.md) (planned).

No test starts FL Studio. A change to the FL layer also needs a run in a real FL; the pull request says what was
checked there, and a maintainer repeats it.

## Release

`make dist` builds `dist/`: `FruityMods-<version>-<target>.zip` (the app with the platform and the first-party mods
inside), its `.sha256`, `catalog.json` and `get.sh`. `tools/release.sh` publishes `dist/` as a GitHub release and
asks before doing anything. The app updates the platform and its mods together from the new bundle, so the internal
API can't fall out of step.

## Built and planned

| Piece | State |
|---|---|
| Platform, loader, gate, hooks, anchors, FL services, the four first-party mods, the manager, the SDK at API 0.2 | built, macOS arm64, FL 26.2.0.5708 |
| Folders `core`, `hook`, `fl`, `ui`, `dev`; the boundary test | built |
| `os.h`, `arch.h`, `abi.h`, `native_view.h` with macOS behind them; conformance suites | planned |
| Anchors and maps per target; maps checked in; `tools/anchors/verify.py` | planned (today: `platform/anchors/<build>.json`, maps made by `make maps`) |
| `core` and `hook` in portable C (today: Objective-C) | planned |
| `fl` and `ui` in portable C | planned, one service at a time |
| CMake build, Windows and x64 stubs, CI | planned |
| `HostOS` and the separate command-line target (today: one executable, OS calls passed in as closures) | planned |
| The internal-API list; SDK capabilities beyond `undo`, `track_menu`, `mixer_events`, `clip_events`, `raw`, `paint` | planned |
| A catalog of third-party mods | planned |

## Further reading

- [writing-a-mod.md](writing-a-mod.md), [anchors.md](anchors.md), [porting.md](porting.md),
  [code-style.md](code-style.md), [CONTRIBUTING.md](../../CONTRIBUTING.md)
- [sdk/README.md](../../sdk/README.md) and [sdk/docs/manifest.md](../../sdk/docs/manifest.md)
- [app/README.md](../../app/README.md): the manager and its command line
