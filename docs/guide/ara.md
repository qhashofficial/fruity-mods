# ARA2 Support

ARA2 Support lets ARA2 plug-ins such as Melodyne edit FL's audio clips where they lie in the Playlist, the way other
DAWs host them. FL has no ARA support of its own; with this mod the plug-in reads the clips themselves, with their
positions in the song.

ARA2 Support works on its own. Sync Workflow isn't needed.

## Start editing

1. Right-click a track's name in the Playlist.
2. Pick **Edit with Melodyne** (or the name of another ARA plug-in you own; up to six show).
3. The mod puts the plug-in on the mixer track that this track's audio clips play through. The hint says which tracks
   it took, for example "Melodyne edits the audio clips of tracks 3 and 5".

A track without audio clips gets a free mixer track. Clips you add to it later join the plug-in.

You can also insert an ARA plug-in into a mixer slot yourself, the usual FL way, and the mod binds it too: the VST3
or the Audio Unit, from FL's plugin picker, the Browser or the slot's menu.

## Which clips a plug-in edits

A plug-in edits every audio clip that plays through its mixer track, at its place in the Playlist.

- **Without Sync Workflow** (or with Sync mode off): the clips whose channel sends to that mixer track, on whatever
  Playlist tracks they lie. These are the same clips you hear through the plug-in.
- **With Sync mode on**: the clips on Playlist track N, for a plug-in on mixer track N.

Each Playlist track with such clips becomes one track inside the plug-in, named like the Playlist track. FL keeps
playing a clip itself when it pitches or stretches it, or when two clips overlap on one track.

## While you work

- Move, trim, mute or delete a clip in FL and the plug-in follows. A clip you drag moves inside the plug-in while you
  still hold the button.
- Play, stop and position in the plug-in's window drive FL's transport.
- Selecting clips in FL selects them in the plug-in.
- With two ARA plug-ins on one mixer track, the first edits the clips; the second processes the audio as a plain
  effect.

## Saving

Your edits go into the FL project when you save it, inside the plug-in's state. Open the project in FL with mods to
hear them again.

**Use its plug-in with ARA** shows in a track's menu when its mixer track holds an ARA plug-in the mod hasn't bound,
for example in a project from before you installed the mod. It binds that plug-in. Edits you made in it without ARA
aren't used.

## Settings

**Format for Edit with** (Mods > Settings…, ARA2 Support): the plug-in **Edit with** puts on a track when an ARA plug-in
is installed both as a VST3 and as an Audio Unit. VST3 unless you change it; either edits the same way. Everything else
has no switch: every ARA plug-in binds, edits are saved with the project, and the plug-in uses FL's transport and
selection.

## Not checked yet

Checked in a test FL with ARA's test plug-in and with Melodyne 5.4.2 (clips joining, leaving and moving between tracks,
also while FL plays), and with Melodyne 5.4.2's Audio Unit beside its VST3 in one project (both bound and playing, clips
joining while FL plays, a clip dragged while FL plays). Not checked yet: saving and reopening a project with edits,
FL's undo of a deleted ARA plug-in, Melodyne with Sync mode on, and Melodyne's window following a clip while you drag
it.

## Plug-ins

Any ARA2 plug-in FL hosts in its own process, as a VST3 or as an Audio Unit: both formats bind and do the same. A
plug-in you bridged in FL (run outside FL's process) stays a plain plug-in, and so does an Audio Unit v3 (ARA2 reaches
Audio Units v2; no ARA plug-in ships as a v3 today). Melodyne 5 is the one tested most.

**Edit with** lists the ARA plug-ins in FL's plug-in database, found without loading them (an Audio Unit by its
system's "ARA" tag), and inserts the format the setting under Settings names when a plug-in is installed as both and
both are ARA plug-ins. A project can
hold both, on different mixer tracks.
