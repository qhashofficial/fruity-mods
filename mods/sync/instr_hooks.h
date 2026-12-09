// FL's own ways of making an instrument track, taken into the step (instrument.h): a generator preset dropped on a
// track, FL's own + above the Playlist and Track mode > Instrument track all reach FL's creation of a track from a file
// (anchor sync_playlist_add_file); for a generator preset the step runs for that track instead (its own strip, its
// group, its color; a track that can't take it gets a new one right below). Everything else stays FL's. Sync mode and
// the setting sync.fl_instrument_tracks. Main thread only.
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Hooks FL's creation of a track from a file once FL's engine is loaded; call once from FLMSyncMain.
void FLMInstrumentHooksStart(void);
/// Dev: FL's creation called as FL's drop on a header calls it, (form, track, path, 1, 0, -1), through the hook.
/// Returns FL's result, 0 when FL's creation or its Playlist form isn't there.
uint32_t FLMInstrumentDropDev(int track, NSString *path);

// F8 on a track: FL's plugin picker opened from the Playlist (it has the keyboard) is for the first selected track when
// that is a sync track: an effect picked goes into its mixer track (appended first when the track is past the mixer, in
// one step with FL's entry), a generator onto the track through the step, in one undo step with FL's own entry. Opened
// from anywhere else, or for a slot or a channel, the picker is FL's. Sync mode and the setting sync.picker_on_track.

/// FL's Playlist has the keyboard: the key window's first responder is in its form, or the main form's active control
/// is.
BOOL FLMPlaylistHasKeyboard(void);
/// Hooks FL's plugin picker once FL's engine is loaded; call once from FLMSyncMain.
void FLMPickerHooksStart(void);
/// Dev: {track: the track the open picker is for (0: FL's own), open: FL's picker is there, focused:
/// FLMPlaylistHasKeyboard, responder: the class of the key window's first responder}.
NSDictionary *FLMPickerState(void);
/// Dev: the open picker's first item of `kind` (0 generator, 1 effect) named `name` ("" any) loaded as a click on it
/// does, through the hook. nil when done, else why not.
NSString *_Nullable FLMPickerPickDev(int kind, NSString *name);

NS_ASSUME_NONNULL_END
