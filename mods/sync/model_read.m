// Sync's model of FL's Playlist and mixer, read through the platform's accessors (model.h).
#import "model.h"
#import "fl_mixer.h"
#import "fl_playlist.h"
#import "fl_undo.h"
#import "plan.h"
#import "settings.h"
#import "fl_native.h"
#import "menu.h"
#import "pattern_sync.h"
#import "unsync.h"

static NSArray *lanesOf(Class cls) {
    NSMutableArray *a = [NSMutableArray arrayWithCapacity:501];
    for (int i = 0; i <= 500; i++) [a addObject:[cls new]];
    return a;
}

static NSArray<NSNumber *> *sorted(NSSet<NSNumber *> *set) { return [set.allObjects sortedArrayUsingSelector:@selector(compare:)]; }

static double gReadMs;  // time spent reading the model, and reads, since the start (dev: model_perf)
static uint64_t gReads;

static FLMModel *readModel(void);

FLMModel *FLMModelRead(void) {
    CFAbsoluteTime t0 = CFAbsoluteTimeGetCurrent();
    FLMModel *m = readModel();
    gReadMs += (CFAbsoluteTimeGetCurrent() - t0) * 1000;
    gReads++;
    return m;
}

FLMModel *FLMModelReadRecent(void) {
    static FLMModel *cached;
    static CFAbsoluteTime at;
    static uint64_t serial, travels, resets, ends;
    static const void *arrangement;
    static int off = -1;
    if (off < 0) off = getenv("FLMODS_MODEL_CACHE") && !strcmp(getenv("FLMODS_MODEL_CACHE"), "0");
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    // A mod step's ops write FL's records after its last entry (grouped bytes, names, unsync marks): the steps closed
    // are part of the key, or a read from inside or right before one passes for its result (a watcher then keeps a
    // stale baseline).
    uint64_t s = FLMUndoNewestSerial(), t = FLMUndoTravelCount(), r = FLMUndoResetCount(), e = FLMUndoEndCount();
    const void *a = FLMPlaylistArrangement();
    if (!off && cached && now - at < 0.1 && s == serial && t == travels && r == resets && e == ends && a == arrangement && !FLMUndoBusy())
        return cached;
    cached = FLMModelRead();
    at = now;
    serial = s;
    travels = t;
    resets = r;
    ends = e;
    arrangement = a;
    return cached;
}

NSDictionary *FLMModelPerf(void) { return @{@"reads": @(gReads), @"ms": @(gReadMs)}; }

// Sync patterns (pattern_sync.h): the flags, the one instrument of every pattern on a track, each track's sync
// instruments. A flagged pattern with neither notes nor a link is FL's reset pattern: its flag goes (FL's Clear and
// Delete reset the record; the byte is the mod's own). A flagged pattern with several instruments is ignored; the
// watcher's pass turns it off.
static void readSyncPatterns(FLMModel *model, NSMutableSet<NSNumber *> *used) {
    if (!FLMPatternSyncReady()) return;
    NSMutableDictionary<NSNumber *, NSSet *> *notes = [NSMutableDictionary dictionary];
    for (NSDictionary *p in FLMPatternList() ?: @[]) notes[p[@"i"]] = [NSSet setWithArray:p[@"channels"]];
    NSMutableSet<NSNumber *> *patterns = [NSMutableSet set];
    for (FLMTrack *t in model.tracks) [patterns addObjectsFromArray:t.lanePatterns];
    NSIndexSet *flags = FLMSyncPatterns();
    [flags enumerateIndexesUsingBlock:^(NSUInteger p, BOOL *stop) { [patterns addObject:@(p)]; }];
    NSMutableDictionary *types = [NSMutableDictionary dictionary], *instrument = [NSMutableDictionary dictionary];
    for (NSNumber *p in patterns)
        for (NSNumber *c in notes[p]) types[c] = types[c] ?: @(FLMChannelType(c.intValue));
    NSMutableIndexSet *on = [NSMutableIndexSet indexSet], *mixed = [NSMutableIndexSet indexSet];
    for (NSNumber *p in patterns) {
        int one = FLMPatternInstrumentOf(notes[p] ?: [NSSet set], types, FLMPatternLink(p.intValue));
        if (one >= 0) instrument[p] = @(one);
        if (![flags containsIndex:p.unsignedIntegerValue]) continue;
        if (!notes[p].count && FLMPatternLink(p.intValue) < 0) FLMPatternSetSyncRaw(p.intValue, NO);
        else if (one == -2) [mixed addIndex:p.unsignedIntegerValue];  // a second instrument came in another way
        else [on addIndex:p.unsignedIntegerValue];
    }
    for (FLMTrack *t in model.tracks) {
        NSMutableSet *mine = [NSMutableSet set];
        for (NSNumber *p in t.lanePatterns)
            if ([on containsIndex:p.unsignedIntegerValue] && instrument[p]) [mine addObject:instrument[p]];
        t.syncInstruments = [mine.allObjects sortedArrayUsingSelector:@selector(compare:)];
        [used unionSet:mine];
    }
    model.patternFlags = YES;
    model.syncPatterns = on;
    model.mixedSyncPatterns = mixed;
    model.patternInstrument = instrument;
}

static FLMModel *readModel(void) {
    NSArray<NSDictionary *> *rows = FLMPlaylistTracks(500);
    NSArray<NSMutableSet *> *channels = lanesOf(NSMutableSet.class), *patterns = lanesOf(NSMutableSet.class);
    NSArray<NSMutableSet *> *clipChannels = lanesOf(NSMutableSet.class);
    int mixerLast = FLMMixerLastInsert();
    if (!rows || mixerLast < 0 || !FLMPlaylistReadLanes(channels, patterns, lanesOf(NSMutableArray.class), clipChannels)) return nil;
    int last = 0;  // the last track that has a name, clips (an empty pattern's too), a mode, a group or the selection
    for (NSDictionary *t in rows) {
        int i = [t[@"index"] intValue];
        if ([t[@"name"] length] || channels[i].count || patterns[i].count || [t[@"mode"] intValue] || [t[@"group_parent"] intValue] > 0 ||
            [t[@"selected"] boolValue] || FLMUnsyncMarked(t))
            last = i;
    }
    NSMutableArray *tracks = [NSMutableArray arrayWithCapacity:(NSUInteger)last];
    NSMutableSet<NSNumber *> *used = [NSMutableSet set];  // channels the model refers to
    for (int i = 1; i <= last; i++) {
        NSDictionary *t = rows[(NSUInteger)i - 1];
        FLMTrack *track = [FLMTrack new];
        track.index = i;
        track.name = t[@"name"];
        track.color = [t[@"color"] unsignedIntValue];
        track.mode = [t[@"mode"] intValue];
        track.linkMixer = track.mode == 1 ? [t[@"b8"] intValue] : -1;
        track.linkChannel = track.mode == 3 ? [t[@"bc"] intValue] : -1;
        track.channelColor = track.linkChannel >= 0 ? FLMChannelColor(track.linkChannel) : FLMNoColor;
        track.grouped = [t[@"group_parent"] intValue] > 0;
        track.selected = [t[@"selected"] boolValue];
        track.expanded = [t[@"expanded"] boolValue];
        track.unsync = FLMUnsyncMarked(t);
        track.laneChannels = sorted(channels[(NSUInteger)i]);
        track.lanePatterns = sorted(patterns[(NSUInteger)i]);
        track.clipChannels = sorted(clipChannels[(NSUInteger)i]);
        [used unionSet:channels[(NSUInteger)i]];
        if (track.linkChannel >= 0) [used addObject:@(track.linkChannel)];
        [tracks addObject:track];
    }
    FLMModel *model = [FLMModel new];
    model.tracks = tracks;
    readSyncPatterns(model, used);  // a sync pattern's instrument (an empty one's by FL's link) is used too
    NSMutableDictionary *types = [NSMutableDictionary dictionary], *targets = [NSMutableDictionary dictionary];
    for (NSNumber *c in used) {
        types[c] = @(FLMChannelType(c.intValue));
        targets[c] = @(FLMChannelMixer(c.intValue));
    }
    NSMutableDictionary *names = [NSMutableDictionary dictionary], *colors = [NSMutableDictionary dictionary];
    NSMutableSet *docked = [NSMutableSet set];
    NSMutableIndexSet *separators = [NSMutableIndexSet indexSet];
    for (int m = 1; m <= mixerLast; m++) {
        NSString *name = FLMMixerName(m);
        uint32_t color = FLMMixerColor(m);
        if (name.length) names[@(m)] = name;
        if (color != FLMNoColor) colors[@(m)] = @(color);
        NSString *side = FLMMixerDockSide(m);
        if ([side isEqual:@"left"] || [side isEqual:@"right"]) [docked addObject:@(m)];
        if (FLMMixerSeparator(m) == 1) [separators addIndex:(NSUInteger)m];
    }
    model.channelType = types;
    model.channelMixer = targets;
    model.mixerNames = names;
    model.mixerColors = colors;
    model.mixerDocked = docked;
    model.mixerSeparators = separators;
    model.mixerLast = mixerLast;
    FLMMarkBuses(model);  // Sync mode's channel groups
    FLMModelDerive(model);
    return model;
}

