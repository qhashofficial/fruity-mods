// Sync mode's channel groups, derived from the Playlist's structure alone: every Playlist group is a channel group, its
// strip the group track's own strip; strips show their tracks' names (the mod stores none). Pure: no FL access.
#import "model.h"

NS_ASSUME_NONNULL_BEGIN

/// The color of a group's tracks: the group's color, a little less saturated and a little darker (BGR).
NSNumber *FLMChildShade(NSNumber *color);

/// A group track's color went from `from` to `to` (BGR): the color one side (Playlist track or strip) of one of its
/// tracks takes, `color` now. In the group's old shade: the new shade (Group colors `groupColors` not "off"); else nil,
/// as it is (a color the user set).
NSNumber *_Nullable FLMDeriveRecolor(uint32_t color, uint32_t from, uint32_t to, NSString *groupColors);

/// The group strip of Playlist track `index` in Sync mode: its group track's own strip, 0 when it is in no group or
/// that strip doesn't exist (past the last insert).
int FLMGroupStrip(FLMModel *m, int index);

/// The separators that mark the channel groups of `m`: one before each group's strips (on its own strip, or on its
/// first track's strip when its own strip is docked) and one on the strip after its last track's. Inserts only.
NSIndexSet *FLMGroupSeparators(FLMModel *m);

/// What keeps the channel groups whole after the Playlist's structure changed, as ops (plan.h): `before` as it was,
/// `after` as it is now; `orig[i - 1]` is the row of `before` that row i of `after` was, 0 for a new row (nil: the same
/// rows). A strip moves with its row (Sync mode).
///   A strip now in a group (its track joined, or a new strip under a group's track): it sends into the group's strip
///   instead of Master (bus_route); one no longer in it: back on Master (bus_unroute). A track that joined a group
///   takes the group's child shade (setting group_colors), on its strip too; one that left drops the shade it had. A
///   strip appearing under a track changes no color.
///   Separators (setting group_separators): a group keeps the ones it had on its boundaries, a new group gets both, a
///   group that had none gets none; the groups' separators before that no group wants now go. Others are never touched.
/// settings: group_colors, group_separators, _default_track_color (FL's plain track color).
NSArray<NSDictionary *> *FLMDeriveGroups(FLMModel *before, FLMModel *after, NSArray<NSNumber *> *_Nullable orig, NSDictionary *settings);

NS_ASSUME_NONNULL_END
