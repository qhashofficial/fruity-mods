// Sync's dev commands (FLMODS_DEV=1): its ops and actions, its watcher's tick, its mixer names and Shift move, its
// model.
#import <mach/mach.h>
#import <QuartzCore/QuartzCore.h>
#import "sync.h"
#import "ableton.h"
#import "actions.h"
#import "bridge.h"
#import "dev.h"
#import "clip_render.h"
#import "fl_events.h"
#import "fl_mixer.h"
#import "fl_playlist.h"
#import "fl_undo.h"
#import "log.h"
#import "model.h"
#import "sync_mixer.h"
#import "anchors.h"
#import "inline_hook.h"
#import "hooks.h"

// Runs `block` once no mod action is open or pending (checked every 20 ms, at most `tries` times).
static void whenIdle(int tries, dispatch_block_t block) {
    if (!FLMUndoBusy() || tries <= 0) {
        block();
        return;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ whenIdle(tries - 1, block); });
}

// FL's track menu item `kind` ("group", "ungroup", "delete") on tracks first..last as its click runs it: Sync's
// handling around FL's own handler (FL's questions included).
static BOOL trackMenu(NSString *kind, int first, int last) {
    BOOL del = [kind isEqual:@"delete"];
    typedef void (*ClickFn)(void *form, void *sender);
    ClickFn click = (ClickFn)FLMResolve(del ? @"EEPLTrackDelMenuClick" : @"EEPLTrackLinkMenuClick", @"TFruityLoopsMainForm");
    void *form = FLMFormInstance(@"TFruityLoopsMainForm");
    NSInteger off = FLMAnchorField(del ? @"form_del_menu_item" : [kind isEqual:@"group"] ? @"form_link_menu_item" : @"form_unlink_menu_item");
    void *item = form && off >= 0 ? *(void **)((uint8_t *)form + off) : NULL;
    if (!click || !item || !FLMPlaylistSelect(first, last)) return NO;
    int *target = FLMAnchor(@"playlist_target_track");
    if (target) *target = first;
    FLMTrackMenuAround(kind, ^{ click(form, item); });
    return YES;
}

// FL's own delete of mixer track `track` (its entry, its structure hooks: what its menu runs once its question is
// answered).
static BOOL mixerDelete(int track) {
    void (*del)(const int32_t *, long, uint8_t) = FLMAnchor(@"mixer_delete_list");
    int32_t strips[1] = {track};
    if (!del || track < 1 || track > FLMMixerLastInsert()) return NO;
    del(strips, 0, 0x12);  // bit 1 delete, bit 4 with FL's compound entry
    return YES;
}

// ---- model and state ----

static NSString *kindName(FLMKind kind) {
    return kind == FLMKindBus ? @"bus" : kind == FLMKindManaged ? @"managed" : @"unmanaged";
}

static NSDictionary *modelJSON(FLMModel *m) {
    NSMutableArray *tracks = [NSMutableArray array], *buses = [NSMutableArray array];
    for (FLMTrack *t in m.tracks)
        [tracks addObject:@{@"i": @(t.index), @"name": t.name, @"mode": @(t.mode), @"kind": kindName(t.kind), @"mixer": @(t.mixer),
                            @"owner": @(t.owner), @"parent": @(t.parent), @"why": t.why, @"sel": @(t.selected),
                            @"unsync": @(t.unsync), @"strip": @(FLMOwnStrip(m, t.index)),
                            @"instr": t.instruments, @"patterns": t.lanePatterns}];
    for (FLMTrack *b in FLMBuses(m))
        [buses addObject:@{@"track": @(b.index), @"mixer": @(b.mixer), @"children": [FLMChildren(m, b) valueForKey:@"index"]}];
    NSMutableArray *seps = [NSMutableArray array];
    [m.mixerSeparators enumerateIndexesUsingBlock:^(NSUInteger s, BOOL *stop) { [seps addObject:@(s)]; }];
    return @{@"mixer_last": @(m.mixerLast), @"in_sync": @(FLMInSync(m)), @"tracks": tracks, @"buses": buses, @"separators": seps,
             @"names": m.mixerNames.allValues, @"colors": [m.tracks valueForKey:@"color"]};
}

// The state an undo check compares before and after: Playlist tracks (with their clips), channel targets, patterns,
// and every mixer track as the script's mixer_track sees it.
static void stateDump(FLMReply reply) {
    FLMModel *m = FLMModelRead();
    int last = (int)m.tracks.count;
    NSArray<NSArray *> *clips = FLMLaneClips(MAX(last, 1));
    NSArray *patterns = FLMPatternList();
    if (!m || !clips || !patterns) {
        reply(nil, @"FL's Playlist can't be read");
        return;
    }
    NSMutableArray *playlist = [NSMutableArray array];
    for (FLMTrack *t in m.tracks)
        [playlist addObject:@{@"i": @(t.index), @"name": t.name, @"color": @(t.color), @"mode": @(t.mode), @"link_mixer": @(t.linkMixer),
                              @"link_channel": @(t.linkChannel), @"grouped": @(t.grouped), @"expanded": @(t.expanded), @"unsync": @(t.unsync),
                              @"channels": t.laneChannels, @"clips": clips[(NSUInteger)t.index]}];
    NSMutableArray *targets = [NSMutableArray array];
    for (int c = 0; c < FLMChannelCount(); c++) [targets addObject:@(FLMChannelMixer(c))];
    NSMutableArray *cmds = [NSMutableArray array];
    // Master and the inserts. Not FL's "Current" strip (UI, not project state): after FL undoes a mixer
    // insert the script can't read it ("Index out of range"), also in plain FL.
    for (int i = 0; i <= m.mixerLast; i++) [cmds addObject:@{@"cmd": @"mixer_track", @"track": @(i)}];
    [FLMBridge.shared sendAll:cmds done:^(NSArray *mixer, NSString *error) {
        if (error) {
            reply(nil, error);
            return;
        }
        // Every loaded slot's raw mix level, read natively.
        NSMutableArray *strips = [NSMutableArray array];
        for (NSDictionary *strip in mixer) {
            NSMutableDictionary *s = [strip mutableCopy];
            NSMutableArray *slots = [s[@"slots"] isKindOfClass:NSArray.class] ? [s[@"slots"] mutableCopy] : nil;
            for (NSUInteger k = 0; k < slots.count; k++) {
                if (![slots[k] isKindOfClass:NSDictionary.class]) continue;
                NSMutableDictionary *slot = [slots[k] mutableCopy];
                slot[@"mix"] = @(FLMEventRaw(FLMEventSlotMix([s[@"i"] intValue], (int)k)));
                slots[k] = slot;
            }
            if (slots) s[@"slots"] = slots;
            [strips addObject:s];
        }
        reply(@{@"playlist": playlist, @"channels": targets, @"patterns": patterns, @"mixer": strips}, nil);
    }];
}

void FLMSyncDevStart(void) {
    // ---- primitives ----
    // {"ops": [op, …]} or one op given inline ({"op": "pl_ungroup", "first": …}); optional "areas" for
    // the head entry. One group "Mods: Dev op" around them; replies {"error": null | text} when done.
    FLMDevRegister(@"op", ^(NSDictionary *a, FLMReply reply) {
        NSMutableDictionary *inline_ = [a mutableCopy];
        [inline_ removeObjectsForKeys:@[@"cmd", @"id", @"areas"]];
        NSArray *ops = [a[@"ops"] isKindOfClass:NSArray.class] ? a[@"ops"] : @[inline_];
        if (!FLMUndoBegin(@"Dev op", [a[@"areas"] unsignedLongLongValue])) {
            reply(nil, @"FLMUndoBegin refused");
            return;
        }
        FLMOpsRun(ops, ^(NSString *error) {
            FLMUndoEnd();
            reply(@{@"error": error ?: NSNull.null}, nil);
        });
    });
    // ---- actions: {"name", …} -> {"error": null | the text the user sees} when done ----
    FLMDevRegister(@"action", ^(NSDictionary *a, FLMReply reply) {
        FLMDone done = ^(NSString *error) { reply(@{@"error": error ?: NSNull.null}, nil); };
        NSString *name = [a[@"name"] description];
        if ([name isEqual:@"create_bus"]) FLMCreateBus([a[@"first"] intValue], [a[@"last"] intValue], done);
        else if ([name isEqual:@"move_track"]) FLMMoveTrack([a[@"from"] intValue], [a[@"to"] intValue], done);
        else if ([name isEqual:@"remove_bus"]) FLMRemoveBus([a[@"track"] intValue], done);
        else if ([name isEqual:@"group"]) FLMGroupTracks([NSIndexSet indexSetWithIndexesInRange:NSMakeRange([a[@"first"] intValue], [a[@"last"] intValue] - [a[@"first"] intValue] + 1)], [a[@"on"] boolValue], done);
        else if ([name isEqual:@"sync"]) FLMSyncMixer(done);
        else if ([name isEqual:@"add_track"]) FLMAddTrack([a[@"track"] intValue], done);
        else if ([name isEqual:@"add_unsync_track"]) FLMAddUnsyncTrack([a[@"track"] intValue], done);
        else if ([name isEqual:@"set_unsync"]) FLMSetUnsync([a[@"track"] intValue], [a[@"on"] boolValue], done);
        else if ([name isEqual:@"move_strip"]) FLMMoveStripBy([a[@"strip"] intValue], [a[@"direction"] intValue], NO, done);
        // move_track, and the clip render's newest track per audio channel right as it ends
        else if ([name isEqual:@"move_track_now"])
            FLMMoveTrack([a[@"from"] intValue], [a[@"to"] intValue], ^(NSString *error) {
                NSMutableDictionary *newest = [NSMutableDictionary dictionary];
                [FLMClipRenderNewestTracks() enumerateKeysAndObjectsUsingBlock:^(NSNumber *c, NSNumber *t, BOOL *stop) { newest[c.stringValue] = t; }];
                reply(@{@"error": error ?: NSNull.null, @"newest": newest}, nil);
            });
        else if ([name isEqual:@"convert"]) FLMConvertToInstrumentTracks([a[@"track"] intValue], done);
        else reply(nil, [@"unknown action: " stringByAppendingString:name ?: @"(none)"]);
    });
    // FL's own operations, outside any mod step, as the user's clicks would make them (Sync's follow and hooks react):
    // {"what": "pl_menu" (kind, first, last) | "pl_insert" (track) | "mx_insert" (after) | "mx_delete" (track) |
    //  "move_menu" (track, direction) | "wheel" (track, delta)}
    FLMDevRegister(@"fl_gesture", ^(NSDictionary *a, FLMReply reply) {
        NSString *what = [a[@"what"] description];
        int t = [a[@"track"] intValue];
        BOOL ok = YES;
        if ([what isEqual:@"pl_menu"]) ok = trackMenu(a[@"kind"], [a[@"first"] intValue], [a[@"last"] intValue]);
        else if ([what isEqual:@"pl_insert"]) ok = FLMPlaylistInsertAbove(t);
        else if ([what isEqual:@"mx_insert"]) ok = FLMMixerInsertAfter([a[@"after"] intValue]) > 0;
        else if ([what isEqual:@"mx_delete"]) ok = mixerDelete(t);
        else if ([what isEqual:@"move_menu"]) FLMGestureMenuMove(t, [a[@"direction"] intValue]);
        else if ([what isEqual:@"file_new"]) FLMNewProjectDev();
        // FL's Track mode > Audio track
        else if ([what isEqual:@"audio_mode"]) ok = FLMPlaylistSetModeAudio(t, [a[@"mixer"] intValue]);
        // FL's Track mode > free on the track alone, whatever its mode (its entry, its Unassign)
        else if ([what isEqual:@"free_mode"]) {
            void (*setFree)(const void *) = FLMAnchor(@"playlist_set_mode_free_selected");
            ok = setFree && FLMPlaylistSelect(t, t);
            if (ok) setFree(FLMPlaylistArrangement());
        }
        else if ([what isEqual:@"wheel"]) {
            FLMGestureWheel(t, [a[@"delta"] intValue], ^(NSString *error) { reply(@{@"error": error ?: NSNull.null}, nil); });
            return;
        } else ok = NO;
        reply(@{@"error": ok ? NSNull.null : [what stringByAppendingString:@" failed"]}, nil);
    });
    // FL's MoveSelected on the strips listed, all selected ({"tracks", "direction", "save": FL's saveUndo, 0 as its
    // undo replays}).
    FLMDevRegister(@"mixer_move_many", ^(NSDictionary *a, FLMReply reply) {
        uint64_t (*move)(int, int, int) = FLMAnchor(@"mixer_move_selected");
        NSArray *tracks = a[@"tracks"];
        BOOL ok = move && tracks.count && FLMMixerSelectOnly([tracks[0] intValue]);
        for (NSNumber *t in ok ? tracks : @[]) ok = ok && FLMMixerSelectRepaint(t.intValue, YES);
        if (ok) move([a[@"direction"] intValue], a[@"save"] ? [a[@"save"] intValue] : 1, 1);
        whenIdle(50, ^{ reply(ok ? @{} : nil, ok ? nil : @"mixer_move_many: unavailable"); });
    });
    FLMDevRegister(@"tick", ^(NSDictionary *a, FLMReply reply) {  // replies once a follow-up it started is done
        FLMAbletonTick();
        whenIdle(150, ^{ reply(@{}, nil); });
    });
    FLMDevRegister(@"mixer_shift", ^(NSDictionary *a, FLMReply reply) {
        FLMMixerShiftRelease([a[@"hold"] boolValue]);
        reply(@{}, nil);
    });
    // {"tracks": [i, …]} -> per track its stored custom name, FL's own name, the name its strip shows now and how
    // often FL's strip paint got the Playlist's name (Sync's mixer names).
    FLMDevRegister(@"mixer_names", ^(NSDictionary *a, FLMReply reply) {
        NSMutableArray *out = [NSMutableArray array];
        for (NSNumber *t in a[@"tracks"]) {
            int i = t.intValue;
            NSString *stored = FLMMixerName(i), *own = FLMMixerStripName(i), *shown = FLMSyncStripShownName(i);
            if (!stored || !own || !shown) {
                reply(nil, [NSString stringWithFormat:@"mixer track %d: names unavailable", i]);
                return;
            }
            [out addObject:@{@"i": @(i), @"stored": stored, @"fl": own, @"shown": shown, @"paints": @(FLMMixerPlaylistNamePaints(i))}];
        }
        reply(@{@"tracks": out}, nil);
    });
    // ---- model and state ----
    FLMDevRegister(@"model", ^(NSDictionary *a, FLMReply reply) {
        CFTimeInterval t0 = CACurrentMediaTime();
        FLMModel *m = FLMModelRead();
        FLMLog(@"model: %.2f ms", (CACurrentMediaTime() - t0) * 1000);
        if (m) reply(modelJSON(m), nil);
        else reply(nil, @"FL's Playlist can't be read");
    });
    FLMDevRegister(@"state_dump", ^(NSDictionary *a, FLMReply reply) { stateDump(reply); });
    // {"track"} -> what FL's default-track test (its saver's skip, hooked) answers for it now, and FL's own answer: a
    // marked unsync track is never skipped.
    FLMDevRegister(@"unsync_saver", ^(NSDictionary *a, FLMReply reply) {
        uint64_t (*test)(const void *, uint32_t) = FLMAnchor(@"playlist_track_is_default");
        uint64_t (*own)(const void *, uint32_t) = FLMAnchorOriginal(@"playlist_track_is_default");
        const void *arr = FLMPlaylistArrangement();
        uint32_t t = (uint32_t)[a[@"track"] intValue];
        const uint8_t *base = FLMEngineBase();
        static uint8_t fake[0x28 + 2 * 0x120];
        if (a[@"fake_b8"] && base) {  // a record FL's default-track test calls default, on a free track with that link
            memset(fake, 0, sizeof fake);
            uint8_t *rec = fake + 0x28 + 0x120;  // track 1
            *(uint32_t *)(rec + 0x08) = *(const uint32_t *)(base + 0x249d31c);  // FL's default track color
            *(float *)(rec + 0x10) = *(const float *)(base + 0x139e6a8);        // FL's default height
            *(int32_t *)(rec + 0x14) = 1;
            rec[0x18] = 1;
            *(int32_t *)(rec + 0x24) = 5;
            *(int32_t *)(rec + 0x2c) = 1;
            *(int32_t *)(rec + 0xb8) = [a[@"fake_b8"] intValue];
            arr = fake;
            t = 1;
        }
        if (!test || !own || !arr || t < 1 || t > 500) reply(nil, @"unsync_saver: unavailable");
        else reply(@{@"default": @((test(arr, t) & 0xff) != 0), @"fl_default": @((own(arr, t) & 0xff) != 0)}, nil);
    });
    FLMDevRegister(@"name_sites", ^(NSDictionary *a, FLMReply reply) { reply(@{@"sites": FLMMixerNameOtherSites()}, nil); });
    // {"seconds"}: FL's main thread's CPU time and the mod's model reads over that time, per second.
    FLMDevRegister(@"main_load", ^(NSDictionary *a, FLMReply reply) {
        double seconds = MAX(1, MIN([a[@"seconds"] doubleValue] ?: 10, 60));
        double (^cpu)(void) = ^double {  // run on the main queue: the calling thread is FL's main thread
            thread_basic_info_data_t info;
            mach_msg_type_number_t count = THREAD_BASIC_INFO_COUNT;
            mach_port_t me = mach_thread_self();
            kern_return_t kr = thread_info(me, THREAD_BASIC_INFO, (thread_info_t)&info, &count);
            mach_port_deallocate(mach_task_self(), me);
            if (kr != KERN_SUCCESS) return -1;
            return (info.user_time.seconds + info.system_time.seconds) * 1000.0 + (info.user_time.microseconds + info.system_time.microseconds) / 1000.0;
        };
        dispatch_async(dispatch_get_main_queue(), ^{
            double c0 = cpu();
            NSDictionary *p0 = FLMModelPerf();
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(seconds * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                NSDictionary *p1 = FLMModelPerf();
                reply(@{@"main_cpu_ms_per_s": @((cpu() - c0) / seconds),
                        @"model_reads_per_s": @(([p1[@"reads"] doubleValue] - [p0[@"reads"] doubleValue]) / seconds),
                        @"model_ms_per_s": @(([p1[@"ms"] doubleValue] - [p0[@"ms"] doubleValue]) / seconds)}, nil);
            });
        });
    });
}
