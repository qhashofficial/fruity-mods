// Pure tests of Sync's unsync tracks: the pairs (sync tracks take strips in Playlist order) and every planner that maps
// tracks to strips. No FL. Prints PASS/FAIL lines; exit status = number of failures.
#import <Foundation/Foundation.h>
#import "derive.h"
#import "model.h"
#import "plan.h"
#import "unsync.h"

static int failures;

static void check(BOOL ok, NSString *what) {
    printf("%s %s\n", ok ? "PASS" : "FAIL", what.UTF8String);
    if (!ok) failures++;
}

static void checkOps(FLMPlan *plan, NSArray *expected, NSString *what) {
    BOOL ok = !plan.error && [plan.ops isEqual:expected];
    check(ok, what);
    if (!ok) printf("  got error %s, ops %s\n", plan.error.UTF8String ?: "nil", plan.ops.description.UTF8String);
}

static NSDictionary *op(NSString *name, NSDictionary *args) {
    NSMutableDictionary *d = [args mutableCopy];
    d[@"op"] = name;
    return d;
}

// Rows by name: "-" grouped with the track above, "~" unsync, "=N" plays channel N; names starting with G are colored
// 7. Channel N plays on mixer track N.
static FLMModel *U(int mixerLast, NSArray<NSString *> *rows) {
    NSMutableArray *tracks = [NSMutableArray array];
    NSMutableDictionary *mixers = [NSMutableDictionary dictionary];
    for (NSString *r in rows) {
        FLMTrack *t = [FLMTrack new];
        t.index = (int)tracks.count + 1;
        NSString *x = r;
        t.grouped = [x hasPrefix:@"-"];
        if (t.grouped) x = [x substringFromIndex:1];
        t.unsync = [x hasPrefix:@"~"];
        if (t.unsync) x = [x substringFromIndex:1];
        NSArray *parts = [x componentsSeparatedByString:@"="];
        t.name = parts[0];
        t.color = [t.name hasPrefix:@"G"] ? 7 : 1;
        if (parts.count > 1) {
            t.laneChannels = @[@([parts[1] intValue])];
            mixers[@([parts[1] intValue])] = @([parts[1] intValue]);
        }
        [tracks addObject:t];
    }
    FLMModel *m = [FLMModel new];
    m.tracks = tracks;
    m.channelMixer = mixers;
    m.mixerLast = mixerLast;
    FLMMarkBusesInSync(YES);
    FLMMarkBuses(m);
    FLMMarkBusesInSync(NO);
    FLMModelDerive(m);
    return m;
}

static NSArray *shifted(int at) {  // plan.m's rows after an insert at `at`
    NSMutableArray *o = [NSMutableArray array];
    for (int i = 1; i <= 500; i++) [o addObject:@(i < at ? i : i == at ? 0 : i - 1)];
    return o;
}

static void test_pairs(void) {
    FLMModel *m = U(4, @[@"A", @"~u", @"B", @"C", @"~v"]);
    check(FLMSyncRank(m, 1) == 1 && FLMSyncRank(m, 2) == -1 && FLMSyncRank(m, 3) == 2 && FLMSyncRank(m, 4) == 3 && FLMSyncRank(m, 6) == 4 &&
              FLMSyncRank(m, 7) == 5,
          @"pairs: sync tracks take strips 1, 2, 3 … in Playlist order, unsync ones none, past the model too");
    check(FLMOwnStrip(m, 6) == 4 && FLMOwnStrip(m, 7) == -1 && FLMOwnStrip(m, 2) == -1, @"pairs: an own strip only where the insert exists");
    check(FLMStripTrack(m, 1) == 1 && FLMStripTrack(m, 2) == 3 && FLMStripTrack(m, 3) == 4 && FLMStripTrack(m, 4) == 6 && FLMStripTrack(m, 5) == 0,
          @"pairs: the track of each strip skips the unsync ones");
    check(FLMTrackStrip(m, 3, YES) == 2 && FLMTrackStrip(m, 2, YES) == -1, @"pairs: Sync's strip of a track is its own strip");
    FLMModel *plain = U(4, @[@"A", @"B", @"C"]);
    check(FLMOwnStrip(plain, 3) == 3 && FLMStripTrack(plain, 4) == 4, @"pairs: without unsync tracks track N is strip N, as before");
    check(FLMUnsyncMarked(@{@"mode": @0, @"b8": @0}) && !FLMUnsyncMarked(@{@"mode": @0, @"b8": @-1}) &&
              !FLMUnsyncMarked(@{@"mode": @1, @"b8": @0}),
          @"mark: a free track linked to the Master (FL's own default is -1; an audio track's link is its own)");
}

static void test_add(void) {
    FLMModel *m = U(10, @[@"A", @"G", @"-b", @"-~c", @"D"]);
    checkOps(FLMPlanAddUnsyncTrack(m, 2, YES), (@[op(@"pl_insert_above", @{@"track": @3}), op(@"pl_grouped", @{@"first": @3, @"last": @3, @"on": @YES}),
                                                 op(@"pl_unsync", @{@"track": @3, @"on": @YES}), op(@"derive", @{@"orig": shifted(3)})]),
             @"add unsync track below a group track: in the group, no strip");
    checkOps(FLMPlanAddUnsyncTrack(m, 5, YES), (@[op(@"pl_insert_above", @{@"track": @6}), op(@"pl_grouped", @{@"first": @6, @"last": @6, @"on": @NO}),
                                                 op(@"pl_unsync", @{@"track": @6, @"on": @YES}), op(@"derive", @{@"orig": shifted(6)})]),
             @"add unsync track below a plain track: outside groups, no strip");
    checkOps(FLMPlanAddTrack(m, 4, YES), (@[op(@"pl_insert_above", @{@"track": @5}), op(@"pl_grouped", @{@"first": @5, @"last": @5, @"on": @YES}),
                                           op(@"mx_insert_after", @{@"track": @3}), op(@"derive", @{@"orig": shifted(5)})]),
             @"add sync track below an unsync one: its strip right after the strips above it (3), not after 4");
    check([FLMPlanAddUnsyncTrack(m, 2, NO).error isEqual:@"Turn on Sync mode to add an unsync track"], @"add unsync track: Sync mode only");
}

static void test_set(void) {
    FLMModel *m = U(10, @[@"A=1", @"~u", @"B=3", @"G", @"-c"]);
    checkOps(FLMPlanSetUnsync(m, 3, YES, YES), (@[op(@"pl_unsync", @{@"track": @3, @"on": @YES}),
                                                 op(@"mx_delete_strip", @{@"track": @2, @"own": @[@3]}), op(@"derive", @{})]),
             @"make unsync: the mark, its strip (2: the unsync track above has none) deleted with its own instrument");
    checkOps(FLMPlanSetUnsync(m, 2, NO, YES), (@[op(@"pl_unsync", @{@"track": @2, @"on": @NO}), op(@"mx_insert_after", @{@"track": @1}),
                                                op(@"derive", @{})]),
             @"make sync: the mark off and a strip at its place (2), the tracks below keep theirs");
    checkOps(FLMPlanSetUnsync(m, 2, YES, YES), @[], @"make unsync on an unsync track: nothing");
    check([FLMPlanSetUnsync(m, 4, YES, YES).error isEqual:@"A group track keeps its mixer track: ungroup channels first"],
          @"make unsync: a group track is refused");
    FLMModel *audio = U(10, @[@"A", @"B"]);
    [audio track:2].mode = 1;
    check([FLMPlanSetUnsync(audio, 2, YES, YES).error hasPrefix:@"Only a free track can be unsync"], @"make unsync: an audio track is refused");
    FLMModel *far = U(3, @[@"A", @"B", @"C", @"D", @"~e"]);
    checkOps(FLMPlanSetUnsync(far, 5, NO, YES), (@[op(@"pl_unsync", @{@"track": @5, @"on": @NO}), op(@"derive", @{})]),
             @"make sync past the strips: no strip, as any track there");
}

static void test_follow(void) {
    NSArray *(^ins)(int) = ^NSArray *(int t) { return @[@"+", @(t)]; }, *(^del)(int) = ^NSArray *(int t) { return @[@"-", @(t)]; };
    FLMModel *m = U(10, @[@"A=1", @"~u=7", @"B=2", @"C=4"]);
    checkOps(FLMPlanStrips(m, @[del(2)]), @[], @"strips: FL deleted an unsync track: no strip goes");
    checkOps(FLMPlanStrips(m, @[del(3)]), @[op(@"mx_delete_strip", @{@"track": @2, @"own": @[@2]})],
             @"strips: FL deleted the sync track below an unsync one: its strip (2) goes");
    checkOps(FLMPlanStrips(m, @[ins(3)]), @[op(@"mx_insert_after", @{@"track": @1})], @"strips: FL inserted a track under an unsync one: a strip at 2");
    checkOps(FLMPlanRows(m, @[ins(2)]), @[op(@"pl_insert_above", @{@"track": @3})],
             @"rows: FL inserted strip 2: an empty track right above the track of strip 2 (row 3, under the unsync track)");
    FLMModel *e = U(10, @[@"A=1", @"~u=7", @"", @"C=4"]);
    checkOps(FLMPlanRows(e, @[del(2)]), @[op(@"pl_delete", @{@"track": @3})], @"rows: FL deleted strip 2: its empty track (row 3) goes");
    check([FLMPlanRows(m, @[del(2)]).error hasPrefix:@"track 3 isn't empty"], @"rows: FL's delete of strip 2 whose track has clips is refused");
    FLMModel *now = U(10, @[@"A=1", @"u=7", @"B=2"]);
    checkOps(FLMPlanUnsyncKept(m, now, @[]), @[op(@"pl_unsync", @{@"track": @2, @"on": @YES})],
             @"kept: FL's Unassign took a free unsync track's mark: it comes back");
    [now track:2].mode = 1;
    checkOps(FLMPlanUnsyncKept(m, now, @[]), @[op(@"mx_insert_after", @{@"track": @1})],
             @"kept: an unsync track FL made an audio track gets a strip at its place, the others keep theirs");
}

static void test_moves(void) {
    FLMModel *m = U(10, @[@"A", @"~u", @"B", @"C"]);
    NSDictionary *r = FLMPlanMoveTrack(m, 1, 2, YES, nil).ops[0];
    check([r[@"strips"] isEqual:@NO], @"move: a sync track past an unsync one keeps its strip (nothing to trade)");
    r = FLMPlanMoveTrack(m, 4, 1, YES, nil).ops[0];
    check([r[@"strips"] isEqual:@YES] && [r[@"strip_from"] isEqual:@3] && [r[@"strip_to"] isEqual:@1] && [r[@"strip_count"] isEqual:@1],
          @"move: C (strip 3) to the top: its strip 3 to 1, not row 4 to 1");
    r = FLMPlanMoveTrack(m, 2, 4, YES, nil).ops[0];
    check([r[@"strips"] isEqual:@NO], @"move: an unsync track moves no strip");
    FLMModel *end = U(2, @[@"A", @"~u", @"B", @"C"]);
    check(!FLMPlanMoveTrack(end, 2, 4, YES, nil).error, @"move: an unsync track crosses the end of the strips");
    check([FLMPlanMoveTrack(end, 4, 1, YES, nil).error isEqual:@"Move it above the first track without a mixer track"],
          @"move: a sync track without a strip into the strips is refused, as before");
    FLMModel *g = U(10, @[@"A", @"~u", @"G", @"-b", @"-~c", @"D"]);
    r = FLMPlanMoveTrack(g, 3, 1, YES, nil).ops[0];
    check([r[@"count"] isEqual:@3] && [r[@"strip_from"] isEqual:@2] && [r[@"strip_count"] isEqual:@2] && [r[@"strip_to"] isEqual:@1],
          @"move: a group with an unsync child moves its two strips (2-3) to 1");
}

static void test_groups(void) {
    FLMModel *m = U(10, @[@"A", @"~u", @"G", @"-b", @"-~c", @"-d", @"E"]);
    check([m track:3].kind == FLMKindBus && [m track:3].mixer == 2, @"groups: the group track's strip is its own strip (2)");
    check(FLMGroupStrip(m, 4) == 2 && FLMGroupStrip(m, 5) == 0 && FLMGroupStrip(m, 6) == 2,
          @"groups: its sync tracks send into it, its unsync one has no strip to send");
    NSIndexSet *seps = FLMGroupSeparators(m);
    check([seps containsIndex:2] && [seps containsIndex:5] && seps.count == 2, @"groups: separators before strip 2 and after its last sync track's (4)");
    FLMModel *after = U(10, @[@"A", @"~u", @"G", @"-b", @"-~c", @"-d", @"-~n", @"E"]);
    NSArray *ops = FLMDeriveGroups(m, after, shifted(7), @{@"group_colors": @"children", @"group_separators": @NO, @"_default_track_color": @1});
    BOOL routes = NO;
    for (NSDictionary *o in ops) routes = routes || [o[@"op"] hasPrefix:@"bus_"];
    BOOL colored = [ops containsObject:op(@"pl_name", @{@"track": @7, @"color": FLMChildShade(@7)})];
    BOOL strip = NO;
    for (NSDictionary *o in ops) strip = strip || [o[@"op"] isEqual:@"mx_name"];
    check(!routes && colored && !strip, @"derive: an unsync track joining a group takes its shade on the Playlist only, no route");
    FLMModel *made = U(10, @[@"A", @"~u", @"G", @"-b", @"-c", @"-d", @"E"]);
    ops = FLMDeriveGroups(m, made, nil, @{@"group_colors": @"off", @"group_separators": @NO});
    check([ops isEqual:@[op(@"bus_route", @{@"children": @[@4], @"bus": @2})]], @"derive: an unsync child made sync: its new strip (4) into the group");
    NSArray *plan = FLMPlanCreateBus(U(10, @[@"A", @"~u", @"b", @"~c", @"d"]), 3, 5, @{@"ableton_mode": @YES}, @"G").ops;
    check([plan[3] isEqual:op(@"mx_insert_after", @{@"track": @1})] && [plan[4] isEqual:op(@"mx_name", @{@"track": @2, @"color": @(0x653D9C)})],
          @"create channel group under an unsync track: its strip at 2, named and colored there");
}

static void test_sync_rule(void) {
    FLMModel *m = U(10, @[@"A=1", @"~u=7", @"B=5"]);
    checkOps(FLMPlanRoute(m), @[op(@"channel_route", @{@"channel": @5, @"mixer": @2})],
             @"rule: B's instrument to B's strip (2); the unsync track's channel 7 is left where FL routes it");
    m.channelMixer = @{@1: @1, @5: @2, @7: @7};
    check(FLMInSync(m), @"rule: in sync with B on strip 2, whatever channel 7 does");
}

int main(void) {
    @autoreleasepool {
        test_pairs();
        test_add();
        test_set();
        test_follow();
        test_moves();
        test_groups();
        test_sync_rule();
    }
    printf("unsync logic: %d failed\n", failures);
    return failures;
}
