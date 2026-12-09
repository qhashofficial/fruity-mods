// Runs planned operations (plan.h) through FL's own functions, and the user-facing actions built on them. Main thread
// only.
#import <Foundation/Foundation.h>
#import "model.h"

NS_ASSUME_NONNULL_BEGIN

/// Ends an op run or an action: nil when it ran, else the refusal or error.
typedef void (^FLMDone)(NSString *_Nullable error);

/// Runs `ops` in order through FL's own functions, synchronously; a derive op runs the ops it derives in its place;
/// stops at the first failure. Ops FL doesn't record (names, looks, separators, routes it sets quietly, strip
/// permutations) attach their own undo payload. mx_delete_strip keeps a strip that is still needed (FLMStripNeeded).
/// Children bus_route leaves alone (not on Master) are logged and named in the action's closing hint. Dev runs only:
/// bus_route, bus_unroute and pl_name fall back to the FL script's command of the same name when FL's call failed;
/// `done` then waits for its echo.
void FLMOpsRun(NSArray<NSDictionary *> *ops, FLMDone done);
/// What ops noted since the last call (children bus_route left alone), for a closing hint.
NSArray<NSString *> *FLMOpsTakeNotes(void);
/// The model the next derive op compares with (plan.h): the action's model before its ops.
void FLMOpsSetBase(FLMModel *before);
/// Why strip `strip` is still needed, so it isn't deleted with its track; nil when it isn't: a strip not in `senders`
/// sends into it, an instrument not in `own` plays through it, or a Playlist track of any arrangement links it.
NSString *_Nullable FLMStripNeeded(int strip, NSArray<NSNumber *> *own, NSSet<NSNumber *> *senders);

// Every action reads the model and plans; a plan's refusal goes to FL's hint bar and the log (no modal window), a
// preflight error is shown (FLMAlert), and nothing changes. Otherwise its ops run as one undo step "Mods: <action>" and
// FL's hint bar says so. An op failing half way still ends the step and says "<Action> stopped half way: …". `done`
// (optional) gets the refusal or error shown, or nil. In Sync mode a project that followed its rule is routed again in
// the same step (FLMPlanRoute).

/// Create channel group. Sync mode: the selected tracks by number (their strips into the bus, a strip "BUS n" at the
/// bus track's number); off: the managed tracks (their instruments' channels into the bus).
void FLMCreateBus(int first, int last, FLMDone _Nullable done);
/// Playlist track `from` moved to `to` as one step; in Sync mode its mixer strip moves with it.
void FLMMoveTrack(int from, int to, FLMDone _Nullable done);
/// One place up (-1) or down (+1), as FL's mixer Move left/right in Sync mode; a group track moves past the next track
/// with its tracks. `join`: the step joins the previous move's when nothing came between (a gesture of several steps is
/// one undo step).
void FLMMoveTrackBy(int from, int direction, BOOL join, FLMDone _Nullable done);
/// The mixer's moves in Sync mode (a strip's move is its track's move): strip `strip` one place left (-1) or right
/// (+1), its track (with its group's tracks) past the next sync track's.
void FLMMoveStripBy(int strip, int direction, BOOL join, FLMDone _Nullable done);
/// Strip `from` to the place of strip `to` (the Shift move), as its track's move.
void FLMMoveStrip(int from, int to, FLMDone _Nullable done);
/// Settings > Clear mixer separators: every separator on FL's mixer off, one undo step.
void FLMClearSeparators(FLMDone _Nullable done);
/// Ungroup channels (Sync mode) on the group at `track` (the group track or one of its tracks): its tracks ungrouped,
/// back on Master, their shades and its separators gone; the group track and its strip go too when the track plays
/// nothing and its strip has no effects and is needed by nothing else (else the hint says why they stay).
void FLMRemoveBus(int track, FLMDone _Nullable done);
/// Add sync track (Sync mode): an empty track below `track` with its strip at the same place, in `track`'s group
/// (FLMPlanAddTrack).
void FLMAddTrack(int track, FLMDone _Nullable done);
/// Add unsync track (Sync mode): the same track without a strip (FLMPlanAddUnsyncTrack).
void FLMAddUnsyncTrack(int track, FLMDone _Nullable done);
/// Make unsync (`unsync` YES) or Make sync of a free track (FLMPlanSetUnsync); Make unsync is refused while the track's
/// strip has effects or something else needs it.
void FLMSetUnsync(int track, BOOL unsync, FLMDone _Nullable done);
/// FL's Group with above track (on) or Ungroup (off) of neighbouring `tracks` as the mod's one step (FLMPlanGroupSet).
void FLMGroupTracks(NSIndexSet *tracks, BOOL on, FLMDone _Nullable done);

/// "Sync mixer to Playlist": Sync mode's rule for the whole project as one step (FLMPlanSync): the instrument of every
/// owning track (FLMTrack.owner) routed to the strip of its track's number, strips added in front of the buses as
/// needed, the named owning tracks' names and colors on their strips. No strip moves. Following the rule already: hint
/// "Mixer already follows the Playlist", no entry.
void FLMSyncMixer(FLMDone _Nullable done);

/// "Convert to instrument tracks" on a free lane playing several instruments from one pattern (FLMConvertError): FL's
/// Split by channel puts each instrument on its own instrument track (FL gives an instrument playing through Master or
/// sharing a mixer channel a new one), the tracks go under a bus named after the pattern ("BUS <pattern>"; by number in
/// Sync mode, an empty strip where FL inserted a track), and with Sync mode on a project that followed its rule is
/// synced again. One step. Refused, nothing changed, when an instrument shares a mixer channel that has effects (it
/// would be moved off them: FLMConvertSharedError).
void FLMConvertToInstrumentTracks(int track, FLMDone _Nullable done);

/// FL's own Ungroup and Delete in its track menu keep buses whole, in one undo step with FL's change
/// ("Mods: Ungroup from bus" / "Mods: Remove bus"); Delete on a bus track runs Remove bus instead.
/// Call once from FLMSyncMain (it hooks FL's handlers before FL creates its forms).
void FLMBusHooksStart(void);
/// What FL's track menu Group ("group"), Ungroup ("ungroup") and Delete ("delete") do on the selected tracks: `fl` runs
/// FL's own handler where it is FL's (the hook's block; dev runs it on FL's handler directly).
void FLMTrackMenuAround(NSString *kind, dispatch_block_t fl);
/// FL's Move up/down and Shift+wheel on headers in Sync mode (gestures.m); FLMBusHooksStart calls it.
void FLMGestureHooksStart(void);
/// The setting "Mixer tracks in a new project" (new_project.m); FLMBusHooksStart calls it.
void FLMNewProjectStart(void);
/// Dev: FL's File > New through the hook.
void FLMNewProjectDev(void);
/// Dev: the step behind one Shift+wheel notch over `track`'s header (delta > 0: up).
void FLMGestureWheel(int track, int delta, FLMDone _Nullable done);
/// Dev: FL's Move up/down item (`direction`: the item's Tag) clicked on `track`.
void FLMGestureMenuMove(int track, int direction);

/// Sync's commands (registered with commands.h by name), from the Mods menu, FL's track menu, a shortcut or the chain
/// panel. clickedTrack: the track the track menu was opened on, 0 = use the selection. "create_bus", "remove_bus",
/// "convert_to_instrument_tracks", "sync_mixer", "ableton_mode" (Sync mode: toggles the setting, hint "Sync mode on" /
/// "Sync mode off"), "chain_panel" (toggles the setting), "header_knobs" (toggles the setting, hint "Track knobs on" /
/// "Track knobs off"); "automation" and "layout" are reserved and do nothing; anything else: hint "Not available yet".
void FLMSyncCommand(NSString *command, int clickedTrack);

/// The hint FL's hint bar shows for one of Sync's commands (Mods menu highlight), "" for an unknown one.
NSString *FLMSyncCommandHint(NSString *command);

/// Whether FL's track menu offers `command` for Playlist track `track` (remove_bus: a bus or one of its
/// children; convert_to_instrument_tracks: a lane Convert accepts). Other commands: YES. Writes nothing.
BOOL FLMSyncCommandEnabled(NSString *command, int track);

NS_ASSUME_NONNULL_END
