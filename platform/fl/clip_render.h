// FL's Playlist audio clips rendered per clip, inside FL's own voice path: with a track rule set
// (FLMClipRenderSetTrackStrips; Sync mode: track N, strip N) a clip's voice is mixed into its track's strip whatever
// its channel's target, block by block, so a clip moved to another track is heard there from the next block; clips a
// mod renders itself (an ARA plug-in's regions) are silent in FL; a clip deleted while it plays stops at once. FL's own
// playback is unchanged for everything else.
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Hooks FL's voice start, the audio clip voice's render and FL's clip edits. Engine loaded, main thread, once.
void FLMClipRenderStart(void);
/// The clips a mod renders itself, by FL's clip ID (anchor clip_id): FL's voices of those clips are silent from the
/// next audio block on, wherever FL moves them (they keep their place, so a clip leaving the set is heard again in the
/// next block). Replaces the previous set; `keys` is copied. Main thread.
void FLMClipRenderOwn(const uint32_t *_Nullable keys, int count);
/// Runs `block` on the main thread right after each of FL's own clip edits (the clip tool's moves, resizes and deletes,
/// a new clip in the arrangement, the clip list packed after deletes, FL's undo and redo of the Playlist), once FL's
/// edit function returned.
void FLMClipRenderOnEdit(dispatch_block_t block);
/// The rule a mod gives: the strip Playlist track `track`'s audio clips play on (hasClips: it has audio clips now), -1
/// for FL's routing. nil: FL's routing for every track. Rebuilds the table and runs the edit callbacks. Main thread.
void FLMClipRenderSetTrackStrips(int (^_Nullable strips)(int track, BOOL hasClips));
/// The strip FL plays a clip of `track` on `channel` through: the rule's strip, else the channel's target.
int FLMClipStrip(int track, int channel);
/// YES when the voice hooks are in.
BOOL FLMClipRenderActive(void);
/// The table again now, from FL's clip list as it is (main thread): after a change no clip-edit hook sees, as rows FL's
/// swap renumbered in place, so a playing clip doesn't sound through its old track's strip until the next rebuild.
void FLMClipRenderRefresh(void);
/// Each audio channel's newest clip's track: audio channel -> track.
NSDictionary<NSNumber *, NSNumber *> *FLMClipRenderNewestTracks(void);
/// Dev: what the render path did (voices started, rerouted, silenced, cut) and the tables it decides with.
NSDictionary *FLMClipRenderStats(void);

NS_ASSUME_NONNULL_END
