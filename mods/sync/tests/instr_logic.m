// Pure tests of instruments on tracks and track duplicates: where an instrument lands, its color, the recent list, the
// + on a track's header. No FL. Prints PASS/FAIL lines; exit status = number of failures.
#import <Foundation/Foundation.h>
#import "derive.h"
#import "instr_rules.h"
#import "model.h"
#import "plan.h"

static int failures;

static void check(BOOL ok, NSString *what) {
    printf("%s %s\n", ok ? "PASS" : "FAIL", what.UTF8String);
    if (!ok) failures++;
}

// Rows: "-" grouped with the track above, "~" unsync, "=N" plays channel N, "@" an audio track, "#" an instrument
// track, "*" colored 0x123456 (else FL's default color 5).
static FLMModel *M(int mixerLast, NSArray<NSString *> *rows) {
    NSMutableArray *tracks = [NSMutableArray array];
    for (NSString *r in rows) {
        FLMTrack *t = [FLMTrack new];
        t.index = (int)tracks.count + 1;
        NSString *x = r;
        for (;;) {
            unichar c = x.length ? [x characterAtIndex:0] : 0;
            if (c == '-') t.grouped = YES;
            else if (c == '~') t.unsync = YES;
            else if (c == '@') t.mode = 1;
            else if (c == '#') t.mode = 3;
            else if (c == '*') t.color = 0x123456;
            else break;
            x = [x substringFromIndex:1];
        }
        if (!t.color) t.color = 5;
        NSArray *parts = [x componentsSeparatedByString:@"="];
        t.name = parts[0];
        if (parts.count > 1) t.laneChannels = @[@([parts[1] intValue])];
        [tracks addObject:t];
    }
    FLMModel *m = [FLMModel new];
    m.tracks = tracks;
    m.mixerLast = mixerLast;
    FLMMarkBusesInSync(YES);
    FLMMarkBuses(m);
    FLMMarkBusesInSync(NO);
    FLMModelDerive(m);
    return m;
}

static void test_place(void) {
    FLMModel *m = M(50, @[@"A=1", @"", @"@Audio", @"#Inst", @"~U", @"*G", @"-", @"-B=2", @"Named"]);
    NSString *why = nil;
    check(FLMInstrumentPlace(m, 2, YES, &why) == FLMInstrHere, @"place: an empty free track takes it");
    check(FLMInstrumentPlace(m, 9, YES, &why) == FLMInstrHere, @"place: an empty named track takes it");
    check(FLMInstrumentPlace(m, 7, YES, &why) == FLMInstrHere, @"place: an empty track inside a group takes it");
    check(FLMInstrumentPlace(m, 20, YES, &why) == FLMInstrHere, @"place: a row past the model takes it");
    check(FLMInstrumentPlace(m, 1, YES, &why) == FLMInstrBelow, @"place: a track with clips: below");
    check(FLMInstrumentPlace(m, 3, YES, &why) == FLMInstrBelow, @"place: an audio track: below");
    check(FLMInstrumentPlace(m, 4, YES, &why) == FLMInstrBelow, @"place: an instrument track: below");
    check(FLMInstrumentPlace(m, 5, YES, &why) == FLMInstrBelow, @"place: an unsync track: below");
    check(FLMInstrumentPlace(m, 6, YES, &why) == FLMInstrBelow, @"place: a group track: below (its first child)");
    why = nil;
    check(FLMInstrumentPlace(m, 2, NO, &why) == FLMInstrRefused && [why isEqual:@"Turn on Sync mode to add an instrument to a track"],
          @"place: Sync mode off refused");
    NSMutableArray *full = [NSMutableArray array];
    for (int i = 0; i < 500; i++) [full addObject:i == 499 ? @"Last" : @"X=1"];
    why = nil;
    check(FLMInstrumentPlace(M(50, full), 3, YES, &why) == FLMInstrRefused && [why isEqual:@"The Playlist is full"],
          @"place: a new track needed with track 500 named: Add sync track's refusal");
}

static void test_color(void) {
    NSArray<NSNumber *> *pal = FLMInstrumentPalette();
    check(pal.count == 12 && [NSSet setWithArray:pal].count == 12, @"color: twelve different palette colors");
    check(pal[0].unsignedIntValue == 0x4F55C2, @"color: the palette is FL's BGR");
    FLMModel *m = M(50, @[@"", @"*Own"]);
    check(FLMInstrumentColor(m, 2, 5, YES) == nil, @"color: a track's own color is kept");
    check(FLMInstrumentColor(m, 1, 5, NO) == nil, @"color: FL's own colors when the palette is off");
    check([FLMInstrumentColor(m, 1, 5, YES) isEqual:pal[0]], @"color: palette[0] in an uncolored project");
    m.tracks[1].color = pal[0].unsignedIntValue;
    FLMTrack *t = [FLMTrack new];
    t.index = 3;
    t.color = pal[1].unsignedIntValue;
    m.tracks = [m.tracks arrayByAddingObject:t];
    check([FLMInstrumentColor(m, 1, 5, YES) isEqual:pal[2]], @"color: the color fewest tracks use, in palette order");
    NSMutableArray *rows = [NSMutableArray arrayWithObject:@""];
    for (int i = 0; i < 12; i++) [rows addObject:@"X"];
    FLMModel *all = M(50, rows);
    for (int i = 0; i < 12; i++) all.tracks[(NSUInteger)i + 1].color = pal[(NSUInteger)i].unsignedIntValue;
    check([FLMInstrumentColor(all, 1, 5, YES) isEqual:pal[0]], @"color: every color used once: palette[0] again");
    FLMModel *g = M(50, @[@"*G", @"-", @"-B=2"]);
    check([FLMInstrumentColor(g, 2, 5, YES) isEqual:FLMChildShade(@0x123456)], @"color: in a group, the group's child shade");
}

static void test_recent(void) {
    check([FLMRecentPush(@[@"a", @"b"], @"b", 8) isEqual:(@[@"b", @"a"])], @"recent: a used entry moves to the front");
    check([FLMRecentPush(@[@"a", @"b", @"c"], @"d", 3) isEqual:(@[@"d", @"a", @"b"])], @"recent: cut at the limit");
    check(FLMRecentPush(@[@"a"], @"d", 0).count == 0, @"recent: a limit of 0 keeps none");
    check([FLMInstrumentTitle(@"/x/Plugin database/Generators/3x Osc.fst") isEqual:@"3x Osc"], @"recent: the title is the file's name");
}

static void test_plus(void) {
    NSRect header = NSMakeRect(0, 100, 200, 60), line = NSMakeRect(20, 104, 150, 14);
    check(NSEqualRects(FLMHeaderPlusRect(header, 10, line), NSMakeRect(175, 145, 12, 12)), @"plus: top right, left of FL's strip");
    check(NSIsEmptyRect(FLMHeaderPlusRect(header, 10, NSZeroRect)), @"plus: none on a one-line header");
    check(NSIsEmptyRect(FLMHeaderPlusRect(header, 10, NSMakeRect(20, 134, 150, 14))), @"plus: none when it would reach the knob line");
    check(NSIsEmptyRect(FLMHeaderPlusRect(NSMakeRect(0, 100, 69, 60), 10, line)), @"plus: none on a header under 60 pt");
}

static void test_duplicate(void) {
    // 1 A, 2 G (group: 3, 4, 5), 6 B, 7 empty
    FLMModel *m = M(50, @[@"A=1", @"*G", @"-C=2", @"-D=3", @"-E=4", @"B=5"]);
    check(NSEqualRanges(FLMDuplicateSource(m, 1), NSMakeRange(1, 1)), @"duplicate: a track alone");
    check(NSEqualRanges(FLMDuplicateSource(m, 2), NSMakeRange(2, 4)), @"duplicate: a group track with its tracks");
    check(FLMCloneRow(m, 1) == 2 - 0 && FLMCloneRow(m, 6) == 7, @"clone row: right below a top-level track");
    check(FLMCloneRow(m, 3) == 6 && FLMCloneRow(m, 4) == 6, @"clone row: a group's track: after the group's last track");
    check(FLMCloneRow(m, 5) == 6, @"clone row: the group's last track: right below it");
    check(FLMDuplicateError(m, 1, YES) == nil, @"duplicate: allowed");
    check([FLMDuplicateError(m, 1, NO) isEqual:@"Turn on Sync mode to duplicate a track"], @"duplicate: Sync mode off refused");
    NSMutableArray *rows = [NSMutableArray array];
    for (int i = 0; i < 500; i++) [rows addObject:@"X=1"];
    check([FLMDuplicateError(M(50, rows), 1, YES) isEqual:@"The Playlist is full"], @"duplicate: no room for the copy");
    check([FLMDuplicateError(M(500, @[@"A=1"]), 1, YES) isEqual:@"The mixer is full"], @"duplicate: no strip left");
    check([FLMDuplicateError(M(50, @[@"@Audio"]), 1, YES) hasPrefix:@"An audio track can't be duplicated yet"], @"duplicate: an audio track refused");
    check([FLMDuplicateError(M(50, @[@"*G", @"-@Audio", @"-B=2"]), 1, YES) hasPrefix:@"An audio track can't be duplicated yet"],
          @"duplicate: a group with an audio track refused");
    NSArray *lanes = @[@[], @[@[@0, @96, @1]], @[], @[@[@96, @96, @2]], @[], @[], @[]];
    NSDictionary *sig = FLMTrackSignature(m, 3, lanes);
    check(FLMTrackResolve(m, sig, lanes, 3) == 3 && FLMTrackResolve(m, sig, lanes, 0) == 3, @"resolve: the row itself");
    FLMModel *shifted = M(50, @[@"New", @"A=1", @"*G", @"-C=2", @"-D=3", @"-E=4", @"B=5"]);
    NSArray *lanes2 = @[@[], @[], @[@[@0, @96, @1]], @[], @[@[@96, @96, @2]], @[], @[], @[]];
    check(FLMTrackResolve(shifted, sig, lanes2, 3) == 4, @"resolve: the same track after a row was inserted above");
    FLMModel *twins = M(50, @[@"T", @"T"]);
    check(FLMTrackResolve(twins, FLMTrackSignature(twins, 1, @[@[], @[], @[]]), @[@[], @[], @[]], 0) == 0, @"resolve: two alike: none");
    check(FLMTrackResolve(twins, FLMTrackSignature(twins, 1, @[@[], @[], @[]]), @[@[], @[], @[]], 2) == 2,
          @"resolve: two alike: the row it was copied from");
    FLMModel *renamed = M(50, @[@"A=1", @"*G", @"-Lead=2", @"-D=3", @"-E=4", @"B=5"]);
    check(FLMTrackResolve(renamed, sig, lanes, 3) == 0, @"resolve: a renamed track: none");
}

int main(void) {
    @autoreleasepool {
        test_duplicate();
        test_place();
        test_color();
        test_recent();
        test_plus();
    }
    printf("instr logic: %d failed\n", failures);
    return failures;
}
