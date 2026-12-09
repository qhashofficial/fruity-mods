// Sync mode's two-way look and selection (setting ableton_mode): Playlist track N and the strip it shows
// (FLMTrackStrip(model, N, YES): its own number, a bus's strip, an audio track's insert) keep one name and one color,
// and selecting either selects the other. Driven by the Sync watcher (ableton.m). Main thread only.
#import <Foundation/Foundation.h>
#import "model.h"

NS_ASSUME_NONNULL_BEGIN

/// What the next look pass compares with: every Playlist track's and strip's name and color now. The watcher takes it
/// with its baseline (after its follow-ups, undo and redo, a project opened, a mod action).
void FLMSyncLookTake(void);

/// A name or color the user changed on one side since then goes to the other side (with FL's entry for it, FL's
/// rename dialogs and Random color: "name/color/icon … track(s)"; without any entry, a script's; never with another FL
/// entry, whose names are FL's own, e.g. a strip FL names after an instrument when it links it): a Playlist track's to
/// its strip (in `pairs`, the watcher's baseline), a strip's to every track showing it. Names go as they are, ""
/// included (the mixer then shows "Track N"); FL's default track color and a strip without its own color stand for each
/// other. Nothing goes where both sides changed, for tracks or strips that only swapped looks (FL's moves) or when
/// strips were inserted or deleted. When FL made a history entry since (`flEntry`), it carries the undo and redo of
/// both sides; otherwise there is none, as for FL's own unrecorded change. Takes the next snapshot itself (what FL
/// handed on included), so nothing comes back.
void FLMSyncLookPass(FLMModel *pairs, BOOL flEntry);
/// Every strip's name and color at the watcher's baseline (FLMSyncLookTake); nil before one.
id _Nullable FLMSyncLooksBaseline(void);
/// Every strip's name and color now; nil when FL's records can't be read.
id _Nullable FLMSyncLooksNow(void);
/// Puts `looks` back where a strip differs (strips past the snapshot's last or FL's last insert left alone). No history
/// entry: FL never records mixer names and colors.
void FLMSyncLooksPut(id _Nullable looks);
/// Every track's own strip (track N, strip N) takes its track's name and color where they differ (tracks win: Sync
/// just on, a project just opened). The number of strips that differ; with `apply` NO nothing changes. No history
/// entry.
int FLMSyncLookAll(FLMModel *pairs, BOOL apply);
/// The strips whose name or color differs from `looks` now, with their looks there ({strip: @[name, color]}); nil when
/// the number of strips changed.
NSDictionary<NSNumber *, NSArray *> *_Nullable FLMSyncLooksChanged(id _Nullable looks);
/// The strips of Playlist tracks `tracks` (1-based; not past the bus block) take their tracks' names and colors.
void FLMSyncLookStrips(FLMModel *after, NSIndexSet *tracks);

/// Selection: a click that changed FL's Playlist track selection selects the clicked track's strip in FL's mixer (it
/// becomes FL's current mixer track, so the plugin picker and the mixer's slots act on it), the other selected tracks'
/// strips added; a change of FL's current mixer track or selected strips selects the tracks showing them in the
/// Playlist instead. No history entry. The first pass, and FLMSyncSelectTake, only remember.
void FLMSyncSelectPass(FLMModel *pairs);
/// Hooks FL's Playlist and mixer selection setters: `onSelect` runs once FL's handler returned after any of them ran.
/// NO when a hook isn't in (the watcher's passes still mirror).
BOOL FLMSyncSelectHook(void (^onSelect)(void));
/// `block` runs right inside each of those setters once FL's own returned (whatever Sync's mode): what it changes FL
/// paints in the same pass as its own selection. Register once, at start.
void FLMSyncSelectOnSetter(dispatch_block_t block);
/// Remembers FL's selections now (a mod action's own changes are not followed).
void FLMSyncSelectTake(void);
/// Sync mode off: the next passes start over.
void FLMSyncForget(void);

/// Dev commands sync_look_set, selection, select. Call once.
void FLMSyncLookDevStart(void);

NS_ASSUME_NONNULL_END
