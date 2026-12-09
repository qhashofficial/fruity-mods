// Mod actions as single steps of FL's own undo history.
//
// A shadow of FL's history (one record per FL entry, level 0 = newest) groups the entries one mod
// action creates. FL's GotoLevel (Cmd+Z, Cmd+Alt+Z, History clicks) is hooked: its target is
// snapped to a group boundary and FL's own function is then called one level at a time, running
// the mod's payloads (state FL doesn't record, e.g. mixer names) in timeline order around it.
// Main thread only.
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Hooks FL's new-entry function and GotoLevel. Call once FLEngine and the anchors are loaded. NO when a hook failed.
BOOL FLMUndoStart(void);

/// FL's area bit for the Playlist of every arrangement. An action whose Playlist changes include script renames (FL
/// makes no entry for them) gives its head entry this area.
#define FLMUndoAreaPlaylist (1ull << 2)

/// Adds FL's entry "Mods: <name>" snapshotting `areas` (FL's 64-bit area set) and opens the group:
/// every FL entry made until FLMUndoEnd belongs to it. NO when unavailable or a group is open.
BOOL FLMUndoBegin(NSString *name, uint64_t areas);
/// Closes the open group; nothing without one.
void FLMUndoEnd(void);

/// For a follow-up of FL's own change that makes FL entries of its own (Sync mode): opens a group that starts with FL's
/// newest entry (or reopens the group that entry belongs to), so one undo takes back FL's change and the follow-up.
/// FLMUndoEnd closes it. NO when unavailable, a group is open or the level isn't 0.
BOOL FLMUndoJoinNewest(void);
/// YES when an FL entry newer than `serial` (FLMUndoNewestSerial) belongs to a mod action's group.
BOOL FLMUndoGroupedSince(uint64_t serial);
/// FL's own entries made since `serial` (FLMUndoSerialAt(-1) taken before one user gesture that FL answers with
/// several, as its slot solo or a drop of several files) as one step: one undo takes them all back, nothing of the
/// mod's in FL's history. NO when fewer than two were made, or unavailable (a group open, the level not 0).
BOOL FLMUndoGroupSince(uint64_t serial);
/// Undoes the newest step (a mod action's closed group at level 0, or FL's newest entry) through FL's GotoLevel, as a
/// click in FL's History would. NO when unavailable, a group is open or the level isn't 0.
BOOL FLMUndoNewestStep(void);

/// Attaches undo/redo blocks to the newest entry: `undo` runs before FL undoes that entry, `redo`
/// after FL redoes it. Both must be synchronous and must not make history entries. NO unless the
/// level is 0.
BOOL FLMUndoPayload(dispatch_block_t undo, dispatch_block_t redo);
/// A block run right after FL has undone its newest entry (after FL's own undo of it, unlike a payload's undo, which
/// runs before): what FL's undo of that entry leaves wrong is put right. NO when FL's level isn't 0.
BOOL FLMUndoAfterUndo(dispatch_block_t block);
/// The serial of the entry at `level` (-1: FL's current level), 0 when the mod doesn't know it.
uint64_t FLMUndoSerialAt(int level);

/// The newest entry's serial: changes whenever FL gets a new entry; 0 when the level isn't 0.
uint64_t FLMUndoNewestSerial(void);
/// The newest entry's name ("move playlist track(s)"); nil unless the level is 0.
NSString *_Nullable FLMUndoNewestName(void);
/// +1 per GotoLevel that moved the level.
uint64_t FLMUndoTravelCount(void);
/// Mod steps closed since FL started (FLMUndoEnd of an open group, FLMUndoGroupSince): a step's ops may write FL's
/// records after its last entry, so a reader keyed on FL's newest entry keys on this too.
uint64_t FLMUndoEndCount(void);
/// +1 per history reset: FL's own (a project opened or new, its history cleared: FL empties its history and
/// makes one entry, "Last reset") or the shadow starting over.
uint64_t FLMUndoResetCount(void);
/// Entries in FL's history; -1 without FL's undo manager.
int FLMUndoEntryCount(void);
/// YES when FL's history holds nothing but its "Last reset" entry.
BOOL FLMUndoOnlyReset(void);
/// Runs `block` on the main queue right after FL made a history entry of its own (outside the mod's groups and
/// undo/redo), once FL's handler has returned; several entries in one handler run it once.
void FLMUndoOnEntry(dispatch_block_t block);
/// Runs `block` right after each GotoLevel that moved the level (every observer, in order).
void FLMUndoOnTravel(dispatch_block_t block);
/// YES while a group is open or pending (not stale), or GotoLevel is running.
BOOL FLMUndoBusy(void);

/// Pure: where GotoLevel from `current` towards `target` stops. groups[level] = group id of that
/// entry (0 = none; levels past the array have none). The level never rests inside a group (a <
/// level <= b for a group at levels a…b): an undo goes on to b + 1, or back to a when b + 1 >
/// maxLevel (FL never undoes its oldest entry); a redo goes on to a. Targets are clamped to
/// 0…maxLevel first.
int FLMUndoSnap(NSArray<NSNumber *> *groups, int current, int target, int maxLevel);

/// Pure: GotoLevel from `start` to `goal` crosses an entry of a mod action (marked[level] YES: in a group or
/// carrying payloads; levels past the array are FL's own). Only then does the hook go level by level with
/// the payloads; otherwise FL's own GotoLevel takes the whole way in one call, as without the mod.
BOOL FLMUndoCrossesMod(NSArray<NSNumber *> *marked, int start, int goal);

/// Pure: state the mod set `age` seconds ago around a call into FL (an open group, a pending begin, an undo)
/// is stale when it is older than `limit` while nothing of the mod is in flight: no alert up, no script
/// reply awaited (a running action always waits on one of the two between its steps). FL raising inside
/// such a call (its exceptions jump past the mod's frames) leaves it set for good. Checked when the user
/// undoes, when an action starts and by FLMUndoBusy; a stale group is closed, its entries FL's own steps.
BOOL FLMUndoStale(double age, double limit, BOOL alertUp, BOOL replyAwaited);
/// The `limit` the platform passes to FLMUndoStale, in seconds.
#define FLMUndoStaleAfter 10.0

/// Dev: FL's own GotoLevel, bypassing the mod (no snapping, no stepping, no payloads). NO when unavailable.
BOOL FLMUndoGotoPlain(int level);

/// For the dev channel: {"level", "count", "capacity", "serial", "recording", "groups": [[newest,
/// oldest]…], "names": [the 16 newest entry names]}; {"error"} without FL's undo manager.
NSDictionary *FLMUndoState(void);
/// FLMUndoState with the `names` newest entry names.
NSDictionary *FLMUndoStateNames(int names);

NS_ASSUME_NONNULL_END
