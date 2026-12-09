// Control + Option on the Playlist: while exactly Control and Option are held over the grid, a ghost one beat long sits
// at the beat under the mouse on the track under it and follows the mouse; the wheel adds or takes a beat (never below
// one; FL's own Option + wheel zoom doesn't run then). Released over an empty track: FL's instrument menu for it, the
// pick's clip at the ghost. Over an instrument track: a new sync pattern of its instrument at the ghost, no menu.
// Elsewhere a hint. Escape or leaving the grid drops it. Drawn inside FL's grid paint. Sync mode and the setting
// sync.ghost. Main thread only.
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// The ghost block: its Playlist track, its start and its length in song ticks.
typedef struct { int track, tick, length; } FLMGhost;
/// Pure: the ghost at a tick (floored to a whole beat, never before the song's start), one beat long.
FLMGhost FLMGhostAt(int track, double tick, int beatTicks);
/// Pure: `notches` beats more (or fewer), never below one.
FLMGhost FLMGhostWheel(FLMGhost ghost, int notches, int beatTicks);
/// The event monitor (at once) and the grid paint hook (once FL's engine is loaded). Once, from FLMSyncMain.
void FLMPatternGhostStart(void);
/// Dev: {active, track, tick, length, beat}.
NSDictionary *FLMPatternGhostState(void);
/// Dev: the ghost at a point of the Playlist window (points, y up), as the keys held there would put it.
void FLMPatternGhostDevHold(NSPoint windowPoint);
/// Dev: the same at a track's row and a tick; NO when that row is not in view.
BOOL FLMPatternGhostDevHoldAt(int track, double tick);
/// Dev: the wheel turned by `notches`.
void FLMPatternGhostDevWheel(int notches);
/// Dev: the keys let go where the ghost is.
void FLMPatternGhostDevRelease(void);
/// Dev: the ghost dropped, as Escape drops it.
void FLMPatternGhostDevDrop(void);

NS_ASSUME_NONNULL_END
