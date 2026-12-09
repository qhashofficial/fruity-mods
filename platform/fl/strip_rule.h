// The one registered answer to "which mixer strip does Playlist track N show". A mod that owns that rule (Sync
// Workflow, while Sync mode is on) sets it; clip render and ARA read it. No rule: FL's own routing.
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Sets the rule: `resolver` answers the strip Playlist track `track` shows, -1 for none; nil removes the rule. One
/// rule; the last one set wins.
void FLMTrackStripSetResolver(int (^_Nullable resolver)(int track));
/// The strip Playlist track `track` shows, -1 when no rule is set or it has no answer.
int FLMTrackStripResolve(int track);
/// YES while a mod owns the track-to-strip rule (then -1 from FLMTrackStripResolve means: no strip for that track yet).
BOOL FLMTrackStripHasResolver(void);

NS_ASSUME_NONNULL_END
