# Getting started

Fruity Mods starts a second FL Studio with mods inside it. Your usual FL keeps running as it is, and both use the same
FL settings, plug-ins and projects.

## Install

You need an Apple Silicon Mac with macOS 13 or later, FL Studio 2026 build 26.2.0.5708 and your own FL licence.

The repository is private for now, so you download through the GitHub CLI. Sign in once with `gh auth login`, then:

```
gh release download --repo qhashofficial/fruity-mods --pattern get.sh --output - | bash -s -- --with sync,ara,radial
```

The installer:

1. checks for Apple Silicon and macOS 13;
2. downloads the release zip and stops if its checksum doesn't match;
3. moves **Fruity Mods.app** to `/Applications` (`~/Applications` when `/Applications` isn't writable);
4. finds FL Studio, checks its build, installs the platform and the mods named after `--with`;
5. opens the app.

| Option | Does |
|---|---|
| `--with sync,ara,radial` | installs these mods (leave one out to skip it; you can add it later in the app's Library) |
| `--fl "/Applications/FL Studio 2026.app"` | uses this FL Studio instead of the one it finds |
| `--from <folder or zip>` | installs from a local release instead of downloading (`make install` uses this) |
| `--no-open` | doesn't open the app at the end |

Run the same line again to update. Your settings stay.

## First start

1. Open **Fruity Mods** from Applications.
2. The Launch screen shows three green lights: FL Studio found and supported, the platform installed, the mods that
   will load.
3. Click **Launch FL Studio with mods**.

A second FL Studio opens. You can tell it apart by the **MODS** badge on its Dock icon and the **Mods** menu in its
menu bar.

<img src="../images/mods-menu.png" width="256" alt="The Mods menu">

The Mods menu has one section per mod, then **Settings…** (Control + comma), **Open Fruity Mods** and the version.

## Settings in FL

**Mods > Settings…** opens the same settings the app shows: one page for Fruity Mods itself and one per mod. A change
applies at once, in FL and in the app. The switches on the left turn a mod on or off; that takes effect the next time
FL starts.

![The settings window in FL](../images/settings-window.png)

## Next

- [Sync Workflow](sync-workflow.md): tracks and mixer tracks in step, channel groups, knobs, the chain panel.
- [ARA2 Support](ara.md): Melodyne on Playlist clips.
- [Radial Tools](radial-tools.md): FL's tools on a ring.
- [Splice Browser](splice.md): Splice Sounds in a tab of FL's Browser.
- [The app](app.md), [backups](backups.md), [troubleshooting](troubleshooting.md).
