// Pure planners: (model, request) -> operations for the executor (ops.m). No FL access.
//
// Operations are dictionaries with the key "op"; their indices are valid at the moment the op runs
// (planners simulate the shifts earlier ops cause). Colors are FL's BGR.
//   pl_insert_above {track}              empty Playlist track at `track`
//   pl_name {track, name, color}         Playlist name and color (no FL entry: the op carries its undo)
//   pl_grouped {first, last, on}         FL's grouped-with-above byte of tracks first..last, as FL's Group and
//                                        Ungroup write it
//   pl_mode {track, mode, mixer|channel} Track mode: "audio" + mixer, "instrument" + channel, "free"
//   pl_unsync {track, on}                a free track's unsync mark (unsync.h); the Playlist snapshot of the step
//                                        undoes it
//   pl_delete {track}                    FL's track Delete
//   mx_insert_after {track}              empty insert track at `track + 1`
//   mx_name {track, name, color}         mixer name and color; Sync never names a strip (a strip shows its track's
//                                        name): "" clears a name
//   mx_delete_strip {track, own, senders?}  delete a deleted track's strip, effects included (FL records it);
//                                        refused while it is still needed (FLMStripNeeded; `own`: the deleted track's
//                                        instruments; `senders`: strips deleted with it that send into it, a whole
//                                        group)
//   mx_separator {track, on}             FL's mixer separator of a strip
//   channel_route {channel, mixer}       the Channel rack channel plays on that mixer track
//   mx_dock {track, side}                FL's mixer "Dock to": "right" | "middle" | "left" (FL records it, "dock
//                                        mixer track(s)")
//   bus_route / bus_unroute {children, bus}   children on Master move to the group's strip (back); the others are
//                                        left alone
//   reorder {from, count, to, strips, grouped?, strip_from?, strip_count?, strip_to?}   rows from..from+count-1 to
//                                        start at `to`, their strips with them (strips: strip_from..+strip_count-1 to
//                                        strip_to when unsync rows make them differ from the rows); grouped: the byte
//                                        the first moved row ends with
//   derive {orig}                        the channel groups kept whole after the ops before it (derive.h,
//                                        FLMDeriveGroups from the action's model before): orig as there, nil for the
//                                        same rows
#import "model.h"

NS_ASSUME_NONNULL_BEGIN

/// A planner's answer: the ops of one step, or an error that changes nothing.
@interface FLMPlan : NSObject
@property (copy, nullable) NSString *error;  ///< set: show it, change nothing
@property (copy) NSArray<NSDictionary *> *ops;  ///< in the order they run
@end

/// The selected tracks, or `clicked` alone when it isn't selected (0 = none clicked); NO unless neighbouring.
BOOL FLMSelectionRange(FLMModel *model, int clicked, int *first, int *last);
/// Its name, or "Track <index>".
NSString *FLMTrackLabel(FLMTrack *track);
/// The template with "{n}" as the track's number ("Group {n}" for an empty template).
NSString *FLMBusName(NSString *_Nullable nameTemplate, int track);
/// Sync mode on or off, for FLMMarkBuses and FLMPlanGroupSet.
void FLMMarkBusesInSync(BOOL on);
/// Sync mode's channel groups, before FLMModelDerive: every group track (a track with tracks grouped under it) whose
/// own strip exists gets busHint, ownStrip and that strip as linkMixer. Sync mode off: none, FL's groups are FL's own.
void FLMMarkBuses(FLMModel *model);
/// "#9C3D65" -> 0x653D9C (BGR); anything else -> the default bus color.
uint32_t FLMColorFromHex(NSString *hex);
/// Create channel group (Sync mode only): a new track and strip at `first` named after the template (`name` when
/// given), in the group's color, the selected tracks grouped under it, its strip docked as bus_dock says, strips added
/// up to the last track's; the derive step routes the children into it, colors them (group_colors) and sets the
/// separators.
FLMPlan *FLMPlanCreateBus(FLMModel *model, int first, int last, NSDictionary *settings, NSString *_Nullable name);
/// Add sync track (Sync mode only): an empty track right below `track`, its strip at the same place (strips from there
/// on move down with their tracks), in the group of `track` when that is a group's track or its group track.
FLMPlan *FLMPlanAddTrack(FLMModel *model, int track, BOOL byNumber);
/// Add unsync track (Sync mode only): the same empty track without a strip: every strip stays where it is.
FLMPlan *FLMPlanAddUnsyncTrack(FLMModel *model, int track, BOOL byNumber);
/// Make unsync / Make sync (Sync mode only) of free track `track`: the mark, and its strip deleted (its effects and
/// what else needs it are checked before, actions.m) or one inserted at its place, so every other track keeps its
/// strip. A group track stays sync; audio and instrument tracks keep FL's own link.
FLMPlan *FLMPlanSetUnsync(FLMModel *model, int track, BOOL unsync, BOOL byNumber);
/// Ungroup channels on the group at `track` (the group track or one of its tracks; Sync mode only): its tracks
/// ungrouped, back on Master, their shades dropped, its separators gone; with `deleteTrack` the group track and its
/// strip go too.
FLMPlan *FLMPlanRemoveBus(FLMModel *model, int track, BOOL byNumber, BOOL deleteTrack);
/// Sync mode's routing, a track is also a mixer channel: every channel FLMChannelHomes places is routed to its home
/// track's strip, strips added up to the highest one; FLMPlanSync also clears the names stored on the used tracks'
/// strips, so a strip shows its track's name. Strips are never moved to follow the Playlist.
FLMPlan *FLMPlanSync(FLMModel *model);
/// FLMPlanSync without clearing strip names.
FLMPlan *FLMPlanRoute(FLMModel *model);
/// Audio clips play through their own track's strip per clip (clip_render.m): Sync's plans then route no audio clip
/// channel (CT_AudioClip, 4), so a clip moved while FL plays changes no mixer route.
void FLMPlanSetAudioClipsPerClip(BOOL on);
/// Playlist track `from` moved to `to` (the others renumber, as Ableton's header drag), as one reorder; a group track
/// moves with its tracks. Where it lands decides its group (under a group track or one of its tracks: that group; else
/// none); the place right under a collapsed group's track is the place after its last track, outside the group.
/// In Sync mode (byNumber) its strip moves with it and the derive step keeps the groups whole.
FLMPlan *FLMPlanMoveTrack(FLMModel *model, int from, int to, BOOL byNumber, NSDictionary *_Nullable settings);
/// Move up/down and Shift+wheel (strips NO), the mixer's Move left/right (strips YES: past unsync tracks, which have
/// no strip to trade places with): where one move `direction` takes track `from`, with its tracks when it is a group
/// track: the `to` of FLMPlanMoveTrack, 0 for none. A group moves past a whole neighbouring group; a collapsed group
/// counts as one row.
int FLMPlanStep(FLMModel *model, int from, int direction, BOOL strips);
/// FL's Group with above track (on) or Ungroup (off) of neighbouring `tracks`, as one step: the grouped bytes, FL's
/// rule that an ungrouped track from the middle of its group goes below the group's tracks (a reorder, its strip with
/// it in Sync mode), then in Sync mode the derive step.
FLMPlan *FLMPlanGroupSet(FLMModel *model, NSIndexSet *tracks, BOOL on);
/// Sync mode, FL's instrument-track link following its clips: an instrument track left without any clip hands its
/// channel's link to the first free track that plays that channel alone, and becomes free itself (pl_mode ops).
FLMPlan *FLMPlanLinks(FLMModel *model);
/// Each track's index before FL's own inserts and deletes (`changes`), 0 for a track FL inserted; index = track - 1.
NSArray<NSNumber *> *FLMPlanOrigins(NSArray<NSArray *> *changes);
/// Sync mode, after FL's own Playlist inserts and deletes (`changes`, FLMPlaylistStructure: @[@"+" or @"-", track], in
/// FL's order and numbering): the same on the mixer, so every track keeps playing through the strip it had. A strip
/// goes in where FL inserted a track; a deleted track's strip goes with its effects (mx_delete_strip). Nothing when
/// nothing used is below the change, nor past the last insert. Clips moving between tracks are no insert or delete:
/// they only route, and never insert, delete or move strips.
FLMPlan *FLMPlanStrips(FLMModel *before, NSArray<NSArray *> *changes);
/// Sync mode, strict 1:1: after FL's own strip inserts and deletes inside the inserts (FLMMixerStructure, in FL's
/// order and numbering), the same on the Playlist: an empty track where FL inserted a strip (a strip appended after the
/// last is the strip of the track already there), the track of a deleted strip deleted. Refused (error) when that
/// track isn't empty: clips, a mode, a name, or tracks grouped under it. Nothing when nothing used is below.
FLMPlan *FLMPlanRows(FLMModel *before, NSArray<NSArray *> *changes);
/// Sync mode, after FL's own change (`changes` as for FLMPlanStrips): an unsync track whose mark FL took away keeps
/// every other track's strip: a free one gets its mark back (FL's Unassign writes -1), an audio or instrument track
/// gets a strip of its own at its place (FL's link field is its now).
FLMPlan *FLMPlanUnsyncKept(FLMModel *before, FLMModel *now, NSArray<NSArray *> *changes);
/// The tracks of `after` FL inserted, or whose mode, name or color differ from what the same track had in `before`.
NSIndexSet *FLMPlanChangedTracks(FLMModel *before, FLMModel *after, NSArray<NSArray *> *changes);
/// Before Convert's split: each of `instruments` that plays through Master or shares its mixer channel with
/// another channel (targets: every channel's mixer channel) gets a new one after the last insert, so
/// FL's instrument mode has nothing to reroute (FL's undo of its split wouldn't put that back).
FLMPlan *FLMPlanOwnChannels(FLMModel *model, NSArray<NSNumber *> *instruments, NSDictionary<NSNumber *, NSNumber *> *targets);
/// The mixer channels (Master left out) that an instrument of `instruments` shares with another channel
/// (targets: every channel's mixer channel), each with all the channels on it, sorted: Convert would move
/// such an instrument to a channel of its own (FLMPlanOwnChannels).
NSDictionary<NSNumber *, NSArray<NSNumber *> *> *FLMSharedMixers(NSArray<NSNumber *> *instruments,
                                                                 NSDictionary<NSNumber *, NSNumber *> *targets);
/// Convert's refusal when one of those shared channels has effects (withEffects): moving an instrument off it
/// would bypass them. The lowest such channel and its channels' names (names: channel -> name, else "channel
/// <n>"): "Kick and Snare share mixer track 5 with effects; give them their own tracks first". nil otherwise.
NSString *_Nullable FLMConvertSharedError(NSDictionary<NSNumber *, NSArray<NSNumber *> *> *shared, NSSet<NSNumber *> *withEffects,
                                          NSDictionary<NSNumber *, NSString *> *names);
/// Every listed strip's separator off, as one undo step; refused when the list is empty.
FLMPlan *FLMPlanClearSeparators(NSArray<NSNumber *> *strips);
/// Why Convert to instrument tracks refuses `track`, or nil: it takes a free track playing several
/// instruments from the clips of one pattern (automation clips beside them are fine), outside FL groups,
/// whose pattern plays on no other track.
NSString *_Nullable FLMConvertError(FLMModel *model, int track);
/// Convert's group: the pattern's name after the template's text before "{n}" ("Group Drums"; a template
/// without "{n}" and a space).
NSString *FLMConvertBusName(NSString *patternName, NSString *nameTemplate);
/// Why no action can run (the anchors' problem first, then the hooks'), nil when both are fine.
NSString *_Nullable FLMPreflightError(NSString *_Nullable anchorsProblem, NSString *_Nullable hooksProblem);

NS_ASSUME_NONNULL_END
