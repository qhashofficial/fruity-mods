// Pure native tests of Sync's model and planners, and of the platform functions Sync uses that work without FL: no FL,
// no fake FL, no MIDI. Linked against the platform and Sync's test build (the platform's constructor stays off outside
// OsxFL) and run from the repo root. Prints PASS/FAIL lines; exit status = number of failures.
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import "ableton.h"
#import "dev.h"
#import "fl_events.h"
#import "fl_geometry.h"
#import "fl_mixer.h"
#import "fl_theme.h"
#import "hooks.h"
#import "log.h"
#import "model.h"
#import "plan.h"
#import "derive.h"
#import "sync_core.h"
#import "sync_mixer.h"

static int failures;

static void check(BOOL ok, NSString *what) {
    printf("%s %s\n", ok ? "PASS" : "FAIL", what.UTF8String);
    if (!ok) failures++;
}

// A derived model from rows @[name, @mode, @link, @grouped, @[lane channels]]; link = the linked
// mixer track (modes 0 and 1) or channel (mode 3), -1 for none.
static FLMModel *M(int mixerLast, NSDictionary *types, NSDictionary *mixers, NSArray<NSArray *> *rows) {
    NSMutableArray *tracks = [NSMutableArray array];
    for (NSArray *r in rows) {
        FLMTrack *t = [FLMTrack new];
        t.index = (int)tracks.count + 1;
        t.name = r[0];
        t.mode = [r[1] intValue];
        t.linkMixer = t.mode == 3 ? -1 : [r[2] intValue];
        t.linkChannel = t.mode == 3 ? [r[2] intValue] : -1;
        t.grouped = [r[3] boolValue];
        t.laneChannels = r[4];
        [tracks addObject:t];
    }
    FLMModel *m = [FLMModel new];
    m.tracks = tracks;
    m.channelType = types;
    m.channelMixer = mixers;
    m.mixerLast = mixerLast;
    FLMModelDerive(m);
    return m;
}

// Channel types {1:0, 2:0, 3:0, 7:2, 9:3 (layer), 43:5 (automation clip)}, mixers {1:3, 2:4, 3:0, 7:6}.
static FLMModel *lanes(NSArray<NSArray *> *rows) {
    return M(29, @{@1: @0, @2: @0, @3: @0, @7: @2, @9: @3, @43: @5}, @{@1: @3, @2: @4, @3: @0, @7: @6}, rows);
}

static NSArray *lane(NSArray *channels) { return @[@"", @0, @-1, @NO, channels]; }

static BOOL is(FLMTrack *t, FLMKind kind, int mixer, NSString *why) {
    return t.kind == kind && t.mixer == mixer && [t.why isEqual:why];
}

// ---- model and the managed-track rule ----

static void test_managed_single_instrument(void) {
    FLMTrack *t = [lanes(@[lane(@[@1])]) track:1];
    check(is(t, FLMKindManaged, 3, @"") && t.owner, @"model: a lane playing channel 1 is managed on mixer 3 and owns it");
}

static void test_automation_ignored(void) {
    FLMModel *m = lanes(@[lane(@[@1, @43]), lane(@[@43]), lane(@[])]);
    check(is([m track:1], FLMKindManaged, 3, @"") && [[m track:1].instruments isEqual:@[@1]],
          @"model: an automation clip next to channel 1 is ignored (instruments [1])");
    check(is([m track:2], FLMKindUnmanaged, -1, @"automation"), @"model: an automation-only lane is unmanaged \"automation\"");
    check(is([m track:3], FLMKindUnmanaged, -1, @"empty"), @"model: an empty lane is unmanaged \"empty\"");
}

static void test_multi(void) {
    FLMModel *m = lanes(@[lane(@[@1, @2]), lane(@[@9])]);
    check(is([m track:1], FLMKindUnmanaged, -1, @"multi"), @"model: a lane with two instruments is unmanaged \"multi\"");
    check(is([m track:2], FLMKindUnmanaged, -1, @"multi"), @"model: a lane playing a layer is unmanaged \"multi\"");
}

static void test_master(void) {
    check(is([lanes(@[lane(@[@3])]) track:1], FLMKindUnmanaged, -1, @"master"),
          @"model: a lane whose instrument plays through Master is unmanaged \"master\"");
}

static void test_modes(void) {
    FLMModel *m = lanes(@[@[@"", @3, @7, @NO, @[]], @[@"", @1, @5, @NO, @[]]]);
    check(is([m track:1], FLMKindManaged, 6, @""), @"model: an instrument track on channel 7 is managed on mixer 6");
    check(is([m track:2], FLMKindManaged, 5, @""), @"model: an audio track on mixer 5 is managed on mixer 5");
}

static void test_follower(void) {
    FLMModel *m = lanes(@[lane(@[@1]), lane(@[@1])]);
    check(is([m track:1], FLMKindManaged, 3, @"") && is([m track:2], FLMKindManaged, 3, @"") && [m track:1].owner &&
              ![m track:2].owner && FLMNumbered(m).count == 1,
          @"model: two lanes of one instrument are both managed, the first owns mixer 3, numbering counts it once");
}



static void test_in_sync(void) {
    // Sync mode: the owner on track n (its instrument's topmost lane) plays on mixer insert n.
    FLMModel *m = M(29, @{}, @{@1: @1, @2: @3}, @[lane(@[@1]), lane(@[]), lane(@[@2])]);
    check(FLMInSync(m), @"in sync: channel 1 on track 1 plays on 1, channel 2 on track 3 plays on 3, track 2 empty");
    m = M(29, @{}, @{@1: @1, @2: @2}, @[lane(@[@1]), lane(@[]), lane(@[@2])]);
    check(!FLMInSync(m), @"in sync: not when track 3's instrument plays on 2");
    m = M(29, @{}, @{@1: @1, @2: @0}, @[lane(@[@1]), lane(@[@2])]);
    check(!FLMInSync(m), @"in sync: not when track 2's instrument plays through Master");
    check(FLMInSync(M(29, @{}, @{}, @[@[@"", @1, @1, @NO, @[]], @[@"", @1, @3, @NO, @[]]])), @"in sync: audio tracks keep FL's own link and own no number");
}

static void test_owners(void) {
    FLMModel *m = M(29, @{@9: @3, @43: @5}, @{@1: @5, @2: @5, @3: @0, @7: @6}, @[
        lane(@[@1]), lane(@[@2]), lane(@[@1]), @[@"", @3, @7, @NO, @[]], @[@"", @1, @8, @NO, @[@4]], lane(@[@3, @43]), lane(@[@9]),
        lane(@[@1, @2]),
    ]);
    NSArray *owners = [FLMNumbered(m) valueForKey:@"index"];
    check([owners isEqual:@[@1, @2, @4, @6]] && [m track:3].instrument == 1 && ![m track:3].owner,
          @"owners: one per instrument, the first lane (1 and 2 share mixer 5 and both own their number; 3 plays 1 again)");
    check([m track:4].instrument == 7 && [m track:5].instrument == -1 && [m track:6].instrument == 3 && [m track:7].instrument == -1 &&
              [m track:8].instrument == -1,
          @"owners: an instrument track owns its channel, an audio track and a layer own none, a lane through Master owns its instrument");
    check([[m track:6].why isEqual:@"master"] && [m track:6].kind == FLMKindUnmanaged,
          @"owners: the lane through Master stays unmanaged \"master\" (mode off: the model is as before)");
}

// ---- planners ----

static void checkOps(FLMPlan *plan, NSArray *expected, NSString *what) {
    BOOL ok = !plan.error && [plan.ops isEqual:expected];
    check(ok, what);
    if (!ok) printf("  got error %s, ops %s\n", plan.error.UTF8String ?: "nil", plan.ops.description.UTF8String);
}

static void checkError(FLMPlan *plan, NSString *error) {
    BOOL ok = [plan.error isEqual:error] && plan.ops.count == 0;
    check(ok, [@"error, no ops: " stringByAppendingString:error]);
    if (!ok) printf("  got error %s, ops %s\n", plan.error.UTF8String ?: "nil", plan.ops.description.UTF8String);
}


// Channels 1, 2, 4, 5 play on mixers 1, 2, 4, 5, channel 3 through Master; 43 is an automation clip.
static FLMModel *P(int mixerLast, NSArray<NSArray *> *rows) {
    return M(mixerLast, @{@43: @5}, @{@1: @1, @2: @2, @3: @0, @4: @4, @5: @5}, rows);
}

// Ten tracks; 4 "Kick" and 5 "Snare" play channels 4 and 5 (mixers 4 and 5), the rest are empty.
static NSMutableArray *tenRows(void) {
    NSMutableArray *rows = [NSMutableArray array];
    for (int i = 1; i <= 10; i++) [rows addObject:lane(@[])];
    rows[3] = @[@"Kick", @0, @-1, @NO, @[@4]];
    rows[4] = @[@"Snare", @0, @-1, @NO, @[@5]];
    return rows;
}


static NSDictionary *op(NSString *name, NSDictionary *args) {
    NSMutableDictionary *d = [args mutableCopy];
    d[@"op"] = name;
    return d;
}




static void test_multi_homes(void) {
    FLMModel *m = P(12, @[lane(@[@1]), lane(@[]), lane(@[@2, @3, @4, @5, @6, @7]), lane(@[@2])]);
    NSDictionary *homes = FLMChannelHomes(m);
    BOOL all = YES;
    for (int c = 2; c <= 7; c++) all = all && [homes[@(c)] isEqual:@3];
    (void)all;
    check(!homes[@3] && !homes[@7] && [homes[@2] isEqual:@4] && [homes[@1] isEqual:@1],
          @"homes: a pattern of six instruments on track 3 leaves them alone (manual); channel 2 alone on track 4 goes to 4");
    m.homeOverrides = @{@2: @3};
    check([FLMChannelHomes(m)[@2] isEqual:@4], @"homes: a placement on a track of several instruments doesn't count");
}





static void test_bus_name(void) {
    check([FLMBusName(@"Grupa {n} ü", 4) isEqual:@"Grupa 4 ü"] && [FLMBusName(nil, 2) isEqual:@"Group 2"],
          @"group name: {n} is the group track's number (created at track 2: \"Group 2\")");
    check([FLMBusName(@"SUB", 3) isEqual:@"SUB"], @"group name: a template without {n} is used as it is");
}



// ---- Convert to instrument tracks ----

// A lane playing `channels`, from `patterns` and from clips of `clipChannels` (audio or automation clips).
static FLMTrack *lanes2(FLMModel *m, int i, NSArray *patterns, NSArray *clipChannels) {
    FLMTrack *t = [m track:i];
    t.lanePatterns = patterns;
    t.clipChannels = clipChannels;
    return t;
}

static void test_convert_errors(void) {
    FLMModel *m = P(12, @[
        @[@"DRUMS", @0, @-1, @NO, @[]], @[@"Loop", @0, @-1, @YES, @[@1, @2]], @[@"Toms", @0, @-1, @NO, @[@1, @2]],
        @[@"Two", @0, @-1, @NO, @[@1, @2]], @[@"Mixed", @0, @-1, @NO, @[@1, @2, @4]], @[@"Auto", @0, @-1, @NO, @[@1, @2, @43]],
        @[@"Kick", @0, @-1, @NO, @[@4]], @[@"Inst", @3, @1, @NO, @[@1, @2]], @[@"Shared", @0, @-1, @NO, @[@1, @2]],
        @[@"Again", @0, @-1, @NO, @[@1, @2]],
    ]);
    lanes2(m, 2, @[@7], @[]);
    lanes2(m, 3, @[], @[@1, @2]);
    lanes2(m, 4, @[@7, @8], @[]);
    lanes2(m, 5, @[@6], @[@4]);
    lanes2(m, 6, @[@5], @[@43]);
    lanes2(m, 8, @[@4], @[]);
    lanes2(m, 9, @[@9], @[]);
    lanes2(m, 10, @[@9], @[]);
    NSString *free = @"Convert works on a free track with several instruments", *one = @"Convert works on a track with clips of one pattern";
    check([FLMConvertError(m, 1) isEqual:free] && [FLMConvertError(m, 7) isEqual:free] && [FLMConvertError(m, 8) isEqual:free] &&
              [FLMConvertError(m, 11) isEqual:free],
          @"convert: an empty group parent, a one-instrument lane, an instrument track, a track past the last: not free and multi");
    check([FLMConvertError(m, 3) isEqual:one] && [FLMConvertError(m, 4) isEqual:one] && [FLMConvertError(m, 5) isEqual:one],
          @"convert: audio clips, two patterns, a pattern next to an audio clip: not clips of one pattern");
    check([FLMConvertError(m, 2) isEqual:@"FL can't nest groups: ungroup DRUMS first or pick tracks outside a group"],
          @"convert: a lane inside an FL group gets the nesting message");
    check([FLMConvertError(m, 9) isEqual:@"Convert works on a pattern used on this track only"], @"convert: a pattern also on another lane is refused");
    check(FLMConvertError(m, 6) == nil, @"convert: one pattern of two instruments, an automation clip beside it: accepted");
}


// Convert refuses to move instruments off a mixer channel they share when it has effects: they would lose them.
static void test_convert_shared_effects(void) {
    // Instruments 1 and 2 both on mixer 5, 3 on Master with 4, 7 alone on 6, 8 on 9 with channel 9 (not in the
    // pattern).
    NSDictionary *targets = @{@1: @5, @2: @5, @3: @0, @4: @0, @7: @6, @8: @9, @9: @9};
    NSDictionary *shared = FLMSharedMixers(@[@1, @2, @3, @7, @8], targets);
    check([shared isEqual:@{@5: @[@1, @2], @9: @[@8, @9]}],
          @"convert: 1 and 2 share mixer 5, 8 shares 9 with channel 9; Master and a channel of its own don't count");
    NSDictionary *names = @{@1: @"Kick", @2: @"Snare", @8: @"Clap", @9: @""};
    check(FLMConvertSharedError(shared, [NSSet set], names) == nil, @"convert: shared channels without effects: accepted, as before");
    check(FLMConvertSharedError(shared, [NSSet setWithObject:@6], names) == nil, @"convert: effects on a channel nobody shares: accepted");
    NSString *five = @"Kick and Snare share mixer track 5 with effects; give them their own tracks first";
    check([FLMConvertSharedError(shared, [NSSet setWithObject:@5], names) isEqual:five], [@"convert: refused, \"" stringByAppendingFormat:@"%@\"", five]);
    check([FLMConvertSharedError(shared, [NSSet setWithArray:@[@9, @5]], names) isEqual:five], @"convert: two such channels: the lowest is named");
    check([FLMConvertSharedError(shared, [NSSet setWithObject:@9], names)
              isEqual:@"Clap and channel 9 share mixer track 9 with effects; give them their own tracks first"],
          @"convert: a channel without a name is named by its number");
    NSDictionary *three = FLMSharedMixers(@[@1], @{@1: @4, @2: @4, @3: @4});
    check([FLMConvertSharedError(three, [NSSet setWithObject:@4], @{@1: @"A", @2: @"B", @3: @"C"})
              isEqual:@"A, B and C share mixer track 4 with effects; give them their own tracks first"],
          @"convert: three channels on it: \"A, B and C share …\"");
}



static void test_selection_range(void) {
    FLMModel *m = P(12, tenRows());
    int first = 0, last = 0;
    [m track:4].selected = YES;
    [m track:5].selected = YES;
    check(FLMSelectionRange(m, 5, &first, &last) && first == 4 && last == 5, @"selection: 4 and 5 selected, clicked 5 -> 4..5");
    check(FLMSelectionRange(m, 8, &first, &last) && first == 8 && last == 8, @"selection: 4 and 5 selected, clicked 8 -> 8 alone");
    [m track:5].selected = NO;
    [m track:6].selected = YES;
    check(!FLMSelectionRange(m, 0, &first, &last) && !FLMSelectionRange(m, 4, &first, &last), @"selection: 4 and 6 are not neighbours");
    [m track:4].selected = NO;
    [m track:6].selected = NO;
    check(!FLMSelectionRange(m, 0, &first, &last), @"selection: nothing selected, nothing clicked");
}



static NSDictionary *route(int channel, int mixer) { return op(@"channel_route", @{@"channel": @(channel), @"mixer": @(mixer)}); }

static NSDictionary *insertAfter(int track) { return op(@"mx_insert_after", @{@"track": @(track)}); }

// Sync mode: an instrument on Playlist track n plays on mixer track n, and a strip's effects stay with its number: a
// sound moved from track 4 to 5 plays through strip 5's effects. Routing only: no plan moves a strip to follow the
// Playlist.
static void test_sync_rule(void) {
    // Channels 1 and 2 play on their tracks' strips 4 and 5; channel 3 plays through Master.
    NSMutableArray *rows = [NSMutableArray array];
    for (int i = 1; i <= 6; i++) [rows addObject:lane(@[])];
    rows[3] = lane(@[@1]);
    rows[4] = lane(@[@2]);
    NSDictionary *targets = @{@1: @4, @2: @5, @3: @0, @7: @12, @9: @1};
    checkOps(FLMPlanSync(M(29, @{}, targets, rows)), @[], @"sync rule: instruments on their tracks' strips: no ops");
    rows[2] = lane(@[@3]);
    checkOps(FLMPlanSync(M(29, @{}, targets, rows)), @[route(3, 3)], @"sync rule: a pattern through Master put on track 3 plays on mixer 3");
    rows[2] = lane(@[]);
    rows[3] = lane(@[@2]);
    rows[4] = lane(@[@1]);
    checkOps(FLMPlanRoute(M(29, @{}, targets, rows)), (@[route(1, 5), route(2, 4)]),
             @"sync rule: tracks 4 and 5 swapped: each instrument plays on its new number's strip, no strip moves");
    rows[3] = lane(@[@1]);
    rows[4] = lane(@[@2]);
    rows[0] = lane(@[@7]);
    checkOps(FLMPlanSync(M(29, @{}, targets, rows)), @[route(7, 1)],
             @"sync rule: Serum with its own channel 12 put on track 1 plays on 1; 12 stays, the others keep their numbers");
    checkOps(FLMPlanSync(M(29, @{}, @{@1: @4, @2: @5, @7: @0, @9: @1}, rows)), @[route(7, 1)],
             @"sync rule: Serum through Master put on track 1 plays on 1 beside the unplaced Kick (channel 9 on 1, untouched)");

    // A lane past the mixer: strips are added up to it.
    NSMutableArray *far = [NSMutableArray array];
    for (int i = 1; i <= 29; i++) [far addObject:lane(@[])];
    [far addObject:lane(@[@3])];
    checkOps(FLMPlanSync(M(29, @{}, targets, far)), (@[insertAfter(29), route(3, 30)]), @"sync rule: a pattern on track 30: strip 30 added, the instrument on 30");
}


// A random model: free lanes, audio and instrument tracks, buses, Master and shared channels.
static FLMModel *randomModel(unsigned seed) {
    srandom(seed);
    int mixerLast = 3 + (int)(random() % 20);
    NSMutableDictionary *types = [NSMutableDictionary dictionary], *mixers = [NSMutableDictionary dictionary];
    for (int c = 1; c <= 12; c++) {
        types[@(c)] = @(random() % 6 == 0 ? 5 : random() % 8 == 0 ? 3 : 0);
        mixers[@(c)] = @(random() % (mixerLast + 1));
    }
    NSMutableArray *rows = [NSMutableArray array];
    for (long n = 1 + random() % 15; (long)rows.count < n;) {
        long c = 1 + random() % 12;
        switch (random() % 5) {
            case 0: [rows addObject:lane(@[])]; break;
            case 1: [rows addObject:lane(random() % 3 ? @[@(c)] : @[@(c), @(c % 12 + 1)])]; break;
            case 2: [rows addObject:@[@"", @1, @(random() % (mixerLast + 1)), @NO, @[]]]; break;
            case 3: [rows addObject:@[@"", @3, @(c), @NO, @[]]]; break;
            default:
                [rows addObject:@[@"BUS", @1, @(1 + random() % mixerLast), @NO, @[]]];
                for (long k = 1 + random() % 2; k > 0; k--) [rows addObject:@[@"", @0, @-1, @YES, @[@(1 + random() % 12)]]];
        }
    }
    return M(mixerLast, types, mixers, rows);
}

// Applies mx_move ops to `mixer` (position -> original channel); NO when one is out of range.
static BOOL applyMoves(NSMutableArray *mixer, NSArray<NSDictionary *> *ops) {
    for (NSDictionary *o in ops) {
        if (![o[@"op"] isEqual:@"mx_move"]) continue;
        NSInteger from = [o[@"from"] integerValue], to = [o[@"to"] integerValue], last = (NSInteger)mixer.count - 1;
        if (from < 1 || to < 1 || from > last || to > last) return NO;
        id channel = mixer[(NSUInteger)from];
        [mixer removeObjectAtIndex:(NSUInteger)from];
        [mixer insertObject:channel atIndex:(NSUInteger)to];
    }
    return YES;
}

// Applies insert, move and route ops to a model as FL would: strips keep their content, every mixer reference follows
// its strip, a route sets the channel's target. NO when an op is out of range.
static BOOL applyOps(FLMModel *m, NSArray<NSDictionary *> *ops) {
    NSMutableArray *mixer = [NSMutableArray array];  // position -> strip id (old number; new strips get 1000 + n)
    for (int c = 0; c <= m.mixerLast; c++) [mixer addObject:@(c)];
    NSMutableDictionary *routed = [NSMutableDictionary dictionary];
    for (NSDictionary *o in ops) {
        NSInteger last = (NSInteger)mixer.count - 1;
        if ([o[@"op"] isEqual:@"mx_insert_after"]) {
            NSInteger at = [o[@"track"] integerValue] + 1;
            if (at < 1 || at > last + 1) return NO;
            [mixer insertObject:@(1000 + mixer.count) atIndex:(NSUInteger)at];
        } else if ([o[@"op"] isEqual:@"mx_move"]) {
            if (!applyMoves(mixer, @[o])) return NO;
        } else if ([o[@"op"] isEqual:@"channel_route"]) {
            NSInteger x = [o[@"mixer"] integerValue];
            if (x < 1 || x > last) return NO;
            routed[o[@"channel"]] = mixer[(NSUInteger)x];  // the strip, wherever later ops move it
        }
    }
    NSMutableDictionary<NSNumber *, NSNumber *> *place = [NSMutableDictionary dictionary];
    for (NSUInteger p = 0; p < mixer.count; p++) place[mixer[p]] = @(p);
    for (FLMTrack *t in m.tracks)
        if (place[@(t.linkMixer)]) t.linkMixer = place[@(t.linkMixer)].intValue;
    NSMutableDictionary *targets = [NSMutableDictionary dictionary];
    [m.channelMixer enumerateKeysAndObjectsUsingBlock:^(NSNumber *c, NSNumber *x, BOOL *stop) { targets[c] = place[routed[c] ?: x] ?: x; }];
    m.channelMixer = targets;
    m.mixerLast = (int)mixer.count - 1;
    FLMModelDerive(m);
    return YES;
}

static void test_sync_reaches_in_sync(void) {
    int synced = 0, changed = 0;
    for (unsigned seed = 1; seed <= 20; seed++) {
        FLMModel *m = randomModel(seed);
        FLMPlan *plan = FLMPlanSync(m);
        BOOL moves = NO;
        for (NSDictionary *o in plan.ops) moves = moves || [o[@"op"] isEqual:@"mx_move"];
        BOOL ok = !plan.error && applyOps(m, plan.ops) && FLMInSync(m) && FLMPlanRoute(m).ops.count == 0;
        if (ok) synced++;
        else printf("  seed %u: error %s, ops %s\n", seed, plan.error.UTF8String ?: "nil", plan.ops.description.UTF8String);
        if (plan.ops.count && !moves) changed++;
    }
    check(synced == 20 && changed > 0,
          [NSString stringWithFormat:@"sync: %d of 20 random models end in sync and need nothing more (%d by routes and new strips alone)",
                                     synced, changed]);
}

// Sync mode: a Playlist insert or delete gets the same on the mixer, so every track keeps playing through its strip.
static void test_strips(void) {
    NSArray *A = @[@"A", @0, @-1, @NO, @[@1]], *B = @[@"B", @0, @-1, @NO, @[@2]], *C = @[@"C", @0, @-1, @NO, @[@4]];
    NSArray *W = @[@"W", @0, @-1, @NO, @[@1, @2]], *W1 = @[@"W", @0, @-1, @NO, @[@1]], *D = @[@"", @0, @-1, @NO, @[@2]];
    NSArray *e = lane(@[]);
    FLMModel *(^at)(NSArray *) = ^FLMModel *(NSArray *rows) { return P(12, rows); };
    NSArray *(^ins)(int) = ^NSArray *(int t) { return @[@"+", @(t)]; }, *(^del)(int) = ^NSArray *(int t) { return @[@"-", @(t)]; };
    checkOps(FLMPlanStrips(at(@[A, B, C]), @[ins(2)]), @[insertAfter(1)], @"strips: FL inserted a track at 2 above B and C: an empty strip at 2");
    checkOps(FLMPlanStrips(at(@[A, B, C]), @[del(2)]), @[op(@"mx_delete_strip", @{@"track": @2, @"own": @[@2]})],
             @"strips: FL deleted track 2 with C below: strip 2 goes with its effects (B's own instrument 2 doesn't keep it)");
    checkOps(FLMPlanStrips(at(@[A, W, C]), @[del(2)]), @[op(@"mx_delete_strip", @{@"track": @2, @"own": @[@1, @2]})],
             @"strips: a multi-instrument track deleted: its strip goes unless an instrument other than its own two plays through it");
    checkOps(FLMPlanStrips(at(@[A, @[@"I", @3, @7, @NO, @[]], C]), @[del(2)]),
             @[op(@"mx_delete_strip", @{@"track": @2, @"own": @[@7]})], @"strips: an instrument track deleted: its channel 7 is its own");
    checkOps(FLMPlanStrips(at(@[A, B, C]), @[]), @[], @"strips: a move or a clip moved between tracks (no insert, no delete): nothing");
    FLMModel *linked = at(@[A, @[@"Serum 2 #2", @3, @9, @NO, @[]], e, @[@"", @0, @-1, @NO, @[@9]]]);
    checkOps(FLMPlanLinks(linked), (@[op(@"pl_mode", @{@"track": @2, @"mode": @"free"}),
                                      op(@"pl_mode", @{@"track": @4, @"mode": @"instrument", @"channel": @9})]),
             @"links: instrument track 2's only clip moved to track 4: track 4 becomes channel 9's instrument track, 2 free");
    checkOps(FLMPlanLinks(at(@[A, @[@"I", @3, @9, @NO, @[@9]], @[@"", @0, @-1, @NO, @[@9]]])), @[],
             @"links: an instrument track that still has a clip keeps its link");
    checkOps(FLMPlanStrips(at(@[A, B, e]), @[]), @[],
             @"strips: the only clip of track 2 moved to the empty track 3: no strip in or out, only routes");
    checkOps(FLMPlanStrips(at(@[A, B]), @[ins(2), ins(3)]), (@[insertAfter(1), insertAfter(2)]),
             @"strips: two empty tracks inserted above B: two empty strips at 2 and 3");
    checkOps(FLMPlanStrips(at(@[A, W, C]), @[ins(3)]), @[insertAfter(2)],
             @"strips: Split by channel on W put its second instrument on a new track 3: an empty strip at 3");
    check([FLMPlanChangedTracks(at(@[A, W, C]), at(@[A, W1, D, C]), @[ins(3)]) isEqual:[NSIndexSet indexSetWithIndex:3]],
          @"changed tracks: the split's new track 3; W kept its name, mode and color, C only moved down");
    checkOps(FLMPlanStrips(at(@[A, e, e, C]), @[del(4), del(3), del(2)]), @[], @"strips: the last used tracks deleted: nothing below, nothing");
    checkOps(FLMPlanStrips(at(@[A, C]), @[ins(2)]), @[insertAfter(1)], @"strips: a track with clips inserted (FL's Clone) above C: a strip for it");
    checkOps(FLMPlanStrips(at(@[A, B]), @[ins(3)]), @[], @"strips: an empty track inserted below the last used one: nothing to push");
    checkOps(FLMPlanStrips(P(1, @[A, B]), @[ins(2)]), @[], @"strips: never past the last mixer insert (track 2 has no strip to push)");
    NSArray *bus = @[@"BUS 1", @1, @12, @NO, @[]];
    checkOps(FLMPlanStrips(at(@[A, B, C, bus]), @[del(2)]), @[op(@"mx_delete_strip", @{@"track": @2, @"own": @[@2]})],
             @"strips: a delete above a bus track: its strip only, never the bus channel");
}







// ---- FL's view names are read from object ivars only ----

@interface FLMTestPluginView : NSObject {  // a view of other code with an "fData" that is no object
  @public
    uintptr_t fData;
}
@end
@implementation FLMTestPluginView
@end

@interface FLMTestFLView : NSObject {  // as MacVcl's MVCustomControl
  @public
    NSString *fData;
}
@end
@implementation FLMTestFLView
@end

static void test_view_names(void) {
    FLMTestPluginView *plugin = [FLMTestPluginView new];
    plugin->fData = 0x10;  // retaining that as an object would crash
    FLMTestFLView *fl = [FLMTestFLView new];
    fl->fData = @"TEventEditForm:EventEditForm";
    check([FLMControlName((NSView *)plugin) isEqual:@""] && FLMViewControl((NSView *)plugin) == NULL,
          @"views: an fData that isn't an object gives no name (never read as one)");
    check([FLMControlName((NSView *)fl) isEqual:@"TEventEditForm:EventEditForm"], @"views: an object fData (MacVcl's) is the name");
}

// ---- log level and rotation (run.sh gives the test its own FLMODS_LOG_DIR, no FLMODS_DEV) ----

static void test_log(void) {
    NSString *dir = NSProcessInfo.processInfo.environment[@"FLMODS_LOG_DIR"];
    NSString *path = [dir stringByAppendingPathComponent:@"fruitymods.log"], *older = [path stringByAppendingString:@".1"];
    NSString *(^text)(void) = ^{ return [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil] ?: @""; };
    if (!dir.length || getenv("FLMODS_DEV")) {
        check(NO, @"log: needs FLMODS_LOG_DIR and no FLMODS_DEV");
        return;
    }
    FLMLogSetDebug(NO);
    FLMLogDebug(@"per-event line 1");
    FLMLog(@"action line");
    check([text() containsString:@"action line"] && ![text() containsString:@"per-event line 1"],
          @"log: log_level info writes the normal lines, not the per-event ones");
    FLMLogSetDebug(YES);
    FLMLogDebug(@"per-event line 2");
    FLMLogSetDebug(NO);
    check([text() containsString:@"per-event line 2"], @"log: log_level debug writes the per-event lines too");
    NSString *kb = [@"" stringByPaddingToLength:1000 withString:@"x" startingAtIndex:0];
    for (int i = 0; i < 2200; i++) FLMLog(@"%@", kb);
    NSDictionary *now = [NSFileManager.defaultManager attributesOfItemAtPath:path error:nil];
    NSDictionary *old = [NSFileManager.defaultManager attributesOfItemAtPath:older error:nil];
    check(old.fileSize > 2 * 1024 * 1024 && now.fileSize < 1024 * 1024 && [[NSString stringWithContentsOfFile:older encoding:NSUTF8StringEncoding
                                                                                                          error:nil] containsString:@"action line"],
          [NSString stringWithFormat:@"log: past 2 MB fruitymods.log became fruitymods.log.1 and a new fruitymods.log started (%llu and %llu bytes)", old.fileSize, now.fileSize]);
}

// ---- the watcher never follows a project that was merely opened ----

static void test_watch_mark(void) {
    FLMWatchMark base = {.travels = 3, .resets = 1, .arrangement = 0x1000, .entries = 5}, now = base;
    check(FLMAbletonMayFollow(base, now), @"ableton: same travels, resets and arrangement, FL's history past its reset entry: follows");
    now.travels = 4;
    check(!FLMAbletonMayFollow(base, now), @"ableton: after an undo or redo: a new baseline, nothing follows");
    now = base;
    now.resets = 2;
    check(!FLMAbletonMayFollow(base, now), @"ableton: FL reset its history (another project opened): a new baseline, nothing follows");
    now = base;
    now.arrangement = 0x2000;
    check(!FLMAbletonMayFollow(base, now), @"ableton: another arrangement: a new baseline, nothing follows");
    // An empty project (in sync) as the baseline and the opened project read later, FL's history still at its reset
    // entry.
    base.entries = now.entries = 1;
    base.onlyReset = now.onlyReset = YES;
    now.arrangement = base.arrangement;
    check(!FLMAbletonMayFollow(base, now), @"ableton: FL's history holds only its reset entry (a project being opened): nothing follows");
    now.entries = 2;
    now.onlyReset = NO;
    check(FLMAbletonMayFollow(base, now), @"ableton: FL's first entry after the reset: follows from the baseline taken before it");
    base.entries = 0;
    base.onlyReset = NO;
    check(!FLMAbletonMayFollow(base, base), @"ableton: FL's history empty (FL starting, its first reset skipped): nothing follows");
    now.entries = 1;
    check(FLMAbletonMayFollow(base, now), @"ableton: then FL's first entry (the user's, not a reset entry): follows");
    now.entries = -1;
    check(!FLMAbletonMayFollow(base, now), @"ableton: FL's history unavailable: nothing follows");
    base = now = (FLMWatchMark){.travels = 3, .resets = 1, .arrangement = 0x1000, .entries = 5};
    now.grouped = YES;
    check(!FLMAbletonMayFollow(base, now),
          @"sync mode: the Playlist changed inside a mod action's undo group (Create bus, Automate, Add track): no second strip");
}

// ---- Sync's channel groups by structure ----

// Rows "name" (a track) or "-name" (grouped with above); colors 1 for each track, 7 for "G" rows; Sync mode on.
static FLMModel *G(int mixerLast, NSArray<NSString *> *rows) {
    NSMutableArray *r = [NSMutableArray array];
    for (NSString *x in rows) [r addObject:@[[x hasPrefix:@"-"] ? [x substringFromIndex:1] : x, @0, @-1, @([x hasPrefix:@"-"]), @[]]];
    FLMModel *m = M(mixerLast, @{}, @{}, r);
    for (FLMTrack *t in m.tracks) t.color = [t.name hasPrefix:@"G"] ? 7 : 1;
    FLMMarkBusesInSync(YES);
    FLMMarkBuses(m);
    FLMMarkBusesInSync(NO);
    FLMModelDerive(m);
    return m;
}

static NSArray *rot(int from, int count, int to) {
    int32_t map[502];
    FLMRotationMap(from, count, to, map);
    NSMutableArray *o = [NSMutableArray array];
    for (int i = 1; i <= 500; i++) [o addObject:@(map[i])];
    return o;
}

static NSDictionary *colorsOff(void) { return @{@"group_colors": @"off", @"group_separators": @NO}; }

static void test_groups_by_structure(void) {
    FLMModel *m = G(10, @[@"A", @"G", @"-b", @"-c", @"D"]);
    check([m track:2].kind == FLMKindBus && [m track:2].mixer == 2 && FLMBuses(m).count == 1 && FLMChildren(m, [m track:2]).count == 2,
          @"groups: any group track with tracks under it is a channel group on its own strip, whatever its name");
    check(FLMGroupStrip(m, 3) == 2 && FLMGroupStrip(m, 4) == 2 && FLMGroupStrip(m, 2) == 0 && FLMGroupStrip(m, 5) == 0,
          @"groups: the children's group strip is the group track's");
    FLMModel *off = M(10, @{}, @{}, @[lane(@[]), @[@"G", @0, @-1, @NO, @[]], @[@"", @0, @-1, @YES, @[]]]);
    FLMMarkBuses(off);
    FLMModelDerive(off);
    check(FLMBuses(off).count == 0, @"groups: Sync mode off, FL's groups are FL's own");
    check(G(2, @[@"A", @"B", @"G", @"-c"]).tracks[2].kind != FLMKindBus, @"groups: a group track past the last insert has no strip: no channel group");
}

static void test_create_group(void) {
    NSDictionary *s = @{@"bus_name_template": @"Group {n}", @"bus_color": @"#9C3D65", @"ableton_mode": @YES, @"bus_dock": @"middle"};
    FLMModel *m = G(12, @[@"A", @"B", @"C", @"D", @"E"]);
    checkOps(FLMPlanCreateBus(m, 2, 3, s, nil), (@[
        op(@"pl_insert_above", @{@"track": @2}), op(@"pl_name", @{@"track": @2, @"name": @"Group 2", @"color": @0x653D9C}),
        op(@"pl_grouped", @{@"first": @3, @"last": @4, @"on": @YES}), insertAfter(1), op(@"mx_name", @{@"track": @2, @"color": @0x653D9C}),
        op(@"derive", @{@"orig": [@[@1, @0] arrayByAddingObjectsFromArray:[rot(1, 1, 1) subarrayWithRange:NSMakeRange(1, 498)]]}),
    ]), @"create group: a track and its strip at 2 (no strip name), its tracks grouped under it, the derive step");
    NSMutableDictionary *docked = [s mutableCopy];
    docked[@"bus_dock"] = @"right";
    check([FLMPlanCreateBus(m, 2, 3, docked, nil).ops containsObject:op(@"mx_dock", @{@"track": @2, @"side": @"right"})], @"create group: docked as bus_dock says");
    NSArray *past = FLMPlanCreateBus(G(3, @[@"A", @"B", @"C", @"D", @"E"]), 4, 5, s, nil).ops;
    check([past containsObject:insertAfter(3)] && [past containsObject:insertAfter(4)] && [past containsObject:insertAfter(5)] &&
              ![past containsObject:insertAfter(2)],
          @"create group past the last insert (3): strips appended up to its last track's (6)");
    NSMutableDictionary *noSync = [s mutableCopy];
    noSync[@"ableton_mode"] = @NO;
    checkError(FLMPlanCreateBus(m, 2, 3, noSync, nil), @"Turn on Sync mode to create channel groups");
    checkError(FLMPlanCreateBus(G(12, @[@"A", @"G", @"-b", @"C"]), 3, 4, s, nil), @"FL can't nest groups: ungroup G first or pick tracks outside a group");
    check(FLMPlanCreateBus(G(12, @[@"G", @"-a", @"B", @"C"]), 3, 4, s, nil).error == nil,
          @"create group: right below another group: planned, not refused");
    checkError(FLMPlanCreateBus(G(500, @[@"A"]), 1, 1, s, nil), @"The mixer is full");
}

static void test_derive_routes_colors(void) {
    NSDictionary *colors = @{@"group_colors": @"children", @"_default_track_color": @1, @"group_separators": @NO};
    NSNumber *shade = FLMChildShade(@7);
    FLMModel *before = G(12, @[@"G", @"-a", @"B", @"C"]);
    FLMModel *join = G(12, @[@"G", @"-a", @"-B", @"C"]);  // B joined (grouped byte set)
    checkOps((FLMPlan *)({ FLMPlan *p = [FLMPlan new]; p.ops = FLMDeriveGroups(before, join, nil, colors); p; }), (@[
        op(@"bus_route", @{@"children": @[@3], @"bus": @1}), op(@"pl_name", @{@"track": @3, @"color": shade}), op(@"mx_name", @{@"track": @3, @"color": shade}),
    ]), @"derive: a track that joins a group sends into its strip and takes its child shade (Playlist and strip)");
    [join track:3].color = shade.unsignedIntValue;
    FLMModel *left = G(12, @[@"G", @"-a", @"B", @"C"]);
    [left track:3].color = shade.unsignedIntValue;
    left.mixerColors = @{@3: shade};
    checkOps((FLMPlan *)({ FLMPlan *p = [FLMPlan new]; p.ops = FLMDeriveGroups(join, left, nil, colors); p; }), (@[
        op(@"bus_unroute", @{@"children": @[@3], @"bus": @1}), op(@"pl_name", @{@"track": @3, @"color": @1}), op(@"mx_name", @{@"track": @3, @"color": @(FLMNoColor)}),
    ]), @"derive: one that leaves goes back on Master and drops the shade, Playlist and strip");
    [left track:3].color = 99;
    left.mixerColors = @{@3: @99};
    check(FLMDeriveGroups(join, left, nil, colors).count == 1, @"derive: a color the user set stays when it leaves");
    // FL recolored the track alone while it was in the group (an instrument track takes its channel's color): its strip
    // still has the shade and drops it, to its track's color.
    [left track:3].color = 55;
    left.mixerColors = @{@3: shade};
    checkOps((FLMPlan *)({ FLMPlan *p = [FLMPlan new]; p.ops = FLMDeriveGroups(join, left, nil, colors); p; }), (@[
        op(@"bus_unroute", @{@"children": @[@3], @"bus": @1}), op(@"mx_name", @{@"track": @3, @"color": @55}),
    ]), @"derive: a strip still in the shade drops it when its track left with a color FL gave it alone");
    [left track:3].color = 1;
    checkOps((FLMPlan *)({ FLMPlan *p = [FLMPlan new]; p.ops = FLMDeriveGroups(join, left, nil, colors); p; }), (@[
        op(@"bus_unroute", @{@"children": @[@3], @"bus": @1}), op(@"mx_name", @{@"track": @3, @"color": @(FLMNoColor)}),
    ]), @"derive: a strip in the shade under a track in FL's plain color: no color of its own");
    // An instrument track in the shade goes back to its channel's color, its strip with it (its color before the
    // group).
    [left track:3].color = shade.unsignedIntValue;
    [left track:3].mode = 3;
    [left track:3].channelColor = 0x3355AA;
    checkOps((FLMPlan *)({ FLMPlan *p = [FLMPlan new]; p.ops = FLMDeriveGroups(join, left, nil, colors); p; }), (@[
        op(@"bus_unroute", @{@"children": @[@3], @"bus": @1}), op(@"pl_name", @{@"track": @3, @"color": @0x3355AA}),
        op(@"mx_name", @{@"track": @3, @"color": @0x3355AA}),
    ]), @"derive: an instrument track that leaves takes its channel's color back, its strip too");
    [left track:3].mode = 0;
    left.mixerColors = @{};
    FLMModel *moved = G(12, @[@"B", @"G", @"-a", @"C"]);  // B (3) moved to 1 by a reorder: group block shifted down by one
    check(FLMDeriveGroups(before, moved, rot(3, 1, 1), colorsOff()).count == 0, @"derive: a group moved whole: no route changes (routes travel with strips)");
    FLMModel *two = G(12, @[@"G", @"-a", @"H", @"-b"]), *swap = G(12, @[@"G", @"H", @"-b", @"-a"]);  // a (2) moved to 4: from G into H
    checkOps((FLMPlan *)({ FLMPlan *p = [FLMPlan new]; p.ops = FLMDeriveGroups(two, swap, rot(2, 1, 4), colorsOff()); p; }), (@[
        op(@"bus_unroute", @{@"children": @[@4], @"bus": @1}), op(@"bus_route", @{@"children": @[@4], @"bus": @2}),
    ]), @"derive: from one group into another: off the old group's strip (now 1), into the new one's (2)");
    FLMModel *inserted = G(12, @[@"G", @"-a", @"-new", @"-b"]);
    NSArray *ins = [@[@1, @2, @0] arrayByAddingObjectsFromArray:[rot(1, 1, 1) subarrayWithRange:NSMakeRange(2, 497)]];
    checkOps((FLMPlan *)({ FLMPlan *p = [FLMPlan new]; p.ops = FLMDeriveGroups(G(12, @[@"G", @"-a", @"-b"]), inserted, ins, colorsOff()); p; }),
             @[op(@"bus_route", @{@"children": @[@3], @"bus": @1})], @"derive: a new track inside a group: its new strip sends into the group's");
    FLMModel *gone = G(12, @[@"a", @"b"]);
    NSArray *del = [rot(1, 1, 1) subarrayWithRange:NSMakeRange(1, 499)];
    check(FLMDeriveGroups(G(12, @[@"G", @"-a", @"-b"]), gone, [del arrayByAddingObject:@0], colorsOff()).count == 0,
          @"derive: the group track deleted with its strip: nothing sends to it any more (FL handed its senders on)");
    checkOps((FLMPlan *)({ FLMPlan *p = [FLMPlan new]; p.ops = FLMDeriveGroups(G(3, @[@"A", @"B", @"C", @"G", @"-d"]), G(3, @[@"A", @"B", @"C", @"G", @"-d", @"-E"]), nil, colors); p; }),
             @[op(@"pl_name", @{@"track": @6, @"color": shade})], @"derive: a track past the last insert joins: its shade, no strip to route or color");
    FLMModel *grown = G(6, @[@"A", @"B", @"C", @"G", @"-d", @"-e"]), *short_ = G(4, @[@"A", @"B", @"C", @"G", @"-d", @"-e"]);
    checkOps((FLMPlan *)({ FLMPlan *p = [FLMPlan new]; p.ops = FLMDeriveGroups(short_, grown, nil, colors); p; }),
             (@[op(@"bus_route", @{@"children": @[@5], @"bus": @4}), op(@"bus_route", @{@"children": @[@6], @"bus": @4})]),
             @"derive: strips appended under a group's tracks: routed into it, no color changed");
}

static void test_derive_separators(void) {
    NSDictionary *on = @{@"group_colors": @"off"};
    FLMModel *none = G(12, @[@"A", @"B", @"C", @"D", @"E"]), *group = G(12, @[@"A", @"G", @"-b", @"-c", @"D"]);
    check([FLMGroupSeparators(group) isEqual:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(2, 4)]] == NO &&
              [FLMGroupSeparators(group) containsIndex:2] && [FLMGroupSeparators(group) containsIndex:5] && FLMGroupSeparators(group).count == 2,
          @"separators: in order, before the group's strip 2 and on 5, after its last track's");
    group.mixerDocked = [NSSet setWithObject:@2];
    check([FLMGroupSeparators(group) containsIndex:3] && [FLMGroupSeparators(group) containsIndex:5], @"separators: docked, before its first track's strip 3");
    group.mixerDocked = [NSSet set];
    checkOps((FLMPlan *)({ FLMPlan *p = [FLMPlan new]; p.ops = FLMDeriveGroups(none, group, nil, on); p; }), (@[
        op(@"bus_route", @{@"children": @[@3], @"bus": @2}), op(@"bus_route", @{@"children": @[@4], @"bus": @2}),
        op(@"mx_separator", @{@"track": @2, @"on": @YES}), op(@"mx_separator", @{@"track": @5, @"on": @YES}),
    ]), @"separators: a new group sets its two");
    group.mixerSeparators = [NSIndexSet indexSetWithIndex:2];
    NSMutableIndexSet *both = [NSMutableIndexSet indexSetWithIndex:2];
    [both addIndex:5];
    [both addIndex:9];  // the user's own, far away
    group.mixerSeparators = both;
    FLMModel *ungrouped = G(12, @[@"A", @"G", @"b", @"c", @"D"]);
    ungrouped.mixerSeparators = both;
    NSArray *ops = FLMDeriveGroups(group, ungrouped, nil, on);
    check([ops containsObject:op(@"mx_separator", @{@"track": @2, @"on": @NO})] && [ops containsObject:op(@"mx_separator", @{@"track": @5, @"on": @NO})] &&
              ![ops containsObject:op(@"mx_separator", @{@"track": @9, @"on": @NO})],
          @"separators: a group gone takes its two (the mod's); the user's own on 9 stays");
    FLMModel *shorter = G(12, @[@"A", @"G", @"-b", @"c", @"D"]);  // c left: the group ends at 3 now
    shorter.mixerSeparators = both;
    ops = FLMDeriveGroups(group, shorter, nil, on);
    check([ops containsObject:op(@"mx_separator", @{@"track": @5, @"on": @NO})] && [ops containsObject:op(@"mx_separator", @{@"track": @4, @"on": @YES})] &&
              ![ops containsObject:op(@"mx_separator", @{@"track": @2, @"on": @NO})],
          @"separators: they cling to the group: the one after it moves from 5 to 4");
    FLMModel *moved = G(12, @[@"A", @"D", @"G", @"-b", @"-c"]);  // the group block moved down by one (D 5 -> 2)
    moved.mixerSeparators = [NSIndexSet indexSetWithIndex:3];   // separators travel with their strips: 2 -> 3, 5 -> 2
    NSMutableIndexSet *m2 = [NSMutableIndexSet indexSetWithIndex:3];
    [m2 addIndex:2];
    moved.mixerSeparators = m2;
    ops = FLMDeriveGroups(group, moved, rot(5, 1, 2), on);
    check([ops containsObject:op(@"mx_separator", @{@"track": @2, @"on": @NO})] && [ops containsObject:op(@"mx_separator", @{@"track": @6, @"on": @YES})] && ops.count == 2,
          @"separators: a block move: the one that travelled onto D's strip goes, the group's end gets one");
    FLMModel *bare = G(12, @[@"A", @"G", @"-b", @"-c", @"D"]), *joined = G(12, @[@"A", @"G", @"-b", @"-c", @"-D"]);
    ops = FLMDeriveGroups(bare, joined, nil, on);
    check(![[ops valueForKey:@"op"] containsObject:@"mx_separator"], @"separators: a group that had none gets none when a track joins");
    NSMutableDictionary *off = [on mutableCopy];
    off[@"group_separators"] = @NO;
    check(FLMDeriveGroups(none, group, nil, off).count == 2, @"separators: setting off, none touched");
}

static void test_move_plans(void) {
    FLMModel *m = G(12, @[@"A", @"B", @"C", @"G", @"-d", @"-e", @"F"]);
    checkOps(FLMPlanMoveTrack(m, 2, 1, NO, nil), @[op(@"reorder", @{@"from": @2, @"to": @1, @"count": @1, @"strips": @NO})],
             @"move: Sync off, the Playlist only");
    checkOps(FLMPlanMoveTrack(m, 2, 1, YES, nil), (@[op(@"reorder", @{@"from": @2, @"to": @1, @"count": @1, @"strips": @YES}),
                                                   op(@"derive", @{@"orig": rot(2, 1, 1)})]),
             @"move: Sync, its strip with it, then the derive step");
    check([FLMPlanMoveTrack(m, 2, 5, YES, nil).ops[0][@"grouped"] isEqual:@YES], @"move: dropped among a group's tracks it joins (grouped byte)");
    check([FLMPlanMoveTrack(m, 5, 2, YES, nil).ops[0][@"grouped"] isEqual:@NO], @"move: a child dropped outside every group leaves it");
    check(FLMPlanMoveTrack(m, 5, 6, YES, nil).ops[0][@"grouped"] == nil, @"move: within its group: its byte as it is");
    NSArray *block = FLMPlanMoveTrack(m, 4, 1, YES, nil).ops;
    check([block[0] isEqual:op(@"reorder", @{@"from": @4, @"to": @1, @"count": @3, @"strips": @YES})] && block.count == 2,
          @"move: a group track moves with its tracks as one block, its strips with it");
    FLMModel *two = G(12, @[@"G", @"-a", @"-b", @"H", @"-c", @"-d", @"E"]);
    check(FLMPlanMoveTrack(two, 1, 5, YES, nil).error != nil, @"move: a group dropped among another group's tracks: refused");
    check(FLMPlanMoveTrack(two, 1, 6, YES, nil).error == nil && [FLMPlanMoveTrack(two, 1, 6, YES, nil).ops[0] isEqual:op(@"reorder", @{@"from": @1, @"to": @4, @"count": @3, @"strips": @YES})],
          @"move: a group block moved past another group (below it): one reorder");
    check(FLMPlanMoveTrack(m, 2, 20, YES, nil).error != nil && FLMPlanMoveTrack(m, 20, 2, YES, nil).error != nil && FLMPlanMoveTrack(m, 2, 20, NO, nil).error == nil,
          @"move: Sync refuses a move across the end of the strips, Sync off moves");
    checkOps(FLMPlanMoveTrack(m, 3, 3, YES, nil), @[], @"move: onto itself, nothing");
    checkOps(FLMPlanClearSeparators(@[@2, @5]), (@[op(@"mx_separator", @{@"track": @2, @"on": @NO}), op(@"mx_separator", @{@"track": @5, @"on": @NO})]), @"clear separators: each listed strip off");
    check(FLMPlanClearSeparators(@[]).error != nil, @"clear separators: none on the mixer, refused with a hint");
}

static void test_group_set_plan(void) {
    FLMModel *m = G(12, @[@"G", @"-a", @"-b", @"-c", @"D"]);
    FLMMarkBusesInSync(YES);  // Sync mode on for the planner
    NSArray *ops = FLMPlanGroupSet(m, [NSIndexSet indexSetWithIndex:2], NO).ops;
    check([ops[0] isEqual:op(@"reorder", @{@"from": @2, @"to": @4, @"count": @1, @"grouped": @NO, @"strips": @YES})] && [ops.lastObject[@"op"] isEqual:@"derive"] &&
              [ops.lastObject[@"orig"] isEqual:rot(2, 1, 4)],
          @"group set: Ungroup of a middle track moves it below its group's tracks (FL's rule), its strip with it");
    ops = FLMPlanGroupSet(m, [NSIndexSet indexSetWithIndex:4], NO).ops;
    check([ops[0] isEqual:op(@"pl_grouped", @{@"first": @4, @"last": @4, @"on": @NO})], @"group set: Ungroup of the last track: only its byte");
    ops = FLMPlanGroupSet(m, [NSIndexSet indexSetWithIndexesInRange:NSMakeRange(2, 2)], NO).ops;
    check([ops[0] isEqual:op(@"reorder", @{@"from": @3, @"to": @4, @"count": @1, @"grouped": @NO, @"strips": @YES})] &&
              [ops[1] isEqual:op(@"reorder", @{@"from": @2, @"to": @3, @"count": @1, @"grouped": @NO, @"strips": @YES})],
          @"group set: two middle tracks go below the rest in their order (c stays grouped)");
    check([FLMPlanGroupSet(m, [NSIndexSet indexSetWithIndex:5], YES).ops[0] isEqual:op(@"pl_grouped", @{@"first": @5, @"last": @5, @"on": @YES})],
          @"group set: Group with above track sets the byte; the derive step routes it");
    check(FLMPlanGroupSet(m, [NSIndexSet indexSetWithIndex:1], YES).error != nil, @"group set: the first track can't be grouped");
    FLMMarkBusesInSync(NO);
}

static void test_remove_group(void) {
    FLMModel *m = G(12, @[@"A", @"G", @"-b", @"-c", @"D"]);
    checkOps(FLMPlanRemoveBus(m, 3, YES, YES), (@[op(@"pl_grouped", @{@"first": @3, @"last": @4, @"on": @NO}), @{@"op": @"derive"},
                                                op(@"pl_delete", @{@"track": @2}), op(@"mx_delete_strip", @{@"track": @2})]),
             @"ungroup channels: its tracks ungrouped, the derive step (routes, shades, separators), then its track and strip go");
    checkOps(FLMPlanRemoveBus(m, 2, YES, NO), (@[op(@"pl_grouped", @{@"first": @3, @"last": @4, @"on": @NO}), @{@"op": @"derive"}]),
             @"ungroup channels: a group track that stays (clips, effects or still needed)");
    m.mixerDocked = [NSSet setWithObject:@2];
    checkOps(FLMPlanRemoveBus(m, 2, YES, NO), (@[op(@"pl_grouped", @{@"first": @3, @"last": @4, @"on": @NO}), @{@"op": @"derive"},
                                                op(@"mx_dock", @{@"track": @2, @"side": @"middle"})]),
             @"ungroup channels: a group track that stays: its docked strip goes back in order");
    m.mixerDocked = [NSSet set];
    check(FLMDeriveRecolor(FLMChildShade(@7).unsignedIntValue, 7, 9, @"children").unsignedIntValue == FLMChildShade(@9).unsignedIntValue &&
              !FLMDeriveRecolor(5, 7, 9, @"children") && !FLMDeriveRecolor(FLMChildShade(@7).unsignedIntValue, 7, 9, @"off"),
          @"recolor: a group's track in its old shade takes the new one; its own color stays; Group colors off: nothing");
    checkError(FLMPlanRemoveBus(m, 5, YES, YES), @"No channel group here");
    checkError(FLMPlanRemoveBus(m, 2, NO, YES), @"Turn on Sync mode to ungroup channels");
}

static void test_add_track(void) {
    FLMModel *m = G(12, @[@"A", @"G", @"-b", @"-c", @"D"]);
    NSArray *ins = [@[@1, @2, @3, @0] arrayByAddingObjectsFromArray:[rot(1, 1, 1) subarrayWithRange:NSMakeRange(3, 496)]];
    checkOps(FLMPlanAddTrack(m, 3, YES), (@[op(@"pl_insert_above", @{@"track": @4}), op(@"pl_grouped", @{@"first": @4, @"last": @4, @"on": @YES}),
                                         insertAfter(3), op(@"derive", @{@"orig": ins})]),
             @"add sync track below a group's track: a track and its strip at 4, in the group");
    check([FLMPlanAddTrack(m, 2, YES).ops[1][@"on"] isEqual:@YES], @"add sync track below the group track: in the group");
    check([FLMPlanAddTrack(m, 5, YES).ops[1][@"on"] isEqual:@NO] && [FLMPlanAddTrack(m, 1, YES).ops[1][@"on"] isEqual:@NO],
          @"add sync track below a plain track: no group");
    NSArray *past = FLMPlanAddTrack(G(3, @[@"A", @"B", @"C", @"D"]), 4, YES).ops;  // its own mixer track, appended
    check([past containsObject:insertAfter(3)] && [past containsObject:insertAfter(4)] && ![past containsObject:insertAfter(5)],
          @"add sync track past the strips: strips appended up to its own (4 for D, 5 for it)");
    checkError(FLMPlanAddTrack(m, 3, NO), @"Turn on Sync mode to add a track with its mixer track");
}

static void test_sync_clears_names(void) {
    FLMModel *m = M(3, @{}, @{@1: @1, @2: @2}, @[lane(@[@1]), @[@"Bass", @0, @-1, @NO, @[@2]]]);
    m.mixerNames = @{@2: @"Group 2", @3: @"Reverb"};
    checkOps(FLMPlanSync(m), @[op(@"mx_name", @{@"track": @2, @"name": @""})],
             @"sync: a used track's strip shows its track's name: a stored one (a stray \"Group 2\") is cleared; an unused one's stays");
    checkOps(FLMPlanRoute(m), @[], @"route: the same without names (a follow-up never renames)");
}

static void test_preflight(void) {
    check([FLMPreflightError(@"Native actions disabled: …", @"Hooks disabled: …") isEqual:@"Native actions disabled: …"],
          @"preflight: the anchors problem first");
    check([FLMPreflightError(nil, @"Hooks disabled: …") isEqual:@"Hooks disabled: …"], @"preflight: then the hooks problem");
    check(FLMPreflightError(nil, nil) == nil, @"preflight: nil when everything is ready");
}

// ---- FL geometry and event IDs ----

static void test_geometry_to_window(void) {
    NSRect r = FLMGeometryToWindow(NSMakeRect(100, 50, 200, 40), 0.5, NSMakeRect(338, 100, 1174, 803));
    check(NSEqualRects(r, NSMakeRect(388, 858, 100, 20)), [NSString stringWithFormat:@"geometry: FL pixels to window points (%@)",
                                                           NSStringFromRect(r)]);
}

static void test_event_ids(void) {
    check(FLMEventMixer(3, FLMMixerVolume) == 0x70C01FC0 && FLMEventMixer(3, FLMMixerPan) == 0x70C01FC1 &&
              FLMEventMixer(0, FLMMixerStereo) == 0x70001FC2 && FLMEventMixer(125, FLMMixerVolume) == 0x70001FC0 + (125u << 22),
          @"events: mixer volume, pan and stereo separation IDs as FL's midi.py");
    check(FLMEventSlotMix(3, 4) == 0x70C41F01 && FLMEventSlotMix(0, 0) == 0x70001F01 &&
              FLMEventSlotMix(125, 9) == 0x70001F01 + ((125u * 64 + 9) << 16),
          @"events: an effect slot's mix level ID as FL's midi.py (REC_Plug_MixLevel)");
}

// ---- the dev tools' test FL keeps links closed: inert unless both FLMODS_DEV=1 and FLMODS_INSTANCE=dev ----

static void test_keep_links_closed(void) {
    Class ws = NSClassFromString(@"NSWorkspace");
    Method open = class_getInstanceMethod(ws, @selector(openURL:));
    IMP before = method_getImplementation(open);
    unsetenv("FLMODS_DEV");
    unsetenv("FLMODS_INSTANCE");
    BOOL none = FLMDevKeepLinksClosed();
    setenv("FLMODS_DEV", "1", 1);
    BOOL devOnly = FLMDevKeepLinksClosed();
    setenv("FLMODS_DEV", "0", 1);
    setenv("FLMODS_INSTANCE", "dev", 1);
    BOOL instanceOnly = FLMDevKeepLinksClosed();
    check(open && !none && !devOnly && !instanceOnly && method_getImplementation(open) == before,
          @"links: without both FLMODS_DEV=1 and FLMODS_INSTANCE=dev NSWorkspace is left as it is");
    setenv("FLMODS_DEV", "1", 1);
    BOOL both = FLMDevKeepLinksClosed();
    IMP after = method_getImplementation(open);
    // The replacement is called directly, never NSWorkspace's own: a failure must not open a browser.
    BOOL opened = after != before && ((BOOL (*)(id, SEL, NSURL *))after)(nil, @selector(openURL:), [NSURL URLWithString:@"https://example.invalid/"]);
    check(both && after != before && !opened, @"links: with both, NSWorkspace's openURL: drops the link");
    unsetenv("FLMODS_DEV");
    unsetenv("FLMODS_INSTANCE");
}

// ---- Sync's mixer names: which mixer strips show their Playlist track's name ----

static void test_mixer_names(void) {
    // FLMMixerShowsPlaylistName(sync, track, kind (0 Master, 1 insert, 2 "Current"), custom name, last insert)
    check(FLMMixerShowsPlaylistName(YES, 3, 1, NO, 27), @"mixer names: Sync on, unnamed insert 3: Playlist track 3's name");
    check(FLMMixerShowsPlaylistName(YES, 1, 1, NO, 27) && FLMMixerShowsPlaylistName(YES, 27, 1, NO, 27),
          @"mixer names: the first and the last insert too");
    check(!FLMMixerShowsPlaylistName(YES, 3, 1, YES, 27), @"mixer names: a custom name is kept");
    check(!FLMMixerShowsPlaylistName(NO, 3, 1, NO, 27), @"mixer names: Sync off: FL's own name");
    check(!FLMMixerShowsPlaylistName(YES, 0, 0, NO, 27) && !FLMMixerShowsPlaylistName(YES, 501, 2, NO, 27),
          @"mixer names: Master and \"Current\" keep FL's own name");
    check(!FLMMixerShowsPlaylistName(YES, 28, 1, NO, 27) && !FLMMixerShowsPlaylistName(YES, 0, 1, NO, 27) &&
          !FLMMixerShowsPlaylistName(YES, -1, 1, NO, 27) && !FLMMixerShowsPlaylistName(YES, 501, 1, NO, 501),
          @"mixer names: out of range (past the last insert, below 1, past the Playlist's 500 tracks): FL's own name");
    check(!FLMMixerShowsPlaylistName(YES, 3, 2, NO, 27), @"mixer names: a track that isn't an insert keeps FL's own name");
}

static void test_track_strip(void) {
    FLMModel *m = [FLMModel new];
    m.mixerLast = 11;
    m.tracks = @[];
    FLMModelDerive(m);
    check(FLMTrackStrip(m, 2, YES) == 2, @"track strip: Sync mode, an empty track 2 shows mixer track 2");
    check(FLMTrackStrip(m, 11, YES) == 11 && FLMTrackStrip(m, 12, YES) == -1 && FLMTrackStrip(m, 0, YES) == -1,
          @"track strip: Sync mode, only inserts that exist");
    check(FLMTrackStrip(m, 2, NO) == -1, @"track strip: outside Sync mode an empty track has none");
}

// Without FL (no anchors) the panel's colors come from the ported theme math, at the Dark theme's Lightness -153 and
// Contrast -8.
static void test_theme_port(void) {
    check(FLMThemeSurface(0x313C45) == 0x202527, @"theme port: the picker well #313C45 is #202527 on Dark");
    check(FLMThemeSurface(0x3F484D) == 0x25292B, @"theme port: the column frame #3F484D is #25292B on Dark");
    check(FLMThemeSurface(0x434C51) == 0x272A2C, @"theme port: a pattern tile #434C51 is #272A2C on Dark");
    check(FLMThemeLine(0x1D262B) == 0x121617, @"theme port: the picker border #1D262B is #121617 on Dark (Tl)");
}

// Group edge cases: a whole group deleted, a group moved past a group, collapsed groups, a strip appended at the end.
static void test_group_edges(void) {
    NSArray *(^ins)(int) = ^NSArray *(int t) { return @[@"+", @(t)]; }, *(^del)(int) = ^NSArray *(int t) { return @[@"-", @(t)]; };
    FLMModel *g = G(10, @[@"A", @"G", @"-b", @"-c", @"D"]);
    checkOps(FLMPlanStrips(g, @[del(2), del(2), del(2)]),
             (@[op(@"mx_delete_strip", @{@"track": @2, @"own": @[], @"senders": @[@3, @4]}),
                op(@"mx_delete_strip", @{@"track": @2, @"own": @[], @"senders": @[@3]}), op(@"mx_delete_strip", @{@"track": @2, @"own": @[]})]),
             @"group edges: a group deleted with its tracks: each strip deleted with the strips of the tracks still to go as its senders");
    [g track:2].expanded = YES;  // FL's byte: its tracks shown
    FLMModel *two = G(10, @[@"A", @"G", @"-b", @"H", @"-c", @"D"]);
    [two track:2].expanded = [two track:4].expanded = YES;
    check(FLMPlanStep(two, 2, 1, NO) == 5 && FLMPlanStep(two, 4, -1, NO) == 2 && FLMPlanStep(two, 1, 1, NO) == 2 && FLMPlanStep(two, 6, -1, NO) == 5,
          @"group edges: a group's step past a neighbouring group is the whole group; a plain track's is one row (into the group)");
    checkOps(FLMPlanMoveTrack(two, 2, FLMPlanStep(two, 2, 1, NO), YES, nil),
             (@[op(@"reorder", @{@"from": @2, @"count": @2, @"to": @4, @"strips": @YES}), op(@"derive", @{@"orig": rot(2, 2, 4)})]),
             @"group edges: Move down of a group next to another group: past it, not refused");
    FLMModel *shut = G(10, @[@"A", @"G", @"-b", @"-c", @"D"]);
    [shut track:2].expanded = NO;
    checkOps(FLMPlanMoveTrack(shut, 1, 2, YES, nil),
             (@[op(@"reorder", @{@"from": @1, @"count": @1, @"to": @4, @"strips": @YES}), op(@"derive", @{@"orig": rot(1, 1, 4)})]),
             @"group edges: a track dropped right under a collapsed group's track lands after its last track, outside the group");
    check(FLMPlanStep(shut, 5, -1, NO) == 2 && FLMPlanStep(g, 5, -1, NO) == 4,
          @"group edges: Move up past a collapsed group lands above it; past an open one, into it as before");
    checkOps(FLMPlanRows(G(3, @[@"A", @"B", @"C", @"D", @"E"]), @[ins(4)]), @[],
             @"group edges: FL appends strip 4 after the last: it is track D's, no track inserted");
    checkOps(FLMPlanRows(G(3, @[@"A", @"B", @"C", @"D", @"E"]), @[ins(3)]), @[op(@"pl_insert_above", @{@"track": @3})],
             @"group edges: an insert inside the strips still gets its empty track");
}

int main(void) {
    @autoreleasepool {
        test_managed_single_instrument();
        test_automation_ignored();
        test_multi();
        test_master();
        test_modes();
        test_follower();
        test_in_sync();
        test_owners();
        test_groups_by_structure();
        test_create_group();
        test_derive_routes_colors();
        test_derive_separators();
        test_move_plans();
        test_group_set_plan();
        test_remove_group();
        test_sync_clears_names();
        test_add_track();
        test_group_edges();
        test_bus_name();
    test_multi_homes();
        test_convert_errors();
        test_convert_shared_effects();
        test_selection_range();
        test_sync_rule();
        test_sync_reaches_in_sync();
        test_strips();
        test_preflight();
        test_watch_mark();
        test_view_names();
        test_log();

        test_geometry_to_window();
        test_event_ids();
        test_mixer_names();
        test_track_strip();
        test_keep_links_closed();
        test_theme_port();
    }
    return failures;
}
