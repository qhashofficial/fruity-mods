// Sync patterns: the flag and its switch (pattern_sync.h).
#import "pattern_sync.h"
#import "anchors.h"
#import "commands.h"
#import "fl_mixer.h"
#import "fl_native.h"
#import "fl_playlist.h"
#import "fl_undo.h"
#import "instr_rules.h"
#import "log.h"
#import "menu.h"  // FLMHint
#import "model.h"
#import "plan.h"
#import "settings.h"

static uint8_t *record(int pattern, NSInteger *byte) {
    uint8_t *info = FLMAnchor(@"sync_pattern_info");
    NSInteger stride = FLMAnchorField(@"pattern_stride"), off = FLMAnchorField(@"sync_pattern_byte");
    if (byte) *byte = off;
    return info && stride > 0 && off >= 0 && pattern >= 1 && pattern <= 999 ? info + pattern * stride : NULL;
}

BOOL FLMPatternSyncReady(void) { return record(1, NULL) != NULL; }

BOOL FLMPatternSync(int pattern) {
    NSInteger off;
    uint8_t *r = record(pattern, &off);
    return r && r[off] == 1;
}

NSString *const FLMPatternFlagsChanged = @"FLMPatternFlagsChanged";

BOOL FLMPatternSetSyncRaw(int pattern, BOOL on) {
    static BOOL posted;
    NSInteger off;
    uint8_t *r = record(pattern, &off);
    if (!r || r[off] == (on ? 1 : 0)) return r != NULL;
    r[off] = on ? 1 : 0;
    if (!posted) {  // one notice per run-loop turn, after the caller is done (it may be inside FL's paint)
        posted = YES;
        dispatch_async(dispatch_get_main_queue(), ^{
            posted = NO;
            [NSNotificationCenter.defaultCenter postNotificationName:FLMPatternFlagsChanged object:nil];
        });
    }
    return YES;
}

NSIndexSet *FLMSyncPatterns(void) {
    NSMutableIndexSet *on = [NSMutableIndexSet indexSet];
    for (int p = 1; FLMPatternSyncReady() && p <= 999; p++)
        if (FLMPatternSync(p)) [on addIndex:(NSUInteger)p];
    return on;
}

int FLMPatternLink(int pattern) {
    uint8_t *r = record(pattern, NULL);
    NSInteger link = FLMAnchorField(@"sync_pattern_link");
    return r && link >= 0 ? *(int32_t *)(r + link) : -1;
}

int FLMPatternInstrumentOf(NSSet<NSNumber *> *noteChannels, NSDictionary<NSNumber *, NSNumber *> *channelType, int link) {
    int one = -1;
    for (NSNumber *c in noteChannels) {
        if ([channelType[c] intValue] == 5) continue;  // an automation clip's channel plays no notes
        if (one >= 0 && one != c.intValue) return -2;
        one = c.intValue;
    }
    return one >= 0 ? one : link;
}

NSString *FLMSyncToggleError(BOOL turnOn, int instrument, NSUInteger instruments) {
    // nothing would follow
    if (turnOn && instrument == -1) return @"This pattern has no instrument yet: add a note first";
    return turnOn && instrument == -2
               ? [NSString stringWithFormat:@"Sync mode needs a pattern with one instrument (this one has %lu)", (unsigned long)instruments]
               : nil;
}

// The channels of a pattern's notes, and its instrument by the rule above.
static int instrumentOf(int pattern, NSUInteger *count) {
    NSSet *channels = [NSSet set];
    for (NSDictionary *p in FLMPatternList() ?: @[])
        if ([p[@"i"] intValue] == pattern) channels = [NSSet setWithArray:p[@"channels"]];
    NSMutableDictionary *types = [NSMutableDictionary dictionary];
    NSUInteger n = 0;
    for (NSNumber *c in channels) {
        types[c] = @(FLMChannelType(c.intValue));
        n += [types[c] intValue] != 5;
    }
    if (count) *count = n;
    return FLMPatternInstrumentOf(channels, types, FLMPatternLink(pattern));
}

NSArray<NSDictionary *> *FLMSyncLooksFor(FLMModel *m, int track, int instrument) {
    FLMTrack *t = [m track:track];
    if (!t || instrument < 0) return @[];
    uint32_t plain = FLMPlaylistDefaultColor();
    BOOL palette = ![FLMSettings.shared.all[@"sync.instrument_colors"] isEqual:@"fl"];
    NSNumber *color = t.color == plain ? FLMInstrumentColor(m, track, plain, palette) : nil;
    NSString *name = t.name.length ? nil : FLMNativeChannelInfo(instrument)[@"name"];
    NSMutableDictionary *pl = [NSMutableDictionary dictionaryWithDictionary:@{@"op": @"pl_name", @"track": @(track)}];
    if (name.length) pl[@"name"] = name;
    if (color) pl[@"color"] = color;
    int strip = FLMOwnStrip(m, track);
    if (pl.count == 2) return @[];
    return color && strip >= 1 ? @[pl, @{@"op": @"mx_name", @"track": @(strip), @"color": color}] : @[pl];
}

// Toggle on: the looks above for the track its instrument plays on now; the pattern takes that track's color when it
// has none of its own (FL's Patterns area in the step's entry undoes it).
static NSArray *takeLooks(FLMModel *m, int pattern, int instrument) {
    NSNumber *home = instrument >= 0 ? FLMChannelHomes(m)[@(instrument)] : nil;
    FLMTrack *t = home ? [m track:home.intValue] : nil;
    if (!t) return @[];
    NSArray<NSDictionary *> *ops = FLMSyncLooksFor(m, t.index, instrument);
    NSNumber *color = ops.firstObject[@"color"];
    NSInteger colored = FLMAnchorField(@"sync_pattern_colored");
    void (*setColor)(uint32_t, uint32_t) = FLMAnchor(@"sync_pattern_set_color");
    uint8_t *r = record(pattern, NULL);
    if (r && colored >= 0 && !r[colored] && setColor) setColor((uint32_t)pattern, color ? color.unsignedIntValue : t.color);
    return ops;
}

void FLMSyncPatternsDemote(FLMModel *model) {
    if (![FLMSettings.shared.all[@"sync.pattern_guard"] boolValue]) return;
    [model.mixedSyncPatterns enumerateIndexesUsingBlock:^(NSUInteger p, BOOL *stop) {
        if (!FLMPatternSync((int)p)) return;
        FLMPatternSetSyncRaw((int)p, NO);
        FLMHint([NSString stringWithFormat:@"Sync mode turned off for %@: it holds several instruments",
                                           FLMNativePatternName((int)p) ?: [NSString stringWithFormat:@"pattern %lu", (unsigned long)p]]);
    }];
}

void FLMSyncPatternToggle(int pattern, FLMDone done) {
    void (^refuse)(NSString *) = ^(NSString *why) {
        FLMHint(why);
        if (done) done(why);
    };
    if (!FLMPatternSyncReady() || pattern < 1 || pattern > 999) return refuse(@"Sync patterns aren't available in this FL");
    if (![FLMSettings.shared.all[@"ableton_mode"] boolValue]) return refuse(@"Turn on Sync mode to use sync patterns");
    if (FLMUndoBusy()) return refuse(@"Fruity Mods is still busy with the previous action");
    int *recording = FLMAnchor(@"recording_count");
    if (recording && *recording) return refuse(@"Not while recording");
    BOOL on = !FLMPatternSync(pattern);
    NSUInteger count = 0;
    int instrument = instrumentOf(pattern, &count);
    NSString *why = FLMSyncToggleError(on, instrument, count);
    if (why) return refuse(why);
    NSString *name = FLMNativePatternName(pattern) ?: [NSString stringWithFormat:@"Pattern %d", pattern];
    // the Playlist and FL's Patterns area (bit 11)
    if (!FLMUndoBegin(on ? @"Sync pattern on" : @"Sync pattern off", FLMUndoAreaPlaylist | (1ull << 11)))
        return refuse(@"FL's undo history is not available: nothing changed");
    FLMPatternSetSyncRaw(pattern, on);
    FLMModel *m = on ? FLMModelRead() : nil;  // on: its instrument to its track's strip now, in this step
    NSMutableArray *ops = [NSMutableArray arrayWithArray:m ? FLMPlanRoute(m).ops : @[]];
    if (m) [ops addObjectsFromArray:takeLooks(m, pattern, instrument)];
    FLMOpsSetBase(m ?: [FLMModel new]);
    FLMOpsRun(ops, ^(NSString *e) {
        FLMUndoEnd();
        FLMLog(@"sync pattern %d %@%@", pattern, on ? @"on" : @"off", e ? [@": " stringByAppendingString:e] : @"");
        FLMHint([NSString stringWithFormat:@"Sync mode %@ for %@", on ? @"on" : @"off", name]);
        if (done) done(e);
    });
}

static int currentPattern(void) {
    int *current = FLMAnchor(@"sync_pattern_current");
    return current ? *current : 0;
}

BOOL FLMPatternSyncCurrent(void) { return FLMPatternSync(currentPattern()); }

void FLMPatternSyncStart(void) {  // its Mods menu item sits under Sync mode (sync_main.m)
    FLMCommandRegister(@"sync_pattern", @"Sync mode for the current pattern", ^(int track) { FLMSyncPatternToggle(currentPattern(), nil); });
}
