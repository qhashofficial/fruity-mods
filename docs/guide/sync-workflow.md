# Sync Workflow

Sync Workflow keeps FL's Playlist and mixer in step: each Playlist track plays through its own mixer track, in the same
order (track N on mixer track N until you add an unsync track). On top of that it adds channel groups, knobs and meters
on the track headers, the chain panel and track moves by drag.

Sync Workflow is a **nightly** mod: still in development, so it can change or break with any update. To install it,
turn on **Nightly mods** in the app's Settings (under Updates), then install it from **Library > Available**.

![Sync Workflow in the Playlist](../images/hero.png)

## Sync mode

With Sync mode on (the default):

- **Track N plays on mixer track N.** An audio clip plays through its track's mixer track, and so does the instrument
  of an instrument track or of a [sync pattern](#sync-patterns) on the track. Other patterns (a drum kit, a pattern you
  routed yourself) keep the routing you gave them.
- **Names and colors follow.** Rename or recolor a track and its mixer track follows, and the other way round.
- **Selection follows.** Click a track header and its mixer track becomes FL's current one, so the plug-in picker and
  the mixer's slots act on it. Select a mixer track and its Playlist track gets selected.
- **Inserts and deletes follow.** Insert or delete a Playlist track and the mixer tracks below shift with it. Insert a
  mixer track between used ones and an empty Playlist track appears at the same place.
- **One undo step.** Each action, with everything Sync does for it, is one step in FL's history.

## Sync and unsync tracks

A track is **sync** (the default) or **unsync**. Sync tracks take mixer tracks 1, 2, 3 … in Playlist order. An unsync
track is a plain FL track with no mixer track of its own: its clips play wherever FL routes them, and every track below
it keeps its mixer track. A small grey ring in its header's right strip, where a sync track shows its meter, marks it.

- **Add sync track** and **Add unsync track** in a track's menu add an empty track right below that track. Added below a
  group's track (or the group track), it joins the group. A sync track gets its mixer track at its place; an unsync track
  changes nothing in the mixer.
- **Make unsync** (on a sync track) deletes its mixer track: refused while that mixer track has effects or other tracks
  send into it. **Make sync** (on an unsync track) gives it a mixer track at its place. Each shows only where it applies.
  Group tracks stay sync, and FL's audio and instrument tracks keep the mixer track FL links them to.
- Moves, FL's inserts and deletes, groups and undo keep the pairs: moving a track past an unsync one moves no mixer track.
- The mark is saved with the project, in FL's own track data, and comes back when you open it.

Sync refuses a change that would break the pairing, and the hint bar says why: deleting a mixer track whose Playlist
track still holds clips, or deleting a track whose mixer track other tracks still send into.

Turn Sync mode off (Control + Shift + A, or the **Sync** button on the chain panel) and FL behaves as plain FL. Your
routing stays as it is.

## Channel groups

![A channel group in FL's mixer](../images/mixer-channel-group.png)

- **Create channel group** (Control + G, the Mods menu or a track's menu): the selected tracks go under a new group
  track at the first one's place. The group gets its own mixer track, and the tracks' mixer tracks send into it instead
  of Master.
- The tracks take the group's color, and FL's mixer gets a separator before and after the group.
- **Recolor a group** (its track's color, or its mixer track's in the mixer): its tracks take the new color with it.
  A track you colored yourself keeps its color.
- **Move a track in or out.** Drop a track inside a group and it joins: its mixer track sends into the group and both
  take the group's color. Drop it outside and it goes back to Master, and its track and mixer track lose the group's
  color: an instrument track gets its channel's color back, any other track FL's plain color. FL's own **Group with
  above track**, **Ungroup**, **Move up/down**, Shift + wheel and moving its mixer track left or right do the same.
- **Ungroup channels** (Control + Shift + G): the tracks go back to Master and lose the group's color and separators.
  The group track and its mixer track go too, unless they still hold clips or effects; a group mixer track that stays
  goes back in order in the mixer.

## Instruments on tracks

![The + on the track headers, with two instruments added in an empty project](../images/add-instrument.png)

Every track header tall enough for two lines (FL's default height and up) has a **+** in its top-right corner. Click it
and FL's instrument list opens for that track, with two sections above FL's own: **Last used**, the instruments you added
last, and **Copy with preset**, the instruments already in the project: a copy is a second channel with the same plug-in
and sound, for layering. FL's own **Add audio track** in that list makes this track an audio track on its own mixer
track.

<img src="../images/add-instrument-menu.png" width="265" alt="FL's instrument list for a track, Last used and Copy with preset on top">

What you pick lands on that track:

- The track becomes FL's instrument track (FL's icon left of its name) and plays on the track's own mixer track. In a
  group it stays in the group, and its mixer track keeps sending into the group's.
- A one-bar pattern of the instrument lies on the track, where FL puts the clip of a new instrument.
- A named track keeps its name and a colored one its color. Otherwise the track takes the instrument's name and a color:
  in a group a shade of the group's color, outside one the next color of a palette. The channel, its pattern and the clip
  take the track's color; no other track changes.
- On a track that already plays something (an instrument, clips, audio), a group track or an unsync track, the
  instrument goes onto a new track right below it, in the same group (a setting refuses it instead).
- It is one undo step.

The same happens with **Add instrument…** in a track's menu, a generator dragged from FL's Browser onto a track (several
at once: one per track, from that track down), FL's own + above the Playlist (FL picks the track) and Track mode >
Instrument track.

**F8** (FL's plug-in picker) works on the selected track while the Playlist has the keyboard: a generator you pick lands
on that track as above, and an effect goes into the track's mixer track. Opened from the Channel rack or the mixer, the
picker is FL's as always.

## Sync patterns

![Two instruments' sync patterns with the ⇄ on their clips, and a Control + Option ghost on track 3](../images/sync-patterns.png)

A pattern is a **sync pattern** or a plain FL pattern. The instrument of a sync pattern plays on the mixer track of the
track its clip lies on (the topmost one when its clips lie on several tracks) and follows the clip when you move it to
another track, which then takes the instrument's name when it has none and a color when it has FL's default one. A plain
pattern moves nothing: its instruments play where you send them.

- The patterns Fruity Mods makes are sync patterns: the pattern of an instrument added to a track (above) and the new
  patterns of Control + Option (below). The patterns FL makes (in the Channel rack, with a recording, by Split by
  channel) start plain.
- The **⇄** in the Channel rack's top bar shows whether the current pattern is a sync pattern (dim when it isn't). Click
  it to switch, as one undo step; **Sync pattern** in the Mods menu does the same.

  <img src="../images/sync-pattern-rack.png" width="325" alt="The ⇄ in the Channel rack's top bar">

- Switched on, the pattern's instrument goes to its track's mixer track in the same step. An unnamed track takes the
  instrument's name, a track in FL's default color a color as above, and the pattern that color when it has none of its
  own. A pattern with several instruments (a drum kit), or with none yet, can't be switched on. Switched off, nothing
  moves; from then on its instrument stays where it is.
- A sync pattern keeps one instrument: a step or a Piano roll note of another channel is refused, with a hint. If
  another instrument gets in another way (a paste, a MIDI file, a recording, a script), the pattern leaves sync mode,
  with a hint.
- The clips of sync patterns show the ⇄ at the right end of their title, when the clip is wide enough.
- The sync patterns are saved in the project and come back when you open it. A project saved before sync patterns
  existed opens with every pattern Sync was routing switched on, so it plays as before (a setting opens such projects
  with plain patterns instead). FL without Fruity Mods opens the project as usual and forgets its sync patterns at its
  next save.

**Control + Option.** Hold Control and Option over the Playlist: a ghost block one beat long sits at the beat under the
mouse and follows it; the mouse wheel makes it a beat longer or shorter (FL's zoom waits while you hold the keys). Let go:

- over an empty track, FL's instrument list opens for it, and what you pick lands there with its clip at the ghost;
- over an instrument track, a new empty sync pattern of its instrument lies at the ghost;
- over any other track, nothing changes and a hint says so.

Escape, Shift or Command added to the two keys, or the mouse leaving the grid drops the ghost.

## Duplicate, copy and paste a track

A right-click on a track's **+** opens a short menu: **Add sync track**, **Add unsync track**, **Duplicate track with
clips** and **Duplicate track (empty)**. The last two are in the track's own menu too.

- **Duplicate track with clips** puts a copy of the track right below it, in the same group: an instrument track with a
  copy of its channel (plug-in and sound included), its patterns copied and linked to the copy; a track's clips, its
  mixer track's effects, fader, pan, stereo separation and sends. The copy gets its own mixer track at its place; every
  track below keeps its own. **Duplicate track (empty)** does the same without clips and patterns.
- On a group track it duplicates the whole group with its tracks, as a new group right below it.
- An unsync track's copy is unsync too: the mixer doesn't change.
- An audio track (or a group holding one) isn't duplicated yet: FL's own copy of an audio track takes a mixer track of
  FL's choosing, often another track's. Duplicate refuses it with a hint.
- **Control + C** copies the selected track (with clips), **Control + Shift + C** without clips; **Control + V** pastes
  it right below the selected track, in that track's group. Command + C and Command + V stay FL's (clips, notes).
- Each is one undo step. FL asks before it copies more than four tracks at once (a group with four or more tracks):
  that question is FL's own, and No leaves everything as it was.

## Track headers

![Knobs on the track headers](../images/track-headers.png)

Every track with its own mixer track shows three knobs: **volume**, **pan** and **stereo separation**. They are the
mixer track's own controls.

| Gesture | Does |
|---|---|
| Drag up or down | changes the value; one undo step per drag |
| Command + drag | fine steps |
| Double-click, or Option + click | back to the default |
| Right-click | FL's own knob menu (automation clip, link to controller…) |

At the right edge of each header, the **track meter** shows the mixer track's level with FL's mixer colors, peak hold
and a clip mark. Click the clip mark to clear it; other clicks on that strip stay FL's.

## Chain panel

<img src="../images/chain-panel.png" width="280" alt="The chain panel">

The chain panel sits under the Playlist's pattern list and shows the effects of the selected track's mixer track, as
FL's mixer shows them. Master's effects stay at the bottom. Its slots are FL's mixer slots: everything below does what
the same gesture does in FL's mixer, with FL's own menus, dialogs and history entries. Each gesture is one undo step,
also where FL makes several entries for it (a solo, a drop of several effects).

| On a slot | Does |
|---|---|
| Click on an effect | shows or hides its editor (on the release, as FL) |
| Click on an empty slot | FL's plug-in list for that slot (setting **Click on an empty slot**: FL's plug-in picker) |
| Shift + click, or middle click, on an effect | FL's dialog to rename it, change its color and icon |
| Right-click | as FL's mixer: FL's plug-in picker on an empty slot, an effect's editor (setting **Right-click on a slot**: FL's slot menu) |
| Middle click on an empty slot | FL's menu of more plug-ins |
| Arrow left of the name | FL's slot menu (replace, delete, presets, move up or down, view editor, rename…); right-click: the picker |
| Drag an effect up or down | moves it to another slot: a line shows where it lands; Esc cancels |
| Shift + mouse wheel over a slot | swaps it with the slot above or below (an empty one too), as FL's mixer |
| Drop effects from FL's Browser on a slot | loads the first there (over an effect: replaces it), the others into the next empty slots; on the **+**: the first free slot, a new one when none is |
| Knob | the slot's mix (dry/wet): drag, Shift or Command + drag for fine steps, wheel for a step, double, Option or middle click for 100 %, right-click for FL's menu of that knob |
| Light | turns the slot on or off (an empty slot too); Command + click solos it, Shift + click keeps it out of solo (FL's padlock), right-click for FL's menu of that light (Solo, Lock …) |
| **+** under the list | FL's plug-in list for the next slot; Shift + click adds an empty slot, right-click opens the picker |
| Clock | FL's input latency menu |
| **Sync** | Sync mode on or off |
| Arrow at the top right | collapses the panel to its bar, or opens it |

A short panel shows whole rows with the **+** and Master right under them; the mouse wheel scrolls the rows and a thin
mark at the right edge shows where you are. Master shows only its effects: a drag or Shift + wheel there orders them
among the ones you see. Control + D shows or hides the panel. FL's keys for slots (1 to 0 switch slots) work in FL's
mixer, not in the panel.

## Moving tracks

<img src="../images/track-drag.png" width="250" alt="A track being dragged: the line shows where it lands">

- Press a track's name and drag up or down. A line shows where the track will land; let go to move it there. Its
  mixer track moves with it, effects and sends included.
- Esc cancels the drag, and so does letting go outside the header column. Near the top or bottom edge the list
  scrolls.
- A press with Command, Control, Shift or Option stays FL's: you still select several tracks that way.
- FL's own moves keep the pairs together too: **Move up/down** in a track's menu, Shift + mouse wheel on a header,
  moving a track left or right in the mixer.
- **Add sync track** and **Add unsync track**: see Sync and unsync tracks above.

## Shortcuts

| Keys | Does |
|---|---|
| Control + G | Create channel group |
| Control + Shift + G | Ungroup channels |
| Control + Shift + A | Sync mode on or off |
| Control + D | Show or hide the chain panel |
| Control + C | Copy track (with clips) |
| Control + Shift + C | Copy track without clips |
| Control + V | Paste the copied track below the selected one |
| Control + Option (hold) | The ghost block on the Playlist ([Sync patterns](#sync-patterns)) |
| (none) | Add sync track, Add unsync track, Make sync / unsync, Add instrument, Duplicate track with clips, Duplicate track (empty), Sync pattern (set them on the settings page) |
| Control + , | Fruity Mods settings |

Change them on the settings page (`ctrl+<key>` or `ctrl+shift+<key>`). While FL takes text, FL keeps the keys.

## Settings

| Setting | Default | What it does |
|---|---|---|
| Sync mode | on | Each sync track plays on its own mixer track, in Playlist order; unsync tracks have none. |
| Chain panel | on | Shows the selected track's effects in the Playlist. |
| Keep Master in the panel | on | Master's effects stay in sight under the panel's bar when it's collapsed. |
| Click on an empty slot | FL's plug-in list | What a click on an empty slot of the panel opens: FL's plug-in list or FL's plug-in picker. |
| Right-click on a slot | As FL's mixer | What a right-click on a slot does: what FL's mixer does, or FL's slot menu. |
| Track knobs | on | Volume, pan and stereo separation on the track headers. |
| Track meters | on | A level meter at the right edge of each header. |
| Unsync track mark | on | A small ring in an unsync track's header, where a sync track shows its meter. |
| Channel group name | `Group {n}` | The name of a new group; `{n}` becomes its track number. |
| Bus color | pink | The color of a new group. |
| Bus in the mixer | In order | Where a new group's mixer track goes: at its track's number, or docked left or right. |
| New group color | Rotate | Each new group takes the next color of a fixed list, starting from the bus color; or always the bus color. |
| Mixer separators around groups | on | FL's mixer separator before and after a new group's mixer tracks. |
| Clear mixer separators | button | Removes every separator from FL's mixer, as one undo step. |
| Group colors | Children take the group's color | What a group's tracks take from its color: all of it, only when they have none, or nothing. |
| Add instrument button | on | The + in the top-right corner of each track header. |
| FL's instrument tracks the Sync way | on | FL's own +, a generator dropped on a track and Track mode > Instrument track put the instrument on its track's own mixer track, in its group, in the track's color. |
| Plugin picker on a track | on | F8 with a track selected in the Playlist: a generator goes onto that track, an effect into its mixer track. |
| New instrument color | Rotate a palette | The color a track takes with a new instrument when it has none of its own: a palette's next color (a group's shade in a group), or FL's own. |
| Open the instrument after adding it | on | The plug-in's window opens when an instrument lands on a track. |
| Last used instruments in the + menu | 5 | How many of the instruments you added last the menu shows on top (off, 3, 5, 8). |
| Copy with preset in the + menu | on | The menu's section with copies of the project's instruments. |
| An instrument for a track that already plays something | a new track below | A new track right below it, in its group; or refused, so you pick an empty track. |
| Sync pattern icons | on | The ⇄ in the Channel rack's bar (click: switch the current pattern) and on the clips of sync patterns. |
| One instrument per sync pattern | on | Another channel's step or note in a sync pattern is refused; a pattern that gets one anyway leaves sync mode. |
| Control + Option on the Playlist | on | The ghost block, and an instrument or a new sync pattern where you let go. |
| Save sync patterns in the project | on | Which patterns are sync patterns goes into the project file when FL saves it. |
| Projects saved before sync patterns | keep their routing | The patterns Sync routed become sync patterns; or the project opens with plain patterns. |
| Mixer tracks in a new project | 50 | A new project (File > New, a template) starts with this many mixer tracks; opened projects keep theirs. |

## Limits

- Copy with preset, and Duplicate of an instrument or audio track or of a mixer track with effects, copy with FL's own
  channel and mixer state copy, which FL's trial version answers by asking to register: they need a registered FL.
- Renaming is two-way at any time. Colors cross only when you recolor with FL's own color dialog or random color.
- Moving tracks while FL plays hasn't been tested yet.
- Saving a project with unsync tracks or sync patterns and opening it again is checked only with project files written
  outside FL (the test FL can't save); confirm it once in your FL.
- Sync and unsync are per arrangement, as the rest of Sync: the marks of the arrangement you work in.
- FL's History window lists the routing changes of one step as separate rows. One Command + Z still undoes the whole
  step.
- Dropping effects from FL's Browser onto the chain panel is checked through the panel's own drop handling, not yet with
  a real drag from the Browser: try it once in your FL.
