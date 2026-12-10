# Fruity Mods.app

The manager for Fruity Mods: it installs, removes, updates and configures mods, and starts FL Studio with them as a
second instance beside the usual one. The same binary is the command line the installer and the tests use, so every
install step exists once, in `FruityModsKit`. How it fits with the platform and the mods:
[docs/dev/architecture.md](../docs/dev/architecture.md).

![Launch](docs/screenshots/launch.png)

| Library | Projects |
|---|---|
| ![Library](docs/screenshots/library.png) | ![Projects](docs/screenshots/projects.png) |
| **Settings** | **About** |
| ![Settings](docs/screenshots/settings.png) | ![About](docs/screenshots/about.png) |

## Build and test

SwiftPM only (the command line tools are enough), macOS 13 or later, Apple silicon.

```
make app            # build/Fruity Mods.app, with build/platform and build/mods inside when they are built
make test-app       # the Kit's unit tests (swift test --package-path app)
make test-app-cli   # the command line in a temporary home against the built app
app/tools/screenshots.sh   # the pictures above, drawn by the app in a demo home
```

`app/bundle.sh [<out.app>]` assembles the bundle: release binary, `Info.plist`, the icon from `assets/icon`, the
platform and the mods, an ad-hoc signature. It installs nothing.

## Command line

```
FruityMods setup [--fl <app>] [--with a,b] [--nightly] [--catalog <folder>]
FruityMods list [--json]
FruityMods install <id> [--from <folder>] [--nightly] | remove <id> | enable <id> | disable <id>
FruityMods launch [project]
FruityMods update [--from <folder>]
FruityMods uninstall [--purge]
```

Exit 0, or 1 with one line on stderr. Without a command the binary opens the window.

A nightly mod (`"channel": "nightly"` in its mod.json, still in development) installs only with `--nightly` or with
Nightly mods on (`app.nightly` in settings.json); `setup` checks `--with` before it changes anything, and
`setup --nightly` turns the setting on. An installed nightly mod is never refused, so updates reach it.

## Environment

Every place the app touches can be moved, which the tests and the demo do: `HOME`, `FLMODS_SUPPORT_DIR`,
`FLMODS_LOG_DIR`, `FLMODS_APPS_DIR` (where the app lives and is removed from), `FLMODS_SEARCH_DIRS` (where FL Studio is
looked for, Spotlight then off), `FLMODS_FL_REG` (FL's `reg.xml`, read for its recent projects only),
`FLMODS_BUNDLE_DIR` (instead of the app's Resources), `FLMODS_OPEN_TOOL` (instead of `/usr/bin/open`). For the
screenshots: `FRUITYMODS_SCREEN` (the first screen) and `FRUITYMODS_SNAPSHOT` (a PNG path: draw the window, then quit).
