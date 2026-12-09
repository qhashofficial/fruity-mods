# Backups and recovery

Before FL with mods opens a project, Fruity Mods copies the file. If a session goes wrong, you take an earlier copy
back from the app.

## What gets backed up

- Projects you open from the Fruity Mods app: **Open with mods** on the Launch or Projects screen, or `FruityMods
  launch <project>`. That includes opening one into an FL with mods that already runs.
- Projects you open inside FL with mods: **File > Open**, FL's recent projects, **Open** in FL's Browser, a `.flp`
  dropped on FL, or a double-click in the Finder while FL with mods runs.
- Not backed up: a new project, a template, FL's own demo projects.
- A project unchanged since its newest backup (same size and date) isn't copied again.

The copy is made before FL reads the file, even when you then answer **Cancel** to FL's question about unsaved
changes.

A failed copy never stops the project from opening. FL shows a note near the mouse, and the log says why.

## Where backups go

```
~/Library/Application Support/Fruity Mods/Project Backups/<project name> <8 characters>/<date and time>.flp
```

Each project has its own folder; the 8 characters tell apart two projects with the same name. Nothing lands in your
project folders or in iCloud. **Settings > Backups folder > Show in Finder** opens it.

| Setting | Default | What it does |
|---|---|---|
| Back up projects when they are opened | on | Turns backups on or off. |
| Backups kept per project | 10 | 5, 10, 25, 50 or All. When a project has more, the oldest go. |

## Restore a backup

1. Open **Projects** in the app.
2. Click **⋯** on the project's row and pick a backup by its date.
3. Click **Restore as a copy…** and choose where to save it.

The app writes a new file where you point it. It never overwrites your project.

You can also copy a `.flp` out of the backups folder in Finder: each one is a plain FL project.

## Mods and your projects

A project you save with mods is a plain FL project: plain FL opens it. What Sync Workflow did (routing, names,
colors, groups) is FL's own data, so it stays. The knobs and the chain panel only show FL's own values.

## Uninstall keeps backups

`uninstall.sh` leaves `Project Backups` in place. Only `uninstall.sh --purge` removes it.
