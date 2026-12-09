// An instrument onto a Playlist track, the Sync way: the track becomes FL's own instrument track (FL's creation, so
// FL's glyph, its pattern and clip), on the track's own mixer track (FL's free-mixer-track choice is answered with it),
// inside its group. A named track keeps its name and a colored one its color; otherwise it takes the instrument's name
// and a color (FLMInstrumentColor). One undo step. Main thread only.
#import <Foundation/Foundation.h>
#import "actions.h"

NS_ASSUME_NONNULL_BEGIN

/// A generator preset file (FL's plug-in database or any .fst) onto track `track`: here when the track can take it,
/// else on a new sync track right below it, in its group. Refusals go to the hint bar; nothing changes then.
void FLMInstrumentAddPreset(int track, NSString *presetPath, FLMDone _Nullable done);
/// The same for several tracks as one undo step (FL's own Add instrument and Track mode act on every selected free
/// track).
void FLMInstrumentAddPresetMany(NSArray<NSNumber *> *tracks, NSString *presetPath, FLMDone _Nullable done);
/// Several preset files, each onto its own track (`pairs`: @[track, path]), as one step (FL's drop of several files).
void FLMInstrumentAddPresets(NSArray<NSArray *> *pairs, FLMDone _Nullable done);
/// FL's "Add audio track" for a track: that track, or a new one right below it, an audio track on its own mixer track.
void FLMInstrumentAudioTrack(int track, FLMDone _Nullable done);
/// Whether FL asks for a mixer track for a copy of `channel` (not a Layer, not a plug-in without audio out), by FL's
/// own test (anchor sync_channel_takes_mixer). YES when that test isn't available.
BOOL FLMInstrumentChannelTakesMixer(int channel);
/// A copy of channel `sourceChannel` with its plug-in's state (FL's channel clone), onto the track the same way.
void FLMInstrumentAddCopy(int track, int sourceChannel, FLMDone _Nullable done);
/// FL just added `channel` with an entry of its own (the plugin picker): the step joins that entry (FLMUndoJoinNewest).
void FLMInstrumentAdopt(int track, int channel, FLMDone _Nullable done);
/// The next step for `track` puts its clip at `tick`, `length` ticks long (the Control + Option ghost); track 0 forgets
/// it.
void FLMInstrumentSetClipSpot(int track, int tick, int length);
/// FL's clip of `pattern` on `track` made `length` long as FL's resize does (start 0, end `length` inside the pattern,
/// so FL's undo keeps it) and moved to `tick` with FL's own sorted move. NO when FL's clip list has no such clip.
BOOL FLMInstrumentPlaceClip(int track, int pattern, int tick, int length);
/// YES while the step is calling FL: FL's own calls then pass the mod's hooks.
BOOL FLMInstrumentRunning(void);
/// While set (> 0), FL's choice of a free mixer track for a new channel is this strip, and FL names no strip.
void FLMInstrumentStripAnswer(int strip);
/// The same for the next channels FL gives a mixer track, one strip each, in order (FL's Clone of several instrument
/// tracks).
void FLMInstrumentStripQueue(NSArray<NSNumber *> *strips);
/// FL's undo of a step that made FL choose or clone mixer tracks renames through FL's SetName: once FL has undone the
/// step opened just before this call, every channel's name, every strip's stored name and FL's current pattern are put
/// back as they are now. Call right after the step's FLMUndoBegin.
void FLMInstrumentKeepNamesOnUndo(void);
/// The project's instrument channels (types but layer, audio clip, automation clip): {channel, name, track}, track 0
/// when no track plays it.
NSArray<NSDictionary *> *FLMInstrumentChannels(void);
/// Hooks FL's free-mixer-track choice (anchor sync_channel_assign_free_mixer) once FL's engine is loaded; call once
/// from FLMSyncMain.
void FLMInstrumentStart(void);

NS_ASSUME_NONNULL_END
