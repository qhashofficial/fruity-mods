# Radial Tools

Radial Tools puts FL's tools on a ring at the pointer, in the Playlist and in the Piano roll, so you switch tools
without going to the toolbar.

<img src="../images/radial-tools.png" width="300" alt="The Playlist's ring, Delete highlighted, Paint the current tool">
<img src="../images/radial-tools-piano-roll.png" width="300" alt="The Piano roll's ring, Slice highlighted, Draw the current tool">

## Use it

| Gesture | Does |
|---|---|
| Control + middle button over the Playlist or the Piano roll's notes | opens that editor's ring at the pointer |
| Move toward a tool, let go | picks that tool: the direction counts, the pointer doesn't have to reach the icon |
| Press and let go without moving | keeps the ring open: click a tool to pick it |
| Let go in the center, Esc, or the right button | closes the ring, the tool stays as it was |
| Any other key, or FL losing the focus | closes the ring |
| A click anywhere else in FL while the ring is open | closes the ring; the click does what it always does (a click on the editor's grid only closes it) |
| **Mods > Radial Tools > Open tool picker** | opens the ring in the middle of the editor you work in (the Piano roll when it has the focus, else the Playlist) |

Each tool has its own wedge. The wedge under the pointer lights up, its name shows in the center and FL's hint bar
shows its full name. The ring shows the editor's own tools, with FL's icons, in its toolbar's order:

- Playlist: Draw, Paint, Delete, Mute, Slip, Slice, Select, Zoom, Playback.
- Piano roll: Draw, Paint, Paint in drum sequencer mode ("Drum paint" in the ring), Delete, Mute, Slice, Select, Zoom,
  Playback.

The current tool's icon has its color from FL's toolbar. Picking a tool is the same as clicking it in FL's toolbar, and
it makes no undo step, as in FL. Each editor keeps its own current tool.

The ring takes its colors from FL's theme: the toolbar's ground, FL's text color and FL's panel lines. FL draws it, in
the editor's own frame, so FL's windows cover it as they cover the editor.

Near the editor's edges the ring moves inward to stay whole. Nothing is picked until the pointer has moved a little
(Move to pick), so a press and release at the edge never picks the wedge that happens to lie under the pointer. A
Control + middle press while a ring is open opens a fresh one at the new place.

The middle button alone still pans, and Option + middle button still scrolls the time, as in plain FL.

## Settings

| Setting | Default | What it does |
|---|---|---|
| Opens with | Control + middle button | The trigger. Command + middle button replaces FL's vertical zoom drag; Shift + middle button is the third choice. |
| Menu size | Medium | The ring's radius and how far the pointer travels to pick a tool: Small, Medium or Large. |
| Tap length | 0.3 s | A press let go sooner than this, without moving, keeps the ring open for a click. |
| Move to pick | 4 points | How far the pointer moves from the press before a wedge lights up and can be picked. |
| Tool name in the center | on | The name of the wedge under the pointer, in FL's menu font. |
| Shadow | on | A soft shadow around the ring. |
| Editors: Playlist, Piano roll | on | Where the ring opens; an editor switched off keeps FL's Control + middle. |
| Tools in the Playlist's ring | all on | One switch per tool; a tool you turn off leaves that ring. With every tool off the press stays FL's. |
| Tools in the Piano roll's ring | all on | The same for the Piano roll's ring. |

## Limits

The ring is not in FL's event editor. It shows the tools FL's toolbar shows: a tool FL hides there (Interpolate in most
views) isn't in the ring either.
