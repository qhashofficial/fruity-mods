# Troubleshooting

Start with the app's **About** screen: it shows the versions, whether FL runs with mods, and FL's log with a filter.
**Copy diagnostics** gives you text to paste into a bug report.

## "FL Studio … isn't supported by this Fruity Mods"

Fruity Mods reads FL's internals, and each FL build needs its own support. This release supports **FL Studio 2026
build 26.2.0.5708**; FL Studio > About shows yours.

- After FL updated itself, wait for a Fruity Mods release for the new build. Plain FL keeps working meanwhile.
- With several FL Studio apps on the Mac, pick the supported one in **Settings > FL Studio > Choose…**.
- The Launch button stays off while the build isn't supported, and the sidebar says why.

## "FL Studio wasn't found"

The app looks in `/Applications`, `~/Applications` and through Spotlight. **Settings > FL Studio > Choose…** points it
at your copy.

## macOS blocks the app

The app isn't signed by a registered Apple developer yet. Installed with the terminal line, it opens normally. If you
copied it some other way (a zip downloaded in a browser, AirDrop), macOS may say it can't check the app:

- Right-click **Fruity Mods** in Applications, choose **Open**, then **Open** again; or
- run `xattr -dr com.apple.quarantine "/Applications/Fruity Mods.app"` in Terminal.

## Mods don't load

FL starts, but a mod's commands or features are missing.

1. Check that you started FL from the Fruity Mods app. FL's own icon starts plain FL, without the **MODS** badge.
2. Open **Library**: a mod that didn't load shows **Refused** or **Failed** with the reason. The common ones:

| Reason | Fix |
|---|---|
| turned off | switch it on, then restart FL with mods |
| made for FL 26.2.0.5708, this is FL … | your FL build isn't supported (above) |
| built for another Fruity Mods build: update it | update Fruity Mods; the app and its mods update together |
| needs the mod …, which isn't loaded | install or switch on that mod first |

3. Still nothing: **About > FL Studio log**. Lines start with the mod's id, for example `[sync]`. Set **Log level** to
   **debug** for more, and reproduce the problem.

If FL Studio is set to **Open using Rosetta** (Finder, Get Info on the app), turn that off: mods need FL running
natively.

## FL with mods quit: the crash banner

The app shows a banner when FL with mods quit unexpectedly.

- **"FL Studio quit while loading ARA2 Support"** (or another mod): click **Turn ARA2 Support off** and launch again. FL starts with the
  other mods; send the log with your report.
- **"FL Studio quit while Fruity Mods was starting"**: the problem is in the platform. Check the log, or launch plain
  FL from its own icon meanwhile.
- **"FL Studio with mods quit unexpectedly"**: it happened while you worked. Your project's backup is under
  **Projects > ⋯**.

**Dismiss** hides the banner.

## A setting changed but nothing happened

- Turning a mod on or off applies when FL starts again.
- Every other setting applies at once, in FL and in the app.

## Shortcuts don't fire

Mods' shortcuts use the Control key: Control + G, not Command + G. FL keeps the keys while a text field has focus
(renaming a track, typing a search).

## Logs

| Log | Where |
|---|---|
| FL with mods (platform and mods) | `~/Library/Logs/Fruity Mods/fruitymods.log` (`.1` holds the previous 2 MB) |
| The app | `~/Library/Logs/Fruity Mods/manager.log` |

## The SPLICE tab says something is wrong

The tab says why and offers one button: **Open Splice** when Splice Sounds isn't installed, **Try again** when it
didn't load, **Load** when FL closed while it was loading. An expired Splice Sounds shows Splice's own page with an
Update button: update it in Splice's app, then **Mods > Splice Browser > Reload Splice Sounds**. See [Splice Browser](splice.md).
