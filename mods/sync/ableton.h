// Sync mode, the setting ableton_mode: a Playlist track is a mixer channel. While it is on, Playlist track N and its
// strip share one name, one color and the selection both ways (sync_look.h), and a project that followed the rule
// keeps following it after the user's change: instruments routed to their tracks' numbers, an empty strip inserted or
// a strip deleted where a track was inserted or deleted. The follow-up rides on FL's own entry for the change (one
// undo step with it), or is a step of its own. Turning the mode on routes and moves nothing; the strips take their
// tracks' names and colors, as one step. FL's mixer shows an unnamed insert N with Playlist track N's name (display
// only, FLMMixerSetPlaylistNames). Main thread only.
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// The watcher: a 4 Hz timer in the default run-loop mode, running while the mode is on or the chain
/// panel is active (each tick places the panel first). Call once from FLMSyncMain.
void FLMAbletonStart(void);

/// One pass of the watcher (dev: `tick`): places the chain panel, then follows the Playlist (mode on).
void FLMAbletonTick(void);

/// What the watcher's baseline was taken under.
typedef struct {
    uint64_t travels, resets;  ///< FLMUndoTravelCount(), FLMUndoResetCount()
    uintptr_t arrangement;     ///< FL's current arrangement (FLMPlaylistArrangement)
    int entries;               ///< FLMUndoEntryCount()
    BOOL onlyReset;            ///< FLMUndoOnlyReset()
    /// FL entries made since the baseline belong to a mod action's undo group (FLMUndoGroupedSince).
    BOOL grouped;
} FLMWatchMark;

/// The mark now (the overlays take their view state under it too).
FLMWatchMark FLMAbletonMark(void);

/// Pure: YES when the Playlist may be followed from a baseline taken under `base`. NO after an undo or redo,
/// a history reset (a project opened or new) or a switch to another arrangement, and while FL's history
/// holds nothing but its reset entry, or nothing (FL starting): a project being opened may be half read
/// (FL resets its history before it reads the file). NO also when `now.grouped`: a mod action changed the
/// Playlist inside its own undo group and placed its strips itself (Create bus, Automate, Add track). The
/// watcher then takes a new baseline, changes nothing.
BOOL FLMAbletonMayFollow(FLMWatchMark base, FLMWatchMark now);

NS_ASSUME_NONNULL_END
