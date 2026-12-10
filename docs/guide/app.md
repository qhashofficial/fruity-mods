# The Fruity Mods app

The app installs and configures mods and starts FL Studio with them. Its sidebar has five screens; the **Launch FL
Studio** button stays at the bottom of every one.

## Launch

![Launch](../../app/docs/screenshots/launch.png)

- **Launch FL Studio with mods** starts a second FL beside your usual one, with your own FL settings, plug-ins and
  projects. If FL with mods already runs, the button brings it to the front.
- Three lights show what's ready: FL Studio (found, and whether its build is supported), the platform, and the mods
  that will load.
- **Recent projects** opens a project with mods in one click.

Only one FL with mods runs at a time. Your usual FL can run beside it.

## Library

![Library](../../app/docs/screenshots/library.png)

- **Installed**: your mods, each with a switch. A switch applies the next time FL starts.
- **Available**: mods you can install. **Updates**: newer builds, with **Update**.
- **Nightly** mods are still in development: Available lists them only while **Nightly mods** is on in Settings, with
  a **Nightly** mark. A nightly mod you installed stays, loads and gets its updates either way.
- Select a mod to see its version, its state and its settings. **Remove…** takes it out; its settings stay, so
  installing it again brings them back.

States you can see: **On**, **Off**, **Needs restart** (changed while FL runs), **Refused** or **Failed** with the
reason (for example "made for FL 26.2.0.5708, this is FL …").

## Projects

![Projects](../../app/docs/screenshots/projects.png)

Your recent projects: FL's own recent list plus the projects you opened with mods, newest first.

- **Open with mods** opens the project in FL with mods, starting FL if needed.
- The **⋯** button: **Show in Finder**, and the project's backups with **Restore as a copy…**. See
  [Backups and recovery](backups.md).

## Settings

![Settings](../../app/docs/screenshots/settings.png)

The same pages as **Mods > Settings…** in FL; a change here reaches a running FL at once. The Fruity Mods page:

| Setting | What it does |
|---|---|
| FL Studio | The FL Studio to start. **Find automatically** or **Choose…**; the build shows whether it's supported. |
| Back up projects when they are opened | A copy of each project FL with mods opens, made before FL reads it: from the app (Launch with a project, Open with mods) and inside FL (File > Open, recent projects, the Browser, a drop, the Finder). New projects, templates and FL's demos aren't copied. On by default. |
| Backups kept per project | 5, 10 (default), 25, 50 or All; the oldest go first. |
| Backups folder | **Show in Finder**. |
| Update channel | **Stable**: the latest release on GitHub. **Local build**: a folder you built with `make dist`. |
| Check for updates automatically | Looks for a new release when the app starts. |
| Nightly mods | Library also lists mods that are still in development. They can change or break with any update. Off by default; turning it off removes nothing. |
| Log level | **info**, or **debug** to log every event and click. |

## About

![About](../../app/docs/screenshots/about.png)

- Versions of the app, the platform, the mod API and FL Studio, and whether FL runs with mods now.
- **FL Studio log** and **App log**, with a filter, and **Reveal log** in Finder.
- **Copy diagnostics** copies the versions, your FL build, macOS and every mod's state, ready to paste into a bug
  report.
- **Uninstall…** removes Fruity Mods (see the [README](../../README.md#uninstall)).

## Crash banner

When FL with mods quits unexpectedly, a banner shows on every screen until you dismiss it. If FL stopped while a mod
was loading, the banner names the mod ("FL Studio quit while loading ARA2 Support") and offers **Turn ARA2 Support off**, so FL starts
with the other mods.

## Command line

The app binary is also a command-line tool:

```
"/Applications/Fruity Mods.app/Contents/MacOS/FruityMods" list
```

Commands: `setup`, `list`, `install <id>`, `remove <id>`, `enable <id>`, `disable <id>`, `launch [project]`, `update`,
`uninstall [--purge]`. Details in [app/README.md](../../app/README.md).
