// Duplicate, copy and paste a Playlist track with its mixer track: FL's own track Clone with fixed options, its copy
// given a strip of its own at its place (FL's request for a cloned instrument's mixer track is answered with it) and
// put right below the source, or below the selected track for a paste, in that track's group; a group track duplicates
// its whole group. Copy and paste are Control + C (Control + Shift + C without clips) and Control + V: FL's Playlist
// keeps a track selection and a clip selection at once, so Command + C couldn't be told from FL's own copy of clips.
// One undo step. Sync mode only. Main thread only.
#import <Foundation/Foundation.h>
#import "actions.h"

NS_ASSUME_NONNULL_BEGIN

/// `track` (with its tracks when it is a group track) copied with or without its clips, right below it, or below
/// `below` when that isn't 0 (a paste). Refusals go to the hint bar.
void FLMDuplicateTrack(int track, BOOL withClips, int below, FLMDone _Nullable done);
/// Remembers `track` (0: the first selected one) for a paste, with or without its clips; hint "Track copied: <name>".
void FLMTrackCopy(int track, BOOL withClips);
/// The remembered track duplicated below `track` (0: the first selected one): "Copy a track first" when nothing is
/// remembered or another project is open, "The copied track changed: copy it again" when it can't be found as it was.
void FLMTrackPaste(int track, FLMDone _Nullable done);
/// The commands duplicate_track, duplicate_track_empty, copy_track, copy_track_empty and paste_track, and FL's
/// track-menu items "Duplicate track with clips" and "Duplicate track (empty)" (Sync mode). Once, from FLMSyncMain.
void FLMTrackDupStart(void);
/// Dev: the remembered track's signature, with or without clips; empty when none.
NSDictionary *FLMTrackCopyState(void);

NS_ASSUME_NONNULL_END
