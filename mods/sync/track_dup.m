// Duplicate, copy and paste a track (track_dup.h).
#import "track_dup.h"
#import "anchors.h"
#import "commands.h"
#import "fl_events.h"
#import "fl_mixer.h"
#import "fl_native.h"
#import "fl_playlist.h"
#import "fl_undo.h"
#import "hooks.h"
#import "instr_hooks.h"
#import "instr_rules.h"
#import "instrument.h"
#import "log.h"
#import "menu.h"
#import "pattern_sync.h"
#import "plan.h"
#import "settings.h"
#import "track_menu.h"
#import "unsync.h"

typedef void (*CloneFn)(void *arr, uint32_t options);
typedef void (*StateCopyFn)(void *unused, int32_t src, int32_t dst);
typedef void (*RoutingCopyFn)(uint32_t src, uint32_t dst, uint32_t what);

static NSDictionary *gCopy;  // {signature, clips, resets, arrangement, row}: what Control + C remembered

static NSDictionary *setting(void) { return FLMSettings.shared.all; }

static void refuse(NSString *why, FLMDone _Nullable done) {
    FLMLog(@"duplicate: %@", why);
    FLMHint(why);
    if (done) done(why);
}

// Rows after `n` rows were inserted at `at` (orig[i - 1]: the row it was, 0 for a new one), for the derive op.
static NSArray<NSNumber *> *shifted(int at, int n) {
    NSMutableArray *orig = [NSMutableArray arrayWithCapacity:500];
    for (int i = 1; i <= 500; i++) [orig addObject:@(i < at ? i : i < at + n ? 0 : i - n)];
    return orig;
}

static BOOL hasEffects(int strip) {
    for (id slot in FLMNativeMixerTrack(strip, 25)[@"slots"])
        if (![slot isKindOfClass:NSNull.class]) return YES;
    return NO;
}

// A free track's strip copied to the copy's strip: fader, pan and stereo separation as FL's knob undo writes them, its
// sends, and its effects with FL's own strip copy (through FL's saver, so only when there are effects: FL's trial
// refuses it). FL's Clone does all this itself for an instrument or audio track's strip. Returns the redo of what made
// no FL entry.
static dispatch_block_t copyStrip(int src, int dst) {
    RoutingCopyFn routes = FLMAnchor(@"sync_mixer_routing_copy");
    StateCopyFn state = FLMAnchor(@"sync_mixer_state_copy");
    NSMutableArray<NSNumber *> *raw = [NSMutableArray array];
    for (int p = 0; p < 3; p++) [raw addObject:@(FLMEventRaw(FLMEventMixer(src, (FLMMixerParam)p)))];
    dispatch_block_t values = ^{
        for (int p = 0; p < 3; p++)
            if (raw[(NSUInteger)p].intValue != INT_MIN) FLMEventSetRaw(FLMEventMixer(dst, (FLMMixerParam)p), raw[(NSUInteger)p].intValue);
        if (routes) routes((uint32_t)src, (uint32_t)dst, 7);
        FLMNativeRoutingChanged();
    };
    values();
    if (state && hasEffects(src)) state(NULL, src, dst);  // FL's entry "mixer state"
    return values;
}

void FLMDuplicateTrack(int track, BOOL withClips, int below, FLMDone done) {
    NSString *action = below ? @"Paste track" : @"Duplicate track";
    NSString *error = FLMPreflightError(FLMAnchorsProblem(), FLMHooksProblem());
    int *recording = FLMAnchor(@"recording_count");
    CloneFn clone = FLMAnchor(@"sync_playlist_clone_selected");
    if (error) {
        FLMAlert(error);
        if (done) done(error);
        return;
    }
    if (!clone || !FLMAnchor(@"sync_mixer_routing_copy")) return refuse(@"Duplicating a track isn't available in this FL", done);
    if (FLMUndoBusy()) return refuse(@"Fruity Mods is still busy with the previous action", done);
    if (recording && *recording) return refuse(@"Not while recording", done);
    FLMModel *m0 = FLMModelRead();
    if (!m0) return refuse(@"FL's Playlist can't be read right now: nothing changed", done);
    NSString *why = FLMDuplicateError(m0, track, [setting()[@"ableton_mode"] boolValue]);
    if (why) return refuse(why, done);
    NSRange src = FLMDuplicateSource(m0, track);
    int a = track, b = (int)NSMaxRange(src) - 1, n = (int)src.length;
    BOOL group = n > 1;
    if (below >= a && below <= b) below = 0;  // pasted onto the copied rows themselves: right below them, as Duplicate
    FLMTrack *target = below ? [m0 track:below] : nil;
    // A group never goes into another group: below the group the target is in or heads.
    if (group && target && (target.grouped || FLMChildren(m0, target).count)) {
        int head = target.grouped && target.parent >= 1 ? target.parent : below;
        below = (int)NSMaxRange(FLMDuplicateSource(m0, head)) - 1;
    }
    // D: the row FL's Clone puts the copy on; W: the row it belongs on (below the paste target, else below the source).
    int D = FLMCloneRow(m0, b), W = below ? below + 1 : b + 1;
    if (!FLMUndoBegin(action, FLMUndoAreaPlaylist)) return refuse(@"FL's undo history is not available: nothing changed", done);
    FLMInstrumentKeepNamesOnUndo();
    // 1. A strip for each sync row of the copy at its place (strips below move down with their tracks once FL inserts
    //    the rows), appended when the mixer is shorter; FL asks for a cloned instrument's mixer track: it gets that
    //    strip.
    NSMutableArray *ops = [NSMutableArray array], *answers = [NSMutableArray array];
    int last = m0.mixerLast, rank = FLMSyncCount(m0, 1, D - 1);
    for (int k = 0; k < n; k++) {
        FLMTrack *s = [m0 track:a + k];
        if (s.unsync) continue;
        rank++;
        for (; last < rank - 1; last++) [ops addObject:@{@"op": @"mx_insert_after", @"track": @(last)}];
        [ops addObject:@{@"op": @"mx_insert_after", @"track": @(rank - 1)}];
        last++;
        // FL asks for a mixer track only when it copies an instrument track whose channel takes one.
        if (s.mode == 3 && FLMInstrumentChannelTakesMixer(s.linkChannel)) [answers addObject:@(rank)];
    }
    FLMOpsSetBase(m0);
    void (^end)(NSString *, BOOL) = ^(NSString *e, BOOL undoIt) {
        FLMInstrumentStripQueue(@[]);
        FLMUndoEnd();
        if (undoIt) FLMUndoNewestStep();  // nothing of the step stays
        if (e) refuse(e, nil);
        if (done) done(e);
    };
    FLMOpsRun(ops, ^(NSString *e) {
        if (e) return end(e, YES);
        // 2. FL's own Clone of the source (a group track with its tracks: FL's "grouped tracks" option). Its options
        //    are the boxes of FL's Clone question: bit 0 patterns, 1 audio clips, 2 effects, 3 automations, 4 mixer
        //    track routing, 5 grouped tracks; without clips only effects and routing.
        FLMPlaylistSetSelection([NSIndexSet indexSetWithIndex:(NSUInteger)a]);
        uint32_t options = (withClips ? 0x1f : 0x14) | (group ? 0x20 : 0);
        uint64_t serial = FLMUndoNewestSerial();
        FLMInstrumentStripQueue(answers);
        clone((void *)FLMPlaylistArrangement(), options);
        FLMInstrumentStripQueue(@[]);
        if (FLMUndoNewestSerial() == serial || ![FLMUndoNewestName() isEqual:@"clone playlist track(s)"])
            return end(nil, YES);  // FL cloned nothing (its question answered No): the strips go again
        // A free track's copied patterns start with sync off: its instruments stay on the original track.
        FLMModel *mc = FLMModelRead();
        NSMutableSet<NSNumber *> *theirs = [NSMutableSet set], *others = [NSMutableSet set];
        for (FLMTrack *t in mc.tracks)
            [(t.index >= D && t.index < D + n && t.mode == 0 ? theirs : others) addObjectsFromArray:t.lanePatterns];
        [theirs minusSet:others];
        for (NSNumber *p in theirs) FLMPatternSetSyncRaw(p.intValue, NO);
        // 3. The copies' unsync marks (FL's insert makes plain tracks), the place, then the groups kept whole as if the
        //    copy had been inserted there (a group shade written before the move would be redone on the row that took
        //    FL's place of the copy).
        NSMutableArray *marks = [NSMutableArray array];
        for (int k = 0; k < n; k++)
            if ([m0 track:a + k].unsync) [marks addObject:@{@"op": @"pl_unsync", @"track": @(D + k), @"on": @YES}];
        int to = W;  // clone and move together insert the copy at W of the rows as they were: that is where it ends
        FLMOpsRun(marks, ^(NSString *e2) {
            FLMModel *m1 = e2 ? nil : FLMModelRead();
            if (!e2 && !m1) e2 = @"FL's Playlist can't be read";
            if (e2) return end(e2, NO);
            FLMOpsSetBase(m1);
            NSMutableArray *move = [NSMutableArray arrayWithArray:to != D ? FLMPlanMoveTrack(m1, D, to, YES, setting()).ops : @[]];
            [move filterUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSDictionary *op, NSDictionary *b) {
                return ![op[@"op"] isEqual:@"derive"];  // derived once, below, from before the whole step
            }]];
            FLMOpsRun(move, ^(NSString *e3) {
                if (e3) return end(e3, NO);
                FLMOpsSetBase(m0);
                FLMOpsRun(@[@{@"op": @"derive", @"orig": shifted(to, n)}], ^(NSString *e5) {
                if (e5) return end(e5, NO);
                // 4. The copies' strips: no stored name (a strip shows its track's), the track's color; a free track's
                //    strip settings copied from its source's.
                FLMModel *m2 = FLMModelRead();
                int first = to;
                NSMutableArray *looks = [NSMutableArray array];
                NSMutableArray<dispatch_block_t> *redo = [NSMutableArray array];
                for (int k = 0; m2 && k < n; k++) {
                    FLMTrack *copy = [m2 track:first + k], *source = [m0 track:a + k];
                    int strip = FLMOwnStrip(m2, first + k), from = FLMOwnStrip(m2, a + k + (first <= a ? n : 0));
                    if (strip < 1) continue;
                    if (FLMMixerName(strip).length) [looks addObject:@{@"op": @"mx_name", @"track": @(strip), @"name": @""}];
                    [looks addObject:@{@"op": @"mx_name", @"track": @(strip), @"color": @(copy.color)}];
                    if (source.mode == 0 && from >= 1) [redo addObject:copyStrip(from, strip)];
                }
                FLMOpsRun(looks, ^(NSString *e4) {
                    if (redo.count) FLMUndoPayload(^{}, ^{
                        for (dispatch_block_t r in redo) r();
                    });
                    FLMUndoEnd();
                    if (e4) FLMLog(@"duplicate: looks: %@", e4);
                    FLMLog(@"duplicate: rows %d-%d copied to %d (%@ clips)", a, b, first, withClips ? @"with" : @"without");
                    FLMHint([@"Mods: " stringByAppendingString:action]);
                    if (done) done(nil);
                });
                });
            });
        });
    });
}

static int targetTrack(int track) {
    if (track > 0) return track;
    NSIndexSet *selected = FLMPlaylistSelection();
    return selected.count ? (int)selected.firstIndex : 0;
}

static NSArray *laneClipsOf(FLMModel *m) { return FLMLaneClips(MAX((int)m.tracks.count, 1)) ?: @[]; }

void FLMTrackCopy(int track, BOOL withClips) {
    int t = targetTrack(track);
    FLMModel *m = t ? FLMModelRead() : nil;
    if (!m || (!track && !FLMPlaylistHasKeyboard())) return FLMHint(@"Select a track in the Playlist to copy it");
    gCopy = @{@"signature": FLMTrackSignature(m, t, laneClipsOf(m)), @"clips": @(withClips), @"resets": @(FLMUndoResetCount()),
              @"arrangement": @((uintptr_t)FLMPlaylistArrangement()), @"row": @(t)};
    NSString *name = FLMTrackLabel([m track:t] ?: [FLMTrack new]);
    FLMHint([NSString stringWithFormat:@"Track copied%@: %@", withClips ? @"" : @" without clips", [m track:t] ? name : [NSString stringWithFormat:@"Track %d", t]]);
}

void FLMTrackPaste(int track, FLMDone done) {
    int t = targetTrack(track);
    if (!gCopy || [gCopy[@"resets"] unsignedLongLongValue] != FLMUndoResetCount() ||
        [gCopy[@"arrangement"] unsignedLongValue] != (uintptr_t)FLMPlaylistArrangement())
        return refuse(@"Copy a track first", done);
    if (!t || (!track && !FLMPlaylistHasKeyboard())) return refuse(@"Select a track in the Playlist to paste below it", done);
    FLMModel *m = FLMModelRead();
    int source = m ? FLMTrackResolve(m, gCopy[@"signature"], laneClipsOf(m), [gCopy[@"row"] intValue]) : 0;
    if (!source) return refuse(@"The copied track changed: copy it again", done);
    FLMDuplicateTrack(source, [gCopy[@"clips"] boolValue], t, done);
}

NSDictionary *FLMTrackCopyState(void) { return gCopy ?: @{}; }

void FLMTrackDupStart(void) {
    BOOL (^sync)(int) = ^BOOL(int track) { return [setting()[@"ableton_mode"] boolValue]; };
    FLMCommandRegister(@"duplicate_track", @"Duplicate the track with its clips and its mixer track",
                       ^(int track) { FLMDuplicateTrack(targetTrack(track), YES, 0, nil); });
    FLMCommandRegister(@"duplicate_track_empty", @"Duplicate the track and its mixer track without clips",
                       ^(int track) { FLMDuplicateTrack(targetTrack(track), NO, 0, nil); });
    FLMCommandRegister(@"copy_track", @"Copy the selected track with its clips", ^(int track) { FLMTrackCopy(track, YES); });
    FLMCommandRegister(@"copy_track_empty", @"Copy the selected track without clips", ^(int track) { FLMTrackCopy(track, NO); });
    FLMCommandRegister(@"paste_track", @"Paste the copied track below the selected one", ^(int track) { FLMTrackPaste(track, nil); });
    FLMTrackMenuAddVisible(@"duplicate_track", @"&Duplicate track with clips", sync, ^(int track) { FLMCommandRun(@"duplicate_track", track); });
    FLMTrackMenuAddVisible(@"duplicate_track_empty", @"Duplicate track (empt&y)", sync,
                           ^(int track) { FLMCommandRun(@"duplicate_track_empty", track); });
}
