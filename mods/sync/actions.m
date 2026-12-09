// The user-facing actions (actions.h): each reads the model, plans, and runs its ops as one undo step.
#import "actions.h"
#import "sync_core.h"
#import <Cocoa/Cocoa.h>
#import "anchors.h"
#import "commands.h"
#import "track_menu.h"
#import "bridge.h"
#import "fl_mixer.h"
#import "fl_native.h"
#import "fl_playlist.h"
#import "fl_undo.h"
#import "hooks.h"
#import "log.h"
#import "menu.h"
#import "plan.h"
#import "settings.h"

typedef void (^FLMOpsNext)(NSArray<NSDictionary *> *_Nullable ops, NSString *_Nullable error);

// The closing hint of an action: what its bus_route left alone (FLMOpsTakeNotes), in brackets.
static NSString *doneHint(NSString *action) {
    NSArray<NSString *> *notes = FLMOpsTakeNotes();
    NSString *hint = [@"Mods: " stringByAppendingString:action];
    return notes.count ? [NSString stringWithFormat:@"%@ (%@)", hint, [notes componentsJoinedByString:@"; "]] : hint;
}

static void attachPayload(NSString *what, dispatch_block_t undo, dispatch_block_t redo) {
    if (!FLMUndoPayload(undo, redo)) FLMLog(@"ops: %@ has no undo payload (FL's level isn't 0)", what);
}

static BOOL syncMode(void) { return [FLMSettings.shared.all[@"ableton_mode"] boolValue]; }

// A refusal in normal use: FL's hint bar and the log, no modal window.
static void refuse(NSString *action, NSString *reason, FLMDone _Nullable done) {
    FLMLog(@"%@ refused: %@", action, reason);
    FLMHint(reason);
    if (done) done(reason);
}

// What every mod action does: refuse before changing anything, else its ops as one undo step.
// A plan without ops changes nothing and makes no entry; `idle` (optional) is the hint it gives then.
// `route`: in Sync mode, a project that followed the rule before is routed again after the ops (FLMPlanRoute), in the
// same step; the watcher leaves the action's own Playlist changes alone (they happened inside its group). A derive op
// compares with the model the plan was made from.
static uint64_t gJoinable;  // FL's newest entry right after a move that the next step of its gesture may join

static void runActionJoining(NSString *action, uint64_t areas, FLMPlan *(^plan)(FLMModel *model), NSString *_Nullable idle, BOOL route,
                             BOOL join, FLMDone _Nullable done);

static void runAction(NSString *action, uint64_t areas, FLMPlan *(^plan)(FLMModel *model), NSString *_Nullable idle, BOOL route,
                      FLMDone _Nullable done) {
    runActionJoining(action, areas, plan, idle, route, NO, done);
}

static void runActionJoining(NSString *action, uint64_t areas, FLMPlan *(^plan)(FLMModel *model), NSString *_Nullable idle, BOOL route,
                             BOOL join, FLMDone _Nullable done) {
    void (^finish)(NSString *) = ^(NSString *error) {
        if (error) FLMAlert(error);
        if (done) done(error);
    };
    NSString *error = FLMPreflightError(FLMAnchorsProblem(), FLMHooksProblem());
    if (!error && FLMUndoBusy()) error = @"Fruity Mods is still busy with the previous action";
    FLMModel *model = error ? nil : FLMModelRead();
    if (!error && !model) error = @"FL's Playlist can't be read right now: nothing changed";
    FLMPlan *p = error ? nil : plan(model);
    if (error) {
        finish(error);
        return;
    }
    if (p.error) {
        refuse(action, p.error, done);
        return;
    }
    route = route && syncMode() && FLMInSync(model);
    if (!p.ops.count) {
        if (idle) FLMHint(idle);
        if (done) done(nil);
        return;
    }
    join = join && gJoinable && gJoinable == FLMUndoNewestSerial();
    if (!(join ? FLMUndoJoinNewest() : FLMUndoBegin(action, areas))) {
        finish(@"FL's undo history is not available: nothing changed");
        return;
    }
    FLMLog(@"action %@: %lu ops%@", action, (unsigned long)p.ops.count, join ? @" (joins the step before)" : @"");
    FLMOpsTakeNotes();  // this action's notes only
    FLMOpsSetBase(model);
    FLMDone end = ^(NSString *e) {
        FLMUndoEnd();  // on every path: an open group would block FL's undo
        gJoinable = e ? 0 : FLMUndoNewestSerial();
        if (e) {
            finish([NSString stringWithFormat:@"%@ stopped half way: %@. Press Cmd+Z to undo it.", action, e]);
            return;
        }
        FLMHint(doneHint(action));
        if (done) done(nil);
    };
    FLMOpsRun(p.ops, ^(NSString *e) {
        FLMModel *m = !e && route ? FLMModelRead() : nil;
        if (e || !route) end(e);
        else if (!m) end(@"FL's Playlist can't be read");
        else FLMOpsRun(FLMPlanRoute(m).ops, end);
    });
}

// Settings > Clear mixer separators: every separator on FL's mixer off, one undo step.
void FLMClearSeparators(FLMDone done) {
    NSMutableArray<NSNumber *> *strips = [NSMutableArray array];
    for (int i = 0; i < 256; i++)  // a fixed bound over FL 2026's Master, 125 inserts and Current (-1 past the last)
        if (FLMMixerSeparator(i) == 1) [strips addObject:@(i)];
    runAction(@"Clear mixer separators", FLMUndoAreaPlaylist, ^FLMPlan *(FLMModel *m) { return FLMPlanClearSeparators(strips); },
              nil, NO, done);
}

static void moveTrack(int from, int to, BOOL join, FLMDone done) {
    runActionJoining(@"Move track", FLMUndoAreaPlaylist, ^FLMPlan *(FLMModel *m) { return FLMPlanMoveTrack(m, from, to, syncMode(), nil); },
                     nil, YES, join, done);
}

void FLMMoveTrackBy(int from, int direction, BOOL join, FLMDone done) {
    FLMModel *m = FLMModelRead();
    FLMTrack *t = [m track:from];
    int n = t ? (int)FLMChildren(m, t).count : 0;  // a group's strip moves its whole block past the next track
    if (direction < 0 && from == 1) {  // nothing above the first track: FL's move does nothing either
        if (done) done(nil);
        return;
    }
    moveTrack(from, m ? FLMPlanStep(m, from, direction, NO) : direction > 0 ? from + n + 1 : from - 1, join, done);
}

void FLMMoveTrack(int from, int to, FLMDone done) { moveTrack(from, to, NO, done); }

void FLMMoveStripBy(int strip, int direction, BOOL join, FLMDone done) {
    FLMModel *m = FLMModelRead();
    int from = m ? FLMStripTrack(m, strip) : 0, to = from ? FLMPlanStep(m, from, direction, YES) : 0;
    if (!to) {
        if (done) done(nil);
        return;
    }
    moveTrack(from, to, join, done);
}

void FLMMoveStrip(int from, int to, FLMDone done) {
    FLMModel *m = FLMModelRead();
    int a = m ? FLMStripTrack(m, from) : 0, b = m ? FLMStripTrack(m, to) : 0;
    if (!a || !b) {
        if (done) done(m ? @"no such mixer track" : @"FL's Playlist can't be read");
        return;
    }
    moveTrack(a, b, NO, done);
}

void FLMCreateBus(int first, int last, FLMDone done) {
    // The head entry covers the Playlist: the group track's name and the grouped bytes FL doesn't record.
    runAction(@"Create channel group", FLMUndoAreaPlaylist, ^FLMPlan *(FLMModel *m) {
        NSMutableDictionary *settings = [FLMSettings.shared.all mutableCopy];
        return FLMPlanCreateBus(m, first, last, settings, nil);
    }, nil, YES, done);
}

static NSString *_Nullable stripKept(FLMModel *m, int strip, NSArray<NSNumber *> *own, FLMTrack *_Nullable group);

// Whether Ungroup channels takes the group track and its strip with it: only a group track that plays nothing, whose
// strip has no effects and is needed by nothing but its tracks; else they stay, and the hint says why.
static BOOL groupTrackGoes(FLMModel *m, int track, NSString *_Nullable *why) {
    FLMTrack *t = [m track:track];
    FLMTrack *bus = t.kind == FLMKindBus ? t : [m track:t.parent];
    if (bus.kind != FLMKindBus) return NO;
    if (bus.mode != 0 || bus.laneChannels.count) {
        *why = @"the group track has clips";
        return NO;
    }
    *why = stripKept(m, bus.mixer, @[], bus);
    return *why == nil;
}

// The strips of `group`'s tracks (they send into its strip).
static NSSet<NSNumber *> *childStrips(FLMModel *m, FLMTrack *_Nullable group) {
    NSMutableSet *out = [NSMutableSet set];
    for (FLMTrack *k in group ? FLMChildren(m, group) : @[])
        if (FLMOwnStrip(m, k.index) > 0) [out addObject:@(FLMOwnStrip(m, k.index))];
    return out;
}

// Why strip `strip` must stay, nil when it can go: it has effects, or something but `own` (instruments) and `group`'s
// tracks needs it.
static NSString *_Nullable stripKept(FLMModel *m, int strip, NSArray<NSNumber *> *own, FLMTrack *_Nullable group) {
    NSDictionary *r = FLMNativeMixerTrack(strip, FLMMixerSlotCount(strip));
    for (id slot in r[@"slots"])
        if ([slot isKindOfClass:NSDictionary.class]) return @"its mixer track has effects";
    return r ? FLMStripNeeded(strip, own, childStrips(m, group)) : @"its mixer track can't be read";
}

void FLMRemoveBus(int track, FLMDone done) {
    __block NSString *kept = nil;
    runAction(@"Ungroup channels", FLMUndoAreaPlaylist, ^FLMPlan *(FLMModel *m) {
        BOOL goes = groupTrackGoes(m, track, &kept);
        return FLMPlanRemoveBus(m, track, syncMode(), goes);
    }, nil, YES, ^(NSString *error) {
        if (!error && kept) FLMHint([NSString stringWithFormat:@"Mods: Ungroup channels (the group track stays: %@)", kept]);
        if (done) done(error);
    });
}

void FLMAddTrack(int track, FLMDone done) {
    runAction(@"Add sync track", FLMUndoAreaPlaylist, ^FLMPlan *(FLMModel *m) { return FLMPlanAddTrack(m, track, syncMode()); },
              nil, YES, done);
}

void FLMAddUnsyncTrack(int track, FLMDone done) {
    runAction(@"Add unsync track", FLMUndoAreaPlaylist, ^FLMPlan *(FLMModel *m) { return FLMPlanAddUnsyncTrack(m, track, syncMode()); },
              nil, YES, done);
}

void FLMSetUnsync(int track, BOOL unsync, FLMDone done) {
    runAction(unsync ? @"Make unsync" : @"Make sync", FLMUndoAreaPlaylist, ^FLMPlan *(FLMModel *m) {
        FLMTrack *t = [m track:track];
        int strip = unsync && syncMode() && t.mode == 0 && !FLMChildren(m, t).count ? FLMOwnStrip(m, track) : -1;
        NSString *kept = strip >= 1 ? stripKept(m, strip, t.instruments, nil) : nil;  // a needed strip stays: refused
        if (!kept) return FLMPlanSetUnsync(m, track, unsync, syncMode());
        FLMPlan *refusal = [FLMPlan new];
        refusal.error = [NSString stringWithFormat:@"Track %d stays sync: mixer track %d is still needed (%@)", track, strip, kept];
        return refusal;
    }, nil, YES, done);
}

void FLMSyncMixer(FLMDone done) {
    // Routes and new strips are FL's own entries; cleared strip names the mod's payloads on them.
    runAction(@"Sync mixer to Playlist", 0, ^FLMPlan *(FLMModel *m) { return FLMPlanSync(m); },
              @"Mixer already follows the Playlist", NO, done);
}

// ---- Convert to instrument tracks ----

// Names and colors of mixer tracks 0…last, to see which ones FL's instrument mode renamed.
static NSArray<NSArray *> *mixerLooks(int last) {
    NSMutableArray *out = [NSMutableArray array];
    for (int x = 0; x <= last; x++) [out addObject:@[FLMMixerName(x) ?: @"", @(FLMMixerColor(x))]];
    return out;
}

// After FL's split: the lanes first…first+k-1 each play one instrument on a mixer channel.
static BOOL splitLanesOk(FLMModel *m, int first, int k) {
    for (int i = first; i < first + k; i++)
        if ([m track:i].kind != FLMKindManaged || [m track:i].instruments.count != 1) return NO;
    return YES;
}

static void convertSplit(int track, int pattern, int k, NSString *busName, BOOL follow, void (^end)(NSString *));
static void convertBus(int track, int k, NSString *busName, BOOL follow, void (^end)(NSString *));

static NSDictionary<NSNumber *, NSNumber *> *channelTargets(void) {  // every Channel rack channel's mixer channel
    NSMutableDictionary *targets = [NSMutableDictionary dictionary];
    for (int c = 0; c < FLMChannelCount(); c++) targets[@(c)] = @(FLMChannelMixer(c));
    return targets;
}

// Instruments through Master or sharing a mixer channel get their own first (FLMPlanOwnChannels), then the split.
static void convertSteps(int track, int pattern, NSString *busName, BOOL follow, void (^end)(NSString *)) {
    FLMModel *m = FLMModelRead();
    NSArray *instruments = [m track:track].instruments;
    FLMPlan *own = m ? FLMPlanOwnChannels(m, instruments, channelTargets()) : nil;
    if (!own) {
        end(@"FL's Playlist can't be read");
        return;
    }
    FLMOpsRun(own.ops, ^(NSString *e) {
        if (e) end(e);
        else convertSplit(track, pattern, (int)instruments.count, busName, follow, end);
    });
}

static void convertSplit(int track, int pattern, int k, NSString *busName, BOOL follow, void (^end)(NSString *)) {
    FLMModel *m0 = FLMModelRead();
    NSArray *before = mixerLooks(m0.mixerLast);
    FLMPlaylistStructure(YES);  // the split's own track inserts from here
    if (!m0 || !FLMPatternSplitByChannel(pattern, 1)) {  // an instrument track per lane
        end(@"FL's Split by channel did nothing");
        return;
    }
    // FL's instrument mode names and colors mixer tracks after their channels, and its undo doesn't put them
    // back: the split's own entry carries the old looks.
    NSArray *after = mixerLooks(m0.mixerLast);
    for (int x = 1; x <= m0.mixerLast; x++) {
        if ([before[x] isEqual:after[x]]) continue;
        NSString *oldName = before[x][0], *newName = after[x][0];
        NSNumber *oldColor = before[x][1], *newColor = after[x][1];
        attachPayload(@"split looks", ^{ FLMStripSetLook(x, oldName, oldColor); }, ^{ FLMStripSetLook(x, newName, newColor); });
    }
    FLMModel *m1 = FLMModelRead();
    if (!m1 || !splitLanesOk(m1, track, k)) {
        end(@"FL's split didn't give one instrument per track");
        return;
    }
    // Sync mode: an empty strip where FL inserted a track, so the tracks below keep theirs.
    FLMOpsRun(syncMode() ? FLMPlanStrips(m0, FLMPlaylistStructure(YES)).ops : @[], ^(NSString *e) {
        if (e) end(e);
        else convertBus(track, k, busName, follow, end);
    });
}

// After the split: the group over the k lanes, then, when the project followed it before, Sync mode's rule.
static void convertBus(int track, int k, NSString *busName, BOOL follow, void (^end)(NSString *)) {
    FLMModel *m2 = FLMModelRead();
    FLMPlan *bus = m2 ? FLMPlanCreateBus(m2, track, track + k - 1, FLMSettings.shared.all, busName) : nil;
    if (!bus || bus.error) {
        end(bus.error ?: @"FL's Playlist can't be read");
        return;
    }
    FLMOpsSetBase(m2);
    FLMOpsRun(bus.ops, ^(NSString *e2) {
        FLMModel *m3 = !e2 && follow ? FLMModelRead() : nil;
        if (!m3) {
            end(e2 ?: (follow ? @"FL's Playlist can't be read" : nil));
            return;
        }
        FLMOpsRun(FLMPlanSync(m3).ops, end);
    });
}

void FLMConvertToInstrumentTracks(int track, FLMDone done) {
    void (^finish)(NSString *) = ^(NSString *error) {
        if (error) FLMAlert(error);
        if (done) done(error);
    };
    NSString *error = FLMPreflightError(FLMAnchorsProblem(), FLMHooksProblem());
    if (!error && FLMUndoBusy()) error = @"Fruity Mods is still busy with the previous action";
    FLMModel *m = error ? nil : FLMModelRead();
    if (!error && !m) error = @"FL's Playlist can't be read right now: nothing changed";
    if (!error && !syncMode()) error = @"Turn on Sync mode to convert to instrument tracks";
    if ((error = error ?: FLMConvertError(m, track))) {
        finish(error);
        return;
    }
    int pattern = [m track:track].lanePatterns[0].intValue;
    // The pattern's name, and for a mixer channel an instrument would be moved off (it shares it): its effects
    // and the names of the channels on it.
    NSDictionary<NSNumber *, NSArray<NSNumber *> *> *shared = FLMSharedMixers([m track:track].instruments, channelTargets());
    NSMutableArray<NSDictionary *> *cmds = [NSMutableArray arrayWithObject:@{@"cmd": @"pattern_name", @"pattern": @(pattern)}];
    for (NSNumber *x in shared) {
        [cmds addObject:@{@"cmd": @"mixer_track", @"track": x}];
        for (NSNumber *c in shared[x]) [cmds addObject:@{@"cmd": @"channel_info", @"channel": c}];
    }
    NSMutableArray<NSDictionary *> *results = [NSMutableArray array];
    for (NSDictionary *c in cmds) {
        NSDictionary *one = [c[@"cmd"] isEqual:@"pattern_name"] ? (FLMNativePatternName([c[@"pattern"] intValue]) ? @{@"name": FLMNativePatternName([c[@"pattern"] intValue])} : nil)
                          : [c[@"cmd"] isEqual:@"mixer_track"] ? FLMNativeMixerTrack([c[@"track"] intValue], FLMMixerSlotCount([c[@"track"] intValue]))
                                                               : FLMNativeChannelInfo([c[@"channel"] intValue]);
        if (!one) break;
        [results addObject:one];
    }
    NSString *e = results.count == cmds.count ? nil : [cmds[results.count][@"cmd"] stringByAppendingString:@" unavailable"];
    {
        NSMutableSet *effects = [NSMutableSet set];
        NSMutableDictionary *names = [NSMutableDictionary dictionary];
        for (NSUInteger i = 1; i < results.count; i++) {
            if ([cmds[i][@"cmd"] isEqual:@"channel_info"]) names[cmds[i][@"channel"]] = [results[i][@"name"] description];
            for (id slot in [cmds[i][@"cmd"] isEqual:@"mixer_track"] ? results[i][@"slots"] : @[])
                if ([slot isKindOfClass:NSDictionary.class]) [effects addObject:cmds[i][@"track"]];
        }
        FLMModel *now = e ? nil : FLMModelRead();  // the user may have changed something meanwhile
        NSString *refusal = e ? [e stringByAppendingString:@": nothing changed"]
                          : !now ? @"FL's Playlist can't be read right now: nothing changed"
                                 : FLMConvertError(now, track) ?: FLMConvertSharedError(shared, effects, names);
        if (refusal) {
            finish(refusal);
            return;
        }
        NSDictionary *r = results[0];
        NSString *name = [r[@"name"] length] ? r[@"name"] : [NSString stringWithFormat:@"Pattern %d", pattern];
        NSString *busName = FLMConvertBusName(name, FLMSettings.shared.all[@"bus_name_template"]);
        BOOL follow = [FLMSettings.shared.all[@"ableton_mode"] boolValue] && FLMInSync(now);
        // The head entry covers the Playlist: the bus track's name comes from the script, which FL doesn't record.
        if (!FLMUndoBegin(@"Convert to instrument tracks", FLMUndoAreaPlaylist)) {
            finish(@"FL's undo history is not available: nothing changed");
            return;
        }
        FLMLog(@"action Convert to instrument tracks: track %d, pattern %d, %lu instruments", track, pattern,
               (unsigned long)[now track:track].instruments.count);
        FLMOpsTakeNotes();  // this action's notes only
        convertSteps(track, pattern, busName, follow, ^(NSString *e2) {
            FLMUndoEnd();  // on every path: an open group would block FL's undo
            if (e2) {
                finish([NSString stringWithFormat:@"Convert to instrument tracks stopped half way: %@. Press Cmd+Z to undo it.", e2]);
                return;
            }
            FLMHint(doneHint(@"Convert to instrument tracks"));
            if (done) done(nil);
        });
    }
}

void FLMGroupTracks(NSIndexSet *tracks, BOOL on, FLMDone done) {
    runAction(on ? @"Group tracks" : @"Ungroup tracks", FLMUndoAreaPlaylist,
              ^FLMPlan *(FLMModel *m) { return FLMPlanGroupSet(m, tracks, on); }, nil, YES, done);
}

// FL's own Group, Ungroup and Delete from its track menu. Sync mode off: FL's own. On: Group and Ungroup of the
// selected tracks are the mod's (one step: FL's rule that an ungrouped middle track goes below its group's tracks, the
// strips with their tracks, the groups' routing, colors and separators). Delete of one group track ungroups its tracks
// first and goes with its strip; Delete of other tracks is FL's own (Sync's follow takes their strips with them),
// unless a strip of theirs is still needed: then nothing is deleted and the hint says why.
void FLMTrackMenuAround(NSString *kind, dispatch_block_t fl) {
    FLMModel *before = syncMode() && !FLMUndoBusy() ? FLMModelRead() : nil;
    FLMLog(@"track menu: %@ (%@)", kind, before ? @"Sync" : @"FL's own");
    if (!before) {
        fl();
        return;
    }
    NSMutableIndexSet *selected = [NSMutableIndexSet indexSet];
    for (FLMTrack *t in before.tracks)
        if (t.selected) [selected addIndex:(NSUInteger)t.index];
    if (![kind isEqual:@"delete"]) {
        FLMGroupTracks(selected, [kind isEqual:@"group"], nil);
        return;
    }
    FLMTrack *one = selected.count == 1 ? [before track:(int)selected.firstIndex] : nil;
    if (one.kind == FLMKindBus && one.mode == 3) {  // FL would ask about its channel; its tracks would keep sending into its strip
        refuse(@"Delete track", @"Ungroup channels first: the group track is an instrument track", nil);
        return;
    }
    if (one.kind == FLMKindBus) {  // instead of FL's handler
        FLMLog(@"track menu: Delete on group track %d", one.index);
        NSString *needed = FLMStripNeeded(one.mixer, one.instruments, childStrips(before, one));
        if (needed) {
            refuse(@"Delete track", [NSString stringWithFormat:@"Mixer track %d is still needed (%@): nothing deleted", one.mixer, needed], nil);
            return;
        }
        runAction(@"Delete group track", FLMUndoAreaPlaylist, ^FLMPlan *(FLMModel *m) { return FLMPlanRemoveBus(m, one.index, YES, YES); },
                  nil, YES, nil);
        return;
    }
    __block NSString *needed = nil;
    // The strips deleted with them: one sending into another doesn't keep it (a whole group deleted at once).
    NSMutableSet<NSNumber *> *going = [NSMutableSet set];
    [selected enumerateIndexesUsingBlock:^(NSUInteger i, BOOL *stop) {
        if (FLMOwnStrip(before, (int)i) >= 1) [going addObject:@(FLMOwnStrip(before, (int)i))];
    }];
    [selected enumerateIndexesUsingBlock:^(NSUInteger i, BOOL *stop) {
        FLMTrack *t = [before track:(int)i];
        int strip = FLMOwnStrip(before, (int)i);  // an unsync track has none: FL's Delete takes no strip with it
        NSString *why = strip >= 1 ? FLMStripNeeded(strip, t.mode == 3 ? @[@(t.linkChannel)] : t.instruments, going) : nil;
        if (why) needed = [NSString stringWithFormat:@"Mixer track %d is still needed (%@): nothing deleted", strip, why];
        *stop = why != nil;
    }];
    if (needed) refuse(@"Delete track", needed, nil);
    else fl();
}

void FLMBusHooksStart(void) {
    FLMPlaylistHookMenu(^(NSString *kind, dispatch_block_t fl) { FLMTrackMenuAround(kind, fl); });
    FLMGestureHooksStart();
    FLMNewProjectStart();
    // Add sync track: a track with its own strip right below the clicked one, in its group.
    FLMCommandRegister(@"add_sync_track", @"Add sync track: an empty track below this one, with its mixer track", ^(int track) {
        FLMAddTrack(track > 0 ? track : (int)FLMPlaylistSelection().lastIndex, nil);
    });
    FLMTrackMenuAdd(@"add_sync_track", @"Add sync track", ^BOOL(int track) { return syncMode(); }, ^(int track) { FLMCommandRun(@"add_sync_track", track); });
    // Add unsync track: the same, without a strip; Make sync / Make unsync where they apply.
    FLMCommandRegister(@"add_unsync_track", @"Add unsync track: an empty track below this one, without a mixer track", ^(int track) {
        FLMAddUnsyncTrack(track > 0 ? track : (int)FLMPlaylistSelection().lastIndex, nil);
    });
    FLMTrackMenuAdd(@"add_unsync_track", @"Add unsync track", ^BOOL(int track) { return syncMode(); }, ^(int track) { FLMCommandRun(@"add_unsync_track", track); });
    FLMCommandRegister(@"toggle_unsync", @"Make sync / Make unsync: the track with or without a mixer track of its own", ^(int track) {
        FLMModel *m = FLMModelRead();
        int t = track > 0 ? track : (int)FLMPlaylistSelection().firstIndex;
        if (m && t >= 1 && t <= 500) FLMSetUnsync(t, ![m track:t].unsync, nil);
    });
    BOOL (^offered)(int, BOOL) = ^BOOL(int track, BOOL unsync) {  // Make unsync on a free non-group sync track, Make sync on an unsync one
        FLMModel *m = syncMode() ? FLMModelReadRecent() : nil;
        FLMTrack *t = [m track:track];
        return m && (unsync ? !t || (!t.unsync && t.mode == 0 && !FLMChildren(m, t).count) : t.unsync);
    };
    FLMTrackMenuAddVisible(@"make_unsync", @"Make unsync", ^BOOL(int track) { return offered(track, YES); }, ^(int track) { FLMSetUnsync(track, YES, nil); });
    FLMTrackMenuAddVisible(@"make_sync", @"Make sync", ^BOOL(int track) { return offered(track, NO); }, ^(int track) { FLMSetUnsync(track, NO, nil); });
}

NSString *FLMSyncCommandHint(NSString *command) {
    return @{
        @"create_bus": @"Create channel group: the selected tracks under a new group track and its mixer channel",
        @"remove_bus": @"Ungroup channels: the group's tracks ungrouped and back on Master",
        @"convert_to_instrument_tracks": @"Convert to instrument tracks: one track and mixer channel per instrument, under a bus",
        @"ableton_mode": @"Sync mode on/off: the mixer follows the Playlist",
        @"sync_mixer": @"Sync mixer to Playlist: mixer channels in Playlist order, named after their tracks",
        @"chain_panel": @"Show or hide the chain panel",
        @"header_knobs": @"Volume, pan and stereo separation on the Playlist's track headers",
    }[command] ?: @"";
}

BOOL FLMSyncCommandEnabled(NSString *command, int track) {
    BOOL remove = [command isEqual:@"remove_bus"], convert = [command isEqual:@"convert_to_instrument_tracks"];
    if (!remove && !convert) return YES;
    FLMModel *m = FLMModelRead();
    FLMTrack *t = [m track:track];
    if (!t) return NO;
    if (remove) return t.kind == FLMKindBus || [m track:t.parent].kind == FLMKindBus;
    // Greyed out when Convert would refuse. The reason is not written to FL's hint bar: this runs on every right-click
    // and FL's menu can't tell the mod when its greyed item is hovered; Mods > Convert or Control+I say why.
    return FLMConvertError(m, track) == nil;
}

void FLMSyncCommand(NSString *command, int clickedTrack) {
    FLMLog(@"command %@ (track %d)", command, clickedTrack);
    if ([command isEqual:@"create_bus"]) {
        FLMModel *m = FLMModelRead();
        int first = 0, last = 0;
        if (m && !FLMSelectionRange(m, clickedTrack, &first, &last)) refuse(@"Create channel group", @"Select neighbouring tracks to create a channel group", nil);
        else FLMCreateBus(first, last, nil);  // without a model FLMCreateBus says why
        return;
    }
    if ([command isEqual:@"sync_mixer"]) {
        FLMSyncMixer(nil);
        return;
    }
    if ([command isEqual:@"ableton_mode"]) {
        BOOL on = ![FLMSettings.shared.all[@"ableton_mode"] boolValue];
        [FLMSettings.shared setSetting:@(on) forKey:@"ableton_mode"];
        FLMHint(on ? @"Sync mode on" : @"Sync mode off");
        return;
    }
    if ([command isEqual:@"chain_panel"]) {
        BOOL on = ![FLMSettings.shared.all[@"chain_panel"] boolValue];
        [FLMSettings.shared setSetting:@(on) forKey:@"chain_panel"];
        return;
    }
    if ([command isEqual:@"header_knobs"]) {
        BOOL on = ![FLMSettings.shared.all[@"header_knobs"] boolValue];
        [FLMSettings.shared setSetting:@(on) forKey:@"header_knobs"];
        FLMHint(on ? @"Track knobs on" : @"Track knobs off");
        return;
    }
    if ([command isEqual:@"automation"] || [command isEqual:@"layout"]) return;  // reserved: no action
    if ([command isEqual:@"convert_to_instrument_tracks"]) {
        FLMModel *m = FLMModelRead();
        int first = 0, last = 0;
        if (m && (!FLMSelectionRange(m, clickedTrack, &first, &last) || first != last)) FLMAlert(@"Select one track to convert");
        else FLMConvertToInstrumentTracks(first, nil);  // without a model it says why
        return;
    }
    if ([command isEqual:@"remove_bus"]) {
        int track = clickedTrack;
        for (FLMTrack *t in FLMModelRead().tracks)
            if (track <= 0 && t.selected) track = t.index;
        FLMRemoveBus(track, nil);  // no bus there: "No bus here"
        return;
    }
    FLMHint(@"Not available yet");
}
