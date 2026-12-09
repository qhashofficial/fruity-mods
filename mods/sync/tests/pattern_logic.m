// Pure tests of sync patterns: a pattern's one instrument, the switch's refusal, the homes rule with pattern flags, the
// flags a project saved without them gets, the project event's codec and patch, the guard, the icon and the ghost clip.
// No FL. Prints PASS/FAIL lines; exit status = number of failures.
#import <Foundation/Foundation.h>
#import "model.h"
#import "pattern_file.h"
#import "pattern_ghost.h"
#import "pattern_guard.h"
#import "pattern_icons.h"
#import "pattern_sync.h"
#import "plan.h"

static int failures;

static void check(BOOL ok, NSString *what) {
    printf("%s %s\n", ok ? "PASS" : "FAIL", what.UTF8String);
    if (!ok) failures++;
}

// Rows @[name, channels, patterns, mode, link]; channel N plays on mixer track N.
static FLMModel *M(NSArray<NSArray *> *rows) {
    NSMutableArray *tracks = [NSMutableArray array];
    for (NSArray *r in rows) {
        FLMTrack *t = [FLMTrack new];
        t.index = (int)tracks.count + 1;
        t.name = r[0];
        t.laneChannels = r[1];
        t.lanePatterns = r[2];
        t.mode = [r[3] intValue];
        t.linkChannel = [r[4] intValue];
        [tracks addObject:t];
    }
    FLMModel *m = [FLMModel new];
    m.tracks = tracks;
    m.mixerLast = 50;
    FLMModelDerive(m);
    return m;
}

static void test_instrument(void) {
    NSDictionary *ty = @{@1: @0, @2: @0, @43: @5};
    check(FLMPatternInstrumentOf([NSSet setWithArray:@[@1]], ty, -1) == 1, @"instrument: the one channel with notes");
    check(FLMPatternInstrumentOf([NSSet setWithArray:@[@1, @43]], ty, -1) == 1, @"instrument: automation doesn't count");
    check(FLMPatternInstrumentOf([NSSet setWithArray:@[@1, @2]], ty, 1) == -2, @"instrument: several");
    check(FLMPatternInstrumentOf([NSSet set], ty, 2) == 2, @"instrument: an empty pattern, FL's link");
    check(FLMPatternInstrumentOf([NSSet set], ty, -1) == -1, @"instrument: none yet");
    check(!FLMSyncToggleError(YES, 1, 1) && !FLMSyncToggleError(NO, -1, 0) && !FLMSyncToggleError(NO, -2, 3), @"toggle: allowed");
    check([FLMSyncToggleError(YES, -1, 0) isEqual:@"This pattern has no instrument yet: add a note first"], @"toggle: an empty pattern refused");
    check([FLMSyncToggleError(YES, -2, 3) isEqual:@"Sync mode needs a pattern with one instrument (this one has 3)"], @"toggle: a kit refused");
}

static void test_homes(void) {
    // 1 plays pattern 10 (channel 1), 2 plays 11 (channel 2) and 12 (channel 3), 3 an instrument track of channel 4
    FLMModel *m = M(@[@[@"A", @[@1], @[@10], @0, @-1], @[@"B", @[@2, @3], @[@11, @12], @0, @-1], @[@"C", @[@4], @[@13], @3, @4]]);
    check([FLMChannelHomes(m)[@1] isEqual:@1] && !FLMChannelHomes(m)[@2], @"homes without flags: a lane of one instrument, as before");
    m.patternFlags = YES;
    m.syncPatterns = [NSIndexSet indexSetWithIndex:12];
    m.patternInstrument = @{@10: @1, @11: @2, @12: @3, @13: @4};
    [m track:2].syncInstruments = @[@3];
    NSDictionary *h = FLMChannelHomes(m);
    check([h[@3] isEqual:@2] && !h[@1] && !h[@2], @"homes with flags: only a sync pattern's instrument");
    check([h[@4] isEqual:@3], @"homes with flags: an instrument track's link, flag or not");
    m.syncPatterns = [NSIndexSet indexSet];
    [m track:2].syncInstruments = @[];
    check(FLMChannelHomes(m).count == 1 && FLMInSync(m) == ([m.channelMixer[@4] intValue] == 3), @"homes: no flag, nothing placed but links");
    check([FLMSyncLegacyPatterns(m) isEqual:[NSIndexSet indexSetWithIndex:10]], @"old project: the patterns the current rule routed get the flag");
}

static NSData *project(NSArray<NSData *> *events) {
    NSMutableData *body = [NSMutableData data];
    for (NSData *e in events) [body appendData:e];
    NSMutableData *d = [NSMutableData dataWithBytes:"FLhd\x06\x00\x00\x00\x00\x00\x01\x00\x60\x00" length:14];
    uint32_t len = (uint32_t)body.length;
    [d appendBytes:"FLdt" length:4];
    [d appendBytes:&len length:4];
    [d appendData:body];
    return d;
}

static void test_file(void) {
    NSMutableIndexSet *s = [NSMutableIndexSet indexSet];
    [s addIndex:3];
    [s addIndex:998];
    NSData *e = FLMSyncRecordEncode(s);
    const uint8_t *b = e.bytes;
    check(e.length == 13 && b[0] == FLMSyncEventID && b[1] == 11 && !memcmp(b + 2, "FLMO\x01\x02\x00\x03\x00\xe6\x03", 11), @"event: its bytes");
    NSData *plain = project(@[[NSData dataWithBytes:"\x41\x01\x00" length:3], [NSData dataWithBytes:"\xc7\x02\x32\x36" length:4]]);
    NSData *patched = FLMSyncProjectPatch(plain, s);
    check([FLMSyncRecordFind(patched) isEqual:s], @"patch: the flags read back");
    check(patched.length == plain.length + 13 && OSReadLittleInt32(patched.bytes, 18) == plain.length - 22 + 13, @"patch: FLdt's length raised");
    check(!FLMSyncRecordFind(plain), @"find: a project without the event: nil (an old project)");
    NSData *again = FLMSyncProjectPatch(patched, [NSIndexSet indexSetWithIndex:7]);
    check([FLMSyncRecordFind(again) isEqual:[NSIndexSet indexSetWithIndex:7]] && again.length == plain.length + 11, @"patch: a second save replaces the event");
    check(FLMSyncProjectPatch(project(@[]), [NSIndexSet indexSet]).length == 22 + 9, @"patch: no flag on: an event with none");
    NSMutableData *preset = [plain mutableCopy];
    ((uint8_t *)preset.mutableBytes)[8] = 1;
    check(!FLMSyncProjectPatch(preset, s), @"patch: not a project (format 1): nothing");
    NSMutableData *cut = [plain mutableCopy];
    [cut setLength:cut.length - 1];
    check(!FLMSyncProjectPatch(cut, s) && !FLMSyncRecordFind(cut), @"patch: a file whose FLdt length is wrong: nothing");
    NSData *foreign = project(@[[NSData dataWithBytes:"\xfe\x07XLMO\x01\x00\x00" length:9]]);
    check(!FLMSyncRecordFind(foreign), @"find: another program's event with that id: nil");
    NSData *outOfRange = project(@[[NSData dataWithBytes:"\xfe\x09" "FLMO\x01\x01\x00\xe8\x03" length:11]]);
    check(!FLMSyncRecordFind(outOfRange), @"find: a pattern number past 999: nil");
}

static void test_icon(void) {
    FLMPaintRect r[14];
    int n = FLMSyncIconRects((FLMPaintRect){0, 0, 20, 20}, r);
    BOOL inside = YES;
    for (int k = 0; k < n; k++) inside = inside && r[k].l >= 0 && r[k].t >= 0 && r[k].r <= 20 && r[k].b <= 20 && r[k].l < r[k].r && r[k].t < r[k].b;
    check(n == 8 && inside, @"icon: eight rectangles inside its box");
    check(r[0].b <= r[1].t && r[0].l < r[1].l && r[0].r < r[1].r, @"icon: the upper arrow above the lower, shifted left");
    check(r[6].r == 18 && r[7].l == 2, @"icon: the upper head's tip at the right, the lower one's at the left");
    check(FLMSyncIconRects((FLMPaintRect){0, 0, 6, 6}, r) == 0, @"icon: none in a box under 7 pixels");
}

static void test_guard(void) {
    check([FLMSyncGuardText isEqual:@"This pattern is in sync mode, so it can't take another instrument. Turn sync mode off or add a new pattern."],
          @"guard: the refusal's text");
    check(FLMSyncGuardRefuses(YES, 3, 4, 0), @"guard: another instrument refused");
    check(!FLMSyncGuardRefuses(YES, 3, 3, 0) && !FLMSyncGuardRefuses(NO, 3, 4, 0), @"guard: its own instrument, or the flag off");
    check(!FLMSyncGuardRefuses(YES, -1, 4, 0), @"guard: the first instrument of an empty pattern");
    check(!FLMSyncGuardRefuses(YES, 3, 43, 5), @"guard: automation is no instrument");
}

static void test_ghost(void) {
    FLMGhost g = FLMGhostAt(7, 250.9, 96);
    check(g.track == 7 && g.tick == 192 && g.length == 96, @"ghost: one beat at the beat under the mouse");
    check(FLMGhostWheel(g, 3, 96).length == 384 && FLMGhostWheel(g, -5, 96).length == 96, @"ghost: the wheel adds beats, never below one");
    check(FLMGhostAt(1, -4, 96).tick == 0, @"ghost: not before the song's start");
}

int main(void) {
    @autoreleasepool {
        test_ghost();
        test_guard();
        test_icon();
        test_instrument();
        test_homes();
        test_file();
    }
    printf("pattern logic: %d failed\n", failures);
    return failures;
}
