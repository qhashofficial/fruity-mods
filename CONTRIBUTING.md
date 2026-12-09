# Contributing to Fruity Mods

Draft. It describes how the project is meant to take contributions; parts marked **planned** are not in place yet.

Fruity Mods is a mod platform for FL Studio. Today it runs on macOS on Apple Silicon with FL Studio 2026, build
26.2.0.5708. It is built to grow in four directions, and each has a guide:

| You want to | Read | You touch |
|---|---|---|
| write a mod | [docs/dev/writing-a-mod.md](docs/dev/writing-a-mod.md) | your own folder or repository; nothing here |
| support a new FL build | [docs/dev/anchors.md](docs/dev/anchors.md) | data files under `anchors/` and `maps/` |
| port to another OS or CPU | [docs/dev/porting.md](docs/dev/porting.md) | `platform/os/<os>`, `platform/hook/arch/<arch>`, `launcher/<os>` |
| change the platform, a first-party mod or the manager | [docs/dev/architecture.md](docs/dev/architecture.md) | `platform/`, `mods/`, `app/` |

The maintainers work on macOS. Other targets are welcome and reviewed, and they are built by the people who need
them.

## Rules that are not up for discussion

- FL Studio on disk is never modified. The platform lives in memory of a second FL process the user starts on purpose.
- Nothing reads, maps, hooks or changes FL's licensing, registration or activation. A change that does is closed.
- A project saved with mods opens in plain FL as an ordinary project.
- Work goes through FL's own functions on FL's main thread. One user action is one undo step.
- The audio thread gets no lock, no allocation and no added latency.
- The public C ABI (`sdk/include/fruitymods.h`) only grows: fields are appended, nothing moves or changes meaning.
- Use your own FL Studio licence for testing, and official plug-ins.

## Set up

- An Apple Silicon Mac, macOS 13 or later, the Xcode Command Line Tools, Python 3.
- FL Studio in the supported build, for anything you want to see running. The tests don't need it.
- Planned: CMake and Ninja for the cross-target checks.

```
make            # the platform and the mods, in build/
make test       # every test suite; no FL Studio needed
make app        # build/Fruity Mods.app
make install    # a release built from your checkout, installed as a user gets it
```

`make test` never starts or touches your FL Studio. The native tests run a stand-in executable with the platform
injected; logs and settings go to a temporary folder.

## Where things go

| Folder | Holds |
|---|---|
| `platform/core`, `hook`, `fl`, `ui` | the platform, portable; no OS header |
| `platform/os/<os>`, `platform/hook/arch/<arch>` | one OS, one CPU (planned; today the macOS code is still mixed into the folders above) |
| `platform/anchors`, `platform/maps` | data per FL build |
| `mods/<id>` | a first-party mod: `mod.json`, sources, `anchors/`, `tests/` |
| `sdk` | the public header, the template mod, the SDK's docs |
| `app` | the manager: `FruityModsKit` (logic) and its frontends |
| `tests` | suites that cut across the above; a mod's own tests live in the mod |
| `tools` | contributor tooling: the RTTI map, the FL install check, packaging |
| `docs/guide`, `docs/dev` | for users; for contributors |

`tests/boundaries.sh` enforces the layering: the platform includes no mod, a mod includes no other mod, a mod exports
only `fm_mod_main`, no FL offset is written in code, no source file passes 800 lines. Run it before you push; it is
part of `make test`.

## Code and comments

[docs/dev/code-style.md](docs/dev/code-style.md) is the standard for code and comments. Three things specific to
this layout:

- A header that crosses a layer or a module is plain C: UTF-8 strings, fixed-width integers, structs that start with
  their size, callbacks with a context pointer.
- A file that needs one OS is named for it (`shell_macos.m`) or lives in `platform/os/<os>`.
- Anything that knows an FL offset or an FL function goes through a named anchor.

## What a change needs

- **Tests.** New logic comes with a test that runs without FL: a pure test beside the code, a fake-FL scenario, or
  a fake `FMHost` for an SDK mod. A bug fix comes with the test that failed before it.
- **A run in FL** when you touched the FL layer, a hook or a first-party mod. Say in the pull request which FL build
  you used and what you did; for a new FL build or a port, the smoke checklist of the guide. No test in this
  repository starts FL, so a maintainer repeats your steps before merging.
- **Docs.** A user-visible change updates `docs/guide/`. A new SDK function has its comment in the header, a line in
  `sdk/README.md` and the layout recorded (`tests/sdk_build.sh --record-layout`).
- **No behaviour change hidden in a move.** A commit either moves or renames code, or changes what it does.

## Commits and pull requests

- Title: `type(scope): summary`, lower case, no full stop. Types: `feat`, `fix`, `refactor`, `test`, `docs`, `build`,
  `chore`. Scope: `platform`, `sdk`, `app`, a mod's id, `anchors`, `arch`. Then one plain sentence that says what
  changed.
- One topic per pull request. `make test` green.
- A pull request that adds to the SDK says which mod needs the function. One that adds an import of an internal
  platform function to a first-party mod says why the SDK can't serve it (planned: a checked-in list makes the build
  ask).

## Reporting a bug

Include FL Studio's build (FL Studio > About), the Fruity Mods version and commit (the last line of FL's Mods menu),
which mods were on, the steps, and `~/Library/Logs/Fruity Mods/fruitymods.log`. The manager's About page has
**Copy diagnostics**. If FL crashed, attach FL's crash log too. Check first that plain FL doesn't do the same.

## Third-party mods

You don't need this repository's permission to publish a mod: build on the SDK and ship it from your own. A mod runs
inside FL with full access to the user's session, so say what yours does and publish its source. Planned: a catalog
here, one entry per mod by pull request, which the manager lists.
