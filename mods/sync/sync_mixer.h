// Sync's side of FL's mixer: the names FL's mixer shows (strip N shows Playlist track N's name), FL's MoveSelected as a
// track move, the Shift move of a strip. Main thread.
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// The names hook, the MoveSelected hook (in Sync mode a strip's move is its track's move; a wrap past the ends is
/// refused) and the Shift monitors. Once FL's engine is loaded, after FLMUnsyncStart (the names pair strips with
/// tracks through it); a second call returns at once. NO when the names hook isn't in.
BOOL FLMSyncMixerStart(void);


/// Pure: FL's mixer shows insert `track` with Playlist track `track`'s name (its custom name, else "Track N"):
/// only while `sync` is on, for an insert (kind 1, 1…lastInsert and at most 500, the Playlist's last track)
/// without a custom name. Custom names, Master, "Current" and everything with Sync off keep FL's own name.
BOOL FLMMixerShowsPlaylistName(BOOL sync, int track, int kind, BOOL customName, int lastInsert);

/// On: FL's mixer strips, their hints, the send buttons' hints, the mixer's caption and its track menu's header
/// show an unnamed insert N with Playlist track N's name from FL's next paint of them.
/// Display only: the stored name, saving, the script API, plugins and everything else FL does with the name
/// keep FL's "Insert N". Main thread.
void FLMMixerSetPlaylistNames(BOOL on);

/// What FL's mixer strip shows for mixer track `track` now (Sync's name or FL's own); nil when unavailable. Main
/// thread.
NSString *_Nullable FLMSyncStripShownName(int track);

/// Dev: how often FL's strip paint drew mixer track `track` with the Playlist's name since FL started.
NSUInteger FLMMixerPlaylistNamePaints(int track);

/// Dev: the other callers of FL's mixer name seen while Sync is on ({"offset" in FL's engine, "calls"}).
NSArray<NSDictionary *> *FLMMixerNameOtherSites(void);
/// Whether a Shift move of a strip is under way: Sync waits for its release.
BOOL FLMMixerShiftPending(void);
/// Dev: Shift held (YES) or released (NO) for the mixer's Shift move.
void FLMMixerShiftRelease(BOOL hold);

NS_ASSUME_NONNULL_END
