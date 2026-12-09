// Sync mode's unsync tracks: a plain FL track without a strip of its own; the tracks below keep theirs.
//
// The mark is FL's own field, saved with the project: a free track (mode 0) whose linked mixer track (record +0xb8) is
// 0, the Master. FL's project saver writes +0xb8 for every track (event 0xEE, bytes 53-56) and its loader reads it
// back; FL acts on it only in Audio track mode (its mixer permutation remaps it for mode 1 and links above 0; FL's
// Unassign resets it to -1). FL itself never leaves 0 on a free track. FL's saver skips a track whose look is FL's
// default without looking at the links: FLMUnsyncStart's hook keeps a marked track from that test, so an empty unsync
// track is saved too.
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Whether a row of FLMPlaylistTracks carries the mark.
BOOL FLMUnsyncMarked(NSDictionary *row);
/// The mark on (+0xb8 = 0) or off (-1, FL's "no link") on free track `track` of the current arrangement: no entry (a
/// mod step's head entry snapshots the Playlist). NO for a track that isn't free.
BOOL FLMUnsyncSet(int track, BOOL on);
/// FL's saver keeps marked tracks (the default-track test hooked). Once, after FL's engine is loaded; NO when the hook
/// failed (an empty unsync track then loses its mark when saved).
BOOL FLMUnsyncStart(void);

// Sync's pairs read from FL's records directly, on any thread (FL's mixer names, the clip render's fallback). Inserts
// or not; before FLMUnsyncStart, no pairs.

/// The strip rank of `track`, -1 for an unsync track.
int FLMUnsyncLiveRank(int track);
/// The track of strip rank `strip`, 0 for none.
int FLMUnsyncLiveTrack(int strip);

NS_ASSUME_NONNULL_END
