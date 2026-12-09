<p align="center"><img src="docs/images/icon.png" width="128" alt="Fruity Mods icon"></p>

<h1 align="center">Fruity Mods</h1>

<p align="center">Mods for FL Studio 2026 on Apple Silicon Macs.</p>

Fruity Mods runs a second FL Studio beside your usual one, with mods loaded inside it. It uses your own FL settings,
plug-ins and projects. FL Studio on disk stays untouched: its own icon still starts plain FL, and a project you save
with mods opens in plain FL as an ordinary project.

![The Playlist with Sync Workflow: a channel group, knobs on the track headers and the chain panel](docs/images/hero.png)

## Install

The repository is private for now, so the download goes through the GitHub CLI. Sign in once with `gh auth login`
(an account with access to the repository), then run in Terminal:

```
gh release download --repo qhashofficial/fruity-mods --pattern get.sh --output - | bash -s -- --with sync,ara,radial
```

The script checks your Mac, verifies the download's checksum, puts **Fruity Mods** in Applications, finds FL Studio
and installs the three mods. Run the same line again to update. Once the repository is public, plain `curl` will do and
`gh` won't be needed.

Requirements:

- A Mac with Apple Silicon (M1 or later), macOS 13 or later.
- FL Studio 2026, build 26.2.0.5708 (FL Studio > About shows the build). Fruity Mods reads FL's internals, so every
  FL build needs its own support.
- Your own FL Studio licence. Fruity Mods adds nothing to FL's licensing and never touches it.

## Mods

### Sync Workflow

![Channel group in FL's mixer](docs/images/mixer-channel-group.png)

- Playlist track N plays through mixer track N. Names, colors and selection follow between the two.
- **Create channel group** (Control + G): the selected tracks go under a group track whose mixer track they send into,
  in the group's color, with separators around it in the mixer.
- Volume, pan and stereo knobs and a level meter on every track header, and the **chain panel**: the selected track's
  effects under the Playlist's pattern list.
- A **+** on every track header adds an instrument to that track: FL's instrument track on the track's own mixer track,
  inside its group, in the track's color. Its list has your last used instruments and copies of the project's own.
- **Duplicate** a track or a whole group with its mixer tracks (right-click the +, or the track menu), or copy and paste it
  with Control + C and Control + V, right below in the same group.
- **Sync patterns**: an instrument added to a track gets a pattern of its own (⇄ on its clip) whose instrument follows
  the clip from track to track; Control + Option on the Playlist puts a new instrument or pattern where you let go.
- Drag a track header to move the track with its mixer track. **Add sync track** in a track's menu adds a track and its
  mixer track right below.

<img src="docs/images/add-instrument.png" width="372" alt="The + on the track headers, with two instruments added">

### ARA2 Support

- Melodyne and other ARA2 plug-ins (VST3 or Audio Unit) edit audio clips in place, as in other DAWs: **Edit with
  Melodyne** in a track's menu.
- The plug-in edits every audio clip that plays through its mixer track. It works on its own, with or without Sync
  Workflow.

### Radial Tools

<img src="docs/images/radial-tools.png" width="260" alt="Radial Tools ring">

- Control + middle mouse button over the Playlist or the Piano roll opens a ring of that editor's tools at the pointer,
  one wedge per tool, in your FL theme's colors.
- Move toward a tool and let go to pick it; a tap keeps the ring open for a click.

### Splice Browser

- A SPLICE tab in FL's Browser with Splice's own Splice Sounds plug-in in it: sign in, search, preview and drag samples
  into FL. Control + S opens it and goes back.
- It fills the Browser and follows its size; previews play through FL's mixer, in time with FL.
- Search with Sound: the mod runs Splice's own Listener plug-in for one capture of FL's master, nothing in the project.

## The Fruity Mods app

![Launch screen](app/docs/screenshots/launch.png)

- **Launch** starts FL Studio with mods beside your usual FL. While it runs, the Dock shows a MODS badge on it.
- **Library**: turn mods on and off, install, update and remove them, change their settings.
- **Projects**: your recent projects, opened with mods in one click, and their backups.
- **Settings** and **About**: which FL Studio to use, backups, updates, versions and the log.

| Library | Projects |
|---|---|
| ![Library](app/docs/screenshots/library.png) | ![Projects](app/docs/screenshots/projects.png) |
| **Settings** | **About** |
| ![Settings](app/docs/screenshots/settings.png) | ![About](app/docs/screenshots/about.png) |

In FL, the **Mods** menu holds each mod's commands and **Settings…** (Control + comma).

## Where things live

| What | Where |
|---|---|
| The app | `/Applications/Fruity Mods.app` (`~/Applications` when `/Applications` isn't writable) |
| Platform, mods, settings | `~/Library/Application Support/Fruity Mods` |
| Project backups | `~/Library/Application Support/Fruity Mods/Project Backups` |
| Logs | `~/Library/Logs/Fruity Mods` |

## Uninstall

```
"$HOME/Library/Application Support/Fruity Mods/uninstall.sh"
```

It removes the app, the platform and the mods. Your settings, mod data and project backups stay; add `--purge` to
remove them and the logs too. The app's About page has the same **Uninstall…** button.

## Build from source

Needs the Xcode Command Line Tools and an Apple Silicon Mac.

```
make            # the platform and the mods, in build/
make test       # every test suite (no FL needed)
make dist       # the release zip, its checksum, catalog.json and get.sh, in dist/
make install    # make dist, then install it as a user would
```

## Docs

- [Getting started](docs/guide/getting-started.md)
- [Sync Workflow](docs/guide/sync-workflow.md), [ARA2 Support](docs/guide/ara.md), [Radial Tools](docs/guide/radial-tools.md), [Splice Browser](docs/guide/splice.md)
- [The Fruity Mods app](docs/guide/app.md), [Backups and recovery](docs/guide/backups.md)
- [Troubleshooting](docs/guide/troubleshooting.md), [FAQ](docs/guide/faq.md)
- For developers: [Architecture](docs/dev/architecture.md), [SDK](sdk/README.md) (write your own mod)

## Licence

The platform, the app and the first-party mods are private for now; all rights reserved. The SDK in `sdk/` is MIT
(`sdk/LICENSE`). FL Studio is a trademark of Image-Line; Fruity Mods isn't made or endorsed by Image-Line.
