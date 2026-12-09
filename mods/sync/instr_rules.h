// Instruments on tracks and track duplicates: the pure rules. No FL access.
#import <Cocoa/Cocoa.h>
#import "model.h"

NS_ASSUME_NONNULL_BEGIN

/// Where an instrument for a track lands: refused, on the track itself, or on a new track right below it.
typedef NS_ENUM(int, FLMInstrPlace) { FLMInstrRefused, FLMInstrHere, FLMInstrBelow };

/// Where an instrument for `track` lands. Here: a free sync track (mode 0, not unsync) without clips that is no group
/// track (a row past the model's is one). Below: any other track, when Add sync track can put a track right below it
/// (in its group). Refused: Sync mode off, or Add sync track refuses; `why` gets the hint.
FLMInstrPlace FLMInstrumentPlace(FLMModel *model, int track, BOOL sync, NSString *_Nullable *_Nullable why);
/// The colors of instrument tracks outside a group: 12, FL's BGR, neighbours far apart in hue.
NSArray<NSNumber *> *FLMInstrumentPalette(void);
/// The color an instrument gives `track`: nil = keep the track's color (it has its own, or `palette` is NO); else, in a
/// group, the group's child shade; outside one, the palette color fewest of the model's tracks use (ties: palette
/// order).
NSNumber *_Nullable FLMInstrumentColor(FLMModel *model, int track, uint32_t defaultColor, BOOL palette);
/// The recent list with `path` first: no duplicates, at most `keep` entries.
NSArray<NSString *> *FLMRecentPush(NSArray<NSString *> *recent, NSString *path, NSUInteger keep);
/// The file's name without its extension.
NSString *FLMInstrumentTitle(NSString *presetPath);
/// The + of a header (window points, y up): a 12 pt square on the name line, its right edge 3 pt left of FL's strip,
/// its top 3 pt under the header's top. NSZeroRect when FL lays the header out on one line (`line` empty), when its
/// bottom would reach the lower line's top, or when the header is under 60 pt wide without the strip.
NSRect FLMHeaderPlusRect(NSRect header, CGFloat strip, NSRect line);

// ---- Duplicate, copy, paste: a group track duplicates its whole group ----

/// The rows a Duplicate of `track` copies: the track, or a group track with its tracks.
NSRange FLMDuplicateSource(FLMModel *model, int track);
/// The row FL's Clone puts the copy of rows ending at `last` on: last + 1, or the row after the group block that row
/// last + 1 belongs to (the source is inside a group).
int FLMCloneRow(FLMModel *model, int last);
/// Why Duplicate refuses `track` (nil: it can): Sync mode off, an audio track among the rows it copies (FL would link
/// the copy to a mixer track of its own choosing), the Playlist or the mixer too full for the copy.
NSString *_Nullable FLMDuplicateError(FLMModel *model, int track, BOOL sync);
/// What tells a copied track apart: name, color, mode, links, unsync, its clips' count and first position
/// (`laneClips` as FLMLaneClips gives them).
NSDictionary *FLMTrackSignature(FLMModel *model, int track, NSArray<NSArray<NSArray *> *> *laneClips);
/// The row that still matches `signature`: `row` (where it was copied) when it does, else the one row that does (0:
/// none, or more than one).
int FLMTrackResolve(FLMModel *model, NSDictionary *signature, NSArray<NSArray<NSArray *> *> *laneClips, int row);

NS_ASSUME_NONNULL_END
