# mod.json

A JSON object in the mod's folder. The folder's name is the mod's id.

```json
{
  "manifest": 1,
  "id": "radial", "name": "Radial Tools", "version": "0.1.0",
  "description": "Control + middle mouse button over the Playlist or the Piano roll opens a radial tool picker.",
  "author": "Fruity Mods", "homepage": "",
  "api": "0.2", "platform": "0.1.0",
  "fl_builds": ["26.2.0.5708"], "capabilities": ["raw", "paint"], "depends": [], "order": 30,
  "library": "radial.dylib",
  "settings": [{"key": "radial.trigger", "label": "Opens with", "type": "choice", "default": "control+middle",
                "options": [["control+middle", "Control + middle button"], ["shift+middle", "Shift + middle button"]], "help": "…"}]
}
```

| Field | Required | Meaning |
|---|---|---|
| `manifest` | yes | the format of this file: `1` |
| `id` | yes | `[a-z][a-z0-9_]{1,23}`, equal to the folder's name; prefixes the mod's commands and setting keys |
| `name` | yes | shown in the Mods menu (the mod's section), the settings window and the app |
| `version` | yes | the mod's version, shown to the user |
| `api` | yes | the Fruity Mods API it was built for, `"<major>.<minor>"` (README, ABI) |
| `description`, `author`, `homepage` | no | shown in the app |
| `channel` | no | `"nightly"`: still in development. Library > Available lists it only while Nightly mods is on, and `FruityMods install` needs `--nightly`; installed by any route, it is marked Nightly and loads and updates like any other mod. Without the field the mod is released. The release's `catalog.json` carries it. |
| `platform` | no | the oldest platform version it runs on, `"0.1.0"` |
| `internal_abi` | no | first-party mods only, stamped by the monorepo's build; must equal the platform's |
| `fl_builds` | no; required with `raw` | the FL builds it runs on; another build refuses it |
| `capabilities` | no | services it uses: `undo`, `track_menu`, `mixer_events`, `clip_events`, `raw`, `paint` |
| `depends` | no | ids of mods that must be loaded first |
| `order` | no | load rank after dependencies, default 100 (lower loads first; ties by id) |
| `library` | no | the dylib's file name, default `<id>.dylib` |
| `objc_prefix` | when the dylib defines Objective-C classes | every class name starts with it |
| `settings` | no | the mod's settings page and defaults, rows below |

## Settings rows

`settings` is an array; each row an object. The page shows the rows in order.

| Field | Meaning |
|---|---|
| `key` | the setting's key, `<id>.<name>`; for `shortcut` rows `shortcuts/<id>.<command>`; none for `section` |
| `label` | the row's text |
| `type` | `bool`, `text`, `color` (`"#RRGGBB"`), `choice`, `shortcut`, `section` (a heading), `action` (a button), `hidden` (a default without a row) |
| `default` | the value while the user has set none, or set one of the wrong type |
| `help` | one or two sentences under the row |
| `options` | `choice` only: `[[value, label], …]`; `value` is the stored JSON value |
| `command` | `action` only: the command the button runs (`<name>` of this mod) |
| `title` | `action` only: the button's text |

Values live in one `settings.json` shared by FL and the Fruity Mods app; a key no mod declares is kept as it is.
