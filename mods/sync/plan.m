// The planners (plan.h): each turns the model and a request into the ops of one step, or a refusal, simulating the
// shifts its earlier ops cause.
#import "plan.h"
#import "sync_core.h"

@implementation FLMPlan

- (instancetype)init {
    if ((self = [super init])) _ops = @[];
    return self;
}

@end

static FLMPlan *planned(NSArray<NSDictionary *> *ops) {
    FLMPlan *plan = [FLMPlan new];
    plan.ops = ops;
    return plan;
}

static FLMPlan *refused(NSString *error) {
    FLMPlan *plan = [FLMPlan new];
    plan.error = error;
    return plan;
}

static NSArray<NSNumber *> *sorted(NSSet<NSNumber *> *numbers) {
    return [numbers.allObjects sortedArrayUsingSelector:@selector(compare:)];
}

BOOL FLMSelectionRange(FLMModel *model, int clicked, int *first, int *last) {
    if (clicked > 0 && ![model track:clicked].selected) {
        *first = *last = clicked;
        return YES;
    }
    int lo = 0, hi = 0, count = 0;
    for (FLMTrack *t in model.tracks) {
        if (!t.selected) continue;
        if (!count++) lo = t.index;
        hi = t.index;
    }
    if (!count || hi - lo + 1 != count) return NO;
    *first = lo;
    *last = hi;
    return YES;
}

NSString *FLMTrackLabel(FLMTrack *track) {
    return track.name.length ? track.name : [NSString stringWithFormat:@"Track %d", track.index];
}

NSString *FLMBusName(NSString *nameTemplate, int track) {
    if (!nameTemplate.length) nameTemplate = @"Group {n}";
    return [nameTemplate stringByReplacingOccurrencesOfString:@"{n}" withString:[NSString stringWithFormat:@"%d", track]];
}

static BOOL gSync;  // Sync mode on (FLMMarkBusesInSync)

void FLMMarkBusesInSync(BOOL on) { gSync = on; }

void FLMMarkBuses(FLMModel *model) {
    for (FLMTrack *t in gSync ? model.tracks : @[]) {
        int strip = FLMOwnStrip(model, t.index);
        if (t.grouped || ![model track:t.index + 1].grouped || strip < 1) continue;
        t.busHint = t.ownStrip = YES;
        t.linkMixer = strip;
    }
}

uint32_t FLMColorFromHex(NSString *hex) {
    BOOL ok = [hex isKindOfClass:NSString.class] &&
              [hex rangeOfString:@"^#[0-9A-Fa-f]{6}$" options:NSRegularExpressionSearch].location != NSNotFound;
    uint32_t rgb = ok ? (uint32_t)strtoul(hex.UTF8String + 1, NULL, 16) : 0x9C3D65;
    return (rgb & 0xFF) << 16 | (rgb & 0xFF00) | rgb >> 16;
}

// The first track of first..last that matches; tracks past the model's last one are empty tracks.
static FLMTrack *_Nullable firstWhere(FLMModel *model, int first, int last, BOOL (^match)(FLMTrack *t)) {
    for (int i = first; i <= last; i++) {
        FLMTrack *t = [model track:i];
        if (!t) {
            t = [FLMTrack new];
            t.index = i;
            t.why = @"empty";
        }
        if (match(t)) return t;
    }
    return nil;
}

static NSString *_Nullable createBusError(FLMModel *model, int first, int last) {
    FLMTrack *t = firstWhere(model, first, last, ^BOOL(FLMTrack *x) { return x.grouped || FLMChildren(model, x).count > 0; });
    if (t) return [NSString stringWithFormat:@"FL can't nest groups: ungroup %@ first or pick tracks outside a group",
                                             FLMTrackLabel([model track:t.parent] ?: t)];
    return MAX(model.mixerLast + 1, last + 1) > 500 ? @"The mixer is full" : nil;
}

// group_color_mode "rotate": new groups take the next color of a fixed list, starting from the setting's bus color in
// every project (the n-th group of the project takes the n-th color).
static NSNumber *groupColor(FLMModel *model, NSDictionary *settings) {
    uint32_t first = FLMColorFromHex(settings[@"bus_color"]);
    if (![settings[@"group_color_mode"] isEqual:@"rotate"]) return @(first);
    static NSArray<NSString *> *list;
    if (!list) list = @[@"#3D5A9C", @"#3D8C9C", @"#4E9C3D", @"#6E3D9C", @"#9C3D3D", @"#C04A8A", @"#3D9C7A"];
    NSUInteger groups = FLMBuses(model).count;
    return groups == 0 ? @(first) : @(FLMColorFromHex(list[(groups - 1) % list.count]));
}

// Rows after an insert at `at` (orig[i - 1]: the row it was, 0 for the new one) or a delete of `at` (deleted YES).
static NSArray<NSNumber *> *shiftedRows(int at, BOOL deleted) {
    NSMutableArray *orig = [NSMutableArray arrayWithCapacity:500];
    for (int i = 1; i <= 500; i++) [orig addObject:@(i < at ? i : deleted ? (i < 500 ? i + 1 : 0) : i == at ? 0 : i - 1)];
    return orig;
}

FLMPlan *FLMPlanCreateBus(FLMModel *model, int first, int last, NSDictionary *settings, NSString *name) {
    if (first < 1 || last < first) return refused(@"Select neighbouring tracks to create a channel group");
    if (![settings[@"ableton_mode"] boolValue]) return refused(@"Turn on Sync mode to create channel groups");
    NSString *error = createBusError(model, first, last);
    if (error) return refused(error);
    NSNumber *color = groupColor(model, settings);
    NSMutableArray *ops = [NSMutableArray arrayWithArray:@[
        @{@"op": @"pl_insert_above", @"track": @(first)},
        @{@"op": @"pl_name", @"track": @(first), @"name": name ?: FLMBusName(settings[@"bus_name_template"], first), @"color": color},
        @{@"op": @"pl_grouped", @"first": @(first + 1), @"last": @(last + 1), @"on": @YES},
    ]];
    // The group's strip is its track's own: FL's insert at its number moves the strips from there on down with their
    // tracks; strips are added up to its last sync track's. Named by its track (Sync stores no strip names), colored
    // like the group. Its strip: the sync tracks above, plus one.
    int strips = model.mixerLast, own = FLMSyncCount(model, 1, first - 1) + 1;
    int need = own + FLMSyncCount(model, first, last);                            // its last sync track's strip
    if (own <= strips + 1) [ops addObject:@{@"op": @"mx_insert_after", @"track": @(own - 1)}];
    for (strips += own <= strips + 1; strips < need; strips++) [ops addObject:@{@"op": @"mx_insert_after", @"track": @(strips)}];
    [ops addObject:@{@"op": @"mx_name", @"track": @(own), @"color": color}];
    NSString *side = settings[@"bus_dock"];
    if ([side isEqual:@"left"] || [side isEqual:@"right"]) [ops addObject:@{@"op": @"mx_dock", @"track": @(own), @"side": side}];
    [ops addObject:@{@"op": @"derive", @"orig": shiftedRows(first, NO)}];
    return planned(ops);
}

static FLMPlan *addTrack(FLMModel *model, int track, BOOL byNumber, BOOL unsync) {
    if (!byNumber) return refused(unsync ? @"Turn on Sync mode to add an unsync track" : @"Turn on Sync mode to add a track with its mixer track");
    if (track < 1 || track >= 500 || [model track:500].name.length) return refused(@"The Playlist is full");
    FLMTrack *t = [model track:track];
    // the clicked track is a group's or its group track
    BOOL joins = t && (t.grouped || [model track:track + 1].grouped);
    NSMutableArray *ops = [NSMutableArray arrayWithObject:@{@"op": @"pl_insert_above", @"track": @(track + 1)}];
    [ops addObject:@{@"op": @"pl_grouped", @"first": @(track + 1), @"last": @(track + 1), @"on": @(joins)}];
    if (unsync) [ops addObject:@{@"op": @"pl_unsync", @"track": @(track + 1), @"on": @YES}];
    // its strip is the next one: inserted there, or appended with the ones before it
    int above = FLMSyncCount(model, 1, track);
    if (!unsync && MAX(above, model.mixerLast) >= 500) return refused(@"The mixer is full");
    if (!unsync && above < model.mixerLast) [ops addObject:@{@"op": @"mx_insert_after", @"track": @(above)}];
    for (int x = model.mixerLast; !unsync && x <= above; x++) [ops addObject:@{@"op": @"mx_insert_after", @"track": @(x)}];
    [ops addObject:@{@"op": @"derive", @"orig": shiftedRows(track + 1, NO)}];
    return planned(ops);
}

FLMPlan *FLMPlanAddTrack(FLMModel *model, int track, BOOL byNumber) { return addTrack(model, track, byNumber, NO); }

FLMPlan *FLMPlanAddUnsyncTrack(FLMModel *model, int track, BOOL byNumber) { return addTrack(model, track, byNumber, YES); }

FLMPlan *FLMPlanSetUnsync(FLMModel *model, int track, BOOL unsync, BOOL byNumber) {
    if (!byNumber) return refused(@"Turn on Sync mode to make a track sync or unsync");
    if (track < 1 || track > 500) return refused(@"No such track");
    FLMTrack *t = [model track:track];
    if (t.unsync == unsync) return planned(@[]);
    if (t.mode != 0) return refused(@"Only a free track can be unsync: FL's audio and instrument tracks keep their own mixer link");
    if (t && FLMChildren(model, t).count) return refused(@"A group track keeps its mixer track: ungroup channels first");
    NSMutableArray *ops = [NSMutableArray arrayWithObject:@{@"op": @"pl_unsync", @"track": @(track), @"on": @(unsync)}];
    int strip = unsync ? FLMOwnStrip(model, track) : FLMSyncCount(model, 1, track - 1) + 1;
    if (unsync && strip >= 1) [ops addObject:@{@"op": @"mx_delete_strip", @"track": @(strip), @"own": t ? t.instruments : @[]}];
    if (!unsync && strip <= model.mixerLast + 1) {  // past the strips it gets none, as any track there
        if (model.mixerLast >= 500) return refused(@"The mixer is full");
        [ops addObject:@{@"op": @"mx_insert_after", @"track": @(strip - 1)}];
    }
    [ops addObject:@{@"op": @"derive"}];
    return planned(ops);
}

FLMPlan *FLMPlanRemoveBus(FLMModel *model, int track, BOOL byNumber, BOOL deleteTrack) {
    if (!byNumber) return refused(@"Turn on Sync mode to ungroup channels");
    FLMTrack *t = [model track:track];
    FLMTrack *bus = t.kind == FLMKindBus ? t : [model track:t.parent];
    if (bus.kind != FLMKindBus) return refused(@"No channel group here");
    int n = (int)FLMChildren(model, bus).count;
    NSMutableArray *ops = [NSMutableArray arrayWithArray:@[
        @{@"op": @"pl_grouped", @"first": @(bus.index + 1), @"last": @(bus.index + n), @"on": @NO},
        @{@"op": @"derive"},  // its tracks back on Master, their shades and its separators gone, before its strip goes
    ]];
    if (deleteTrack) [ops addObjectsFromArray:@[@{@"op": @"pl_delete", @"track": @(bus.index)}, @{@"op": @"mx_delete_strip", @"track": @(bus.mixer)}]];
    else if ([model.mixerDocked containsObject:@(bus.mixer)])  // a plain track's strip again: in order
        [ops addObject:@{@"op": @"mx_dock", @"track": @(bus.mixer), @"side": @"middle"}];
    return planned(ops);
}

FLMPlan *FLMPlanClearSeparators(NSArray<NSNumber *> *strips) {
    NSMutableArray *ops = [NSMutableArray array];
    for (NSNumber *s in strips) [ops addObject:@{@"op": @"mx_separator", @"track": s, @"on": @NO}];
    return ops.count ? planned(ops) : refused(@"No separators on the mixer");
}

FLMPlan *FLMPlanOwnChannels(FLMModel *model, NSArray<NSNumber *> *instruments, NSDictionary<NSNumber *, NSNumber *> *targets) {
    NSMutableDictionary *now = [targets mutableCopy];
    NSMutableArray *ops = [NSMutableArray array];
    int next = model.mixerLast + 1;  // where the next new channel goes
    for (NSNumber *c in instruments) {
        int x = [now[c] intValue];
        BOOL shared = NO;  // O(channels²): fine for a Channel rack's few hundred channels
        for (NSNumber *o in now) shared = shared || (![o isEqual:c] && [now[o] intValue] == x);
        if (x >= 1 && !shared) continue;
        [ops addObject:@{@"op": @"mx_insert_after", @"track": @(next - 1)}];
        [ops addObject:@{@"op": @"channel_route", @"channel": c, @"mixer": @(next)}];
        now[c] = @(next++);
    }
    return planned(ops);
}

NSDictionary<NSNumber *, NSArray<NSNumber *> *> *FLMSharedMixers(NSArray<NSNumber *> *instruments,
                                                                 NSDictionary<NSNumber *, NSNumber *> *targets) {
    // mixer channel -> its channels
    NSMutableDictionary<NSNumber *, NSMutableSet *> *on = [NSMutableDictionary dictionary];
    [targets enumerateKeysAndObjectsUsingBlock:^(NSNumber *c, NSNumber *x, BOOL *stop) {
        if (x.intValue < 1) return;
        if (!on[x]) on[x] = [NSMutableSet set];
        [on[x] addObject:c];
    }];
    NSMutableDictionary *shared = [NSMutableDictionary dictionary];
    for (NSNumber *c in instruments) {
        NSNumber *x = targets[c];
        if (x && on[x].count > 1) shared[x] = sorted(on[x]);
    }
    return shared;
}

NSString *FLMConvertSharedError(NSDictionary<NSNumber *, NSArray<NSNumber *> *> *shared, NSSet<NSNumber *> *withEffects,
                                NSDictionary<NSNumber *, NSString *> *names) {
    for (NSNumber *x in sorted([NSSet setWithArray:shared.allKeys])) {
        if (![withEffects containsObject:x]) continue;
        NSMutableArray *labels = [NSMutableArray array];
        for (NSNumber *c in shared[x]) [labels addObject:names[c].length ? names[c] : [NSString stringWithFormat:@"channel %@", c]];
        NSString *last = labels.lastObject;
        [labels removeLastObject];
        return [NSString stringWithFormat:@"%@ and %@ share mixer track %@ with effects; give them their own tracks first",
                                          [labels componentsJoinedByString:@", "], last, x];
    }
    return nil;
}

NSString *FLMConvertError(FLMModel *model, int track) {
    FLMTrack *t = [model track:track];
    if (!t || t.mode != 0 || ![t.why isEqual:@"multi"]) return @"Convert works on a free track with several instruments";
    BOOL audio = NO;
    for (NSNumber *c in t.clipChannels) audio = audio || [model.channelType[c] intValue] != 5;
    if (t.lanePatterns.count != 1 || audio) return @"Convert works on a track with clips of one pattern";
    if (t.grouped || FLMChildren(model, t).count)
        return [NSString stringWithFormat:@"FL can't nest groups: ungroup %@ first or pick tracks outside a group",
                                          FLMTrackLabel([model track:t.parent] ?: t)];
    for (FLMTrack *o in model.tracks)
        if (o != t && [o.lanePatterns containsObject:t.lanePatterns[0]]) return @"Convert works on a pattern used on this track only";
    return nil;
}

NSString *FLMConvertBusName(NSString *patternName, NSString *nameTemplate) {
    if (!nameTemplate.length) nameTemplate = @"Group {n}";
    NSRange slot = [nameTemplate rangeOfString:@"{n}"];
    NSString *prefix = slot.location == NSNotFound ? [nameTemplate stringByAppendingString:@" "] : [nameTemplate substringToIndex:slot.location];
    return [prefix stringByAppendingString:patternName];
}

// Sync mode's rule, a track is also a mixer channel: strips are added up to the highest home track's strip and every
// channel FLMChannelHomes places is routed to its home track's strip. Strips never move to follow the Playlist.
// `names`: the names stored on the used tracks' strips are cleared, so each strip shows its track's name.
static FLMPlan *syncPlan(FLMModel *model, BOOL names) {
    NSMutableArray *ops = [NSMutableArray array];
    NSDictionary<NSNumber *, NSNumber *> *homes = FLMChannelHomes(model);
    // channel -> its home's strip
    NSMutableDictionary<NSNumber *, NSNumber *> *strips = [NSMutableDictionary dictionary];
    int need = 0;
    for (NSNumber *c in homes) need = MAX(need, (strips[c] = @(FLMSyncRank(model, homes[c].intValue))).intValue);
    if (need > 500) return refused(@"The mixer is full");
    for (int x = model.mixerLast + 1; x <= need; x++) [ops addObject:@{@"op": @"mx_insert_after", @"track": @(x - 1)}];
    for (NSNumber *c in [homes.allKeys sortedArrayUsingSelector:@selector(compare:)])
        if ([model.channelMixer[c] intValue] != strips[c].intValue) [ops addObject:@{@"op": @"channel_route", @"channel": c, @"mixer": strips[c]}];
    for (FLMTrack *t in names ? model.tracks : @[]) {
        int s = FLMOwnStrip(model, t.index);
        if (s >= 1 && model.mixerNames[@(s)].length) [ops addObject:@{@"op": @"mx_name", @"track": @(s), @"name": @""}];
    }
    return planned(ops);
}

FLMPlan *FLMPlanSync(FLMModel *model) { return syncPlan(model, YES); }

FLMPlan *FLMPlanRoute(FLMModel *model) { return syncPlan(model, NO); }

void FLMPlanSetAudioClipsPerClip(BOOL on) {
    FLMChannelHomesSkipAudioClips(on);  // the homes FLMInSync checks too: one rule for routing and for "in sync"
}

// Each track's index in `before` after FL's own inserts and deletes (`changes`): 0 for a track FL inserted. `step` sees
// each change with the numbering of its moment.
static NSArray<NSNumber *> *origins(NSArray<NSArray *> *changes, void (^_Nullable step)(BOOL insert, int track, NSArray<NSNumber *> *orig)) {
    NSMutableArray<NSNumber *> *orig = [NSMutableArray arrayWithCapacity:500];
    for (int i = 1; i <= 500; i++) [orig addObject:@(i)];
    for (NSArray *c in changes) {
        int t = [c[1] intValue];
        if (t < 1 || t > 500) continue;
        BOOL insert = [c[0] isEqual:@"+"];
        if (step) step(insert, t, orig);
        if (insert) {
            [orig insertObject:@0 atIndex:(NSUInteger)t - 1];
            [orig removeLastObject];
        } else {
            [orig removeObjectAtIndex:(NSUInteger)t - 1];
            [orig addObject:@0];
        }
    }
    return orig;
}

NSArray<NSNumber *> *FLMPlanOrigins(NSArray<NSArray *> *changes) { return origins(changes, nil); }

FLMPlan *FLMPlanStrips(FLMModel *before, NSArray<NSArray *> *changes) {
    NSMutableArray *ops = [NSMutableArray array];
    __block int start = before.mixerLast + 1;  // never a strip past the last insert
    int used = (int)before.tracks.count;
    // the tracks deleted (a whole group: its strips send into each other)
    NSMutableSet<NSNumber *> *deleted = [NSMutableSet set];
    origins(changes, ^(BOOL insert, int t, NSArray<NSNumber *> *orig) {
        if (!insert && orig[(NSUInteger)t - 1].intValue > 0) [deleted addObject:orig[(NSUInteger)t - 1]];
    });
    origins(changes, ^(BOOL insert, int t, NSArray<NSNumber *> *orig) {
        BOOL below = NO;  // with nothing used below the change no strip has to follow
        for (NSUInteger k = (NSUInteger)t - (insert ? 1 : 0); k < orig.count && !below; k++) below = orig[k].intValue >= 1 && orig[k].intValue <= used;
        // its own instruments may still play through its strip
        FLMTrack *gone = insert ? nil : [before track:orig[(NSUInteger)t - 1].intValue];
        if (gone.unsync) return;  // an unsync track had no strip; FL's inserted tracks are sync
        int s = 1;  // its strip: the sync tracks above it, plus one
        for (NSUInteger k = 0; k + 1 < (NSUInteger)t; k++) s += ![before track:orig[k].intValue].unsync;
        if (!below || s >= start) return;
        if (insert) {
            [ops addObject:@{@"op": @"mx_insert_after", @"track": @(s - 1)}];
            start++;
        } else {
            NSMutableArray *senders = [NSMutableArray array];  // the strips of the tracks deleted after it, there now
            for (int k = 0, strip = 1; k < (int)orig.count; strip += ![before track:orig[(NSUInteger)k].intValue].unsync, k++)
                if (k != t - 1 && strip < start && [deleted containsObject:orig[(NSUInteger)k]] && ![before track:orig[(NSUInteger)k].intValue].unsync)
                    [senders addObject:@(strip)];
            NSMutableDictionary *op = [@{@"op": @"mx_delete_strip", @"track": @(s), @"own": !gone ? @[] : gone.mode == 3 ? @[@(gone.linkChannel)] : gone.instruments} mutableCopy];
            if (senders.count) op[@"senders"] = senders;
            [ops addObject:op];
            start--;
        }
    });
    return planned(ops);
}

FLMPlan *FLMPlanRows(FLMModel *before, NSArray<NSArray *> *changes) {
    NSMutableArray *ops = [NSMutableArray array];
    NSString *error = nil;
    int used = (int)before.tracks.count;
    // each row's track in `before`, 0: inserted
    NSMutableArray<NSNumber *> *rows = [NSMutableArray arrayWithCapacity:500];
    for (int i = 1; i <= 500; i++) [rows addObject:@(i)];
    int last = before.mixerLast;
    for (NSArray *c in changes) {
        int s = [c[1] intValue], r = 0;  // the strip FL inserted or deleted, the row of its track (the s-th sync row)
        BOOL insert = [c[0] isEqual:@"+"], below = NO;  // with nothing used below the change no track has to follow
        last += insert ? 1 : -1;
        if (insert && s == last) continue;  // appended: the strip of the track already there, no row to add
        for (int k = 0, n = 0; k < 500 && !r && s >= 1; k++)
            if (![before track:rows[(NSUInteger)k].intValue].unsync && ++n == s) r = k + 1;
        if (!r) continue;
        for (NSUInteger k = (NSUInteger)r - (insert ? 1 : 0); k < 500 && !below; k++) below = rows[k].intValue >= 1 && rows[k].intValue <= used;
        FLMTrack *t = insert ? nil : [before track:rows[(NSUInteger)r - 1].intValue];
        if (!error && below && insert) [ops addObject:@{@"op": @"pl_insert_above", @"track": @(r)}];
        else if (!error && below && t && (t.laneChannels.count || t.mode || t.name.length || (!t.grouped && [before track:t.index + 1].grouped)))
            error = [NSString stringWithFormat:@"track %d isn't empty: delete it in the Playlist, its mixer track goes with it", r];
        else if (!error && below) [ops addObject:@{@"op": @"pl_delete", @"track": @(r)}];
        if (insert) {
            [rows insertObject:@0 atIndex:(NSUInteger)r - 1];
            [rows removeLastObject];
        } else {
            [rows removeObjectAtIndex:(NSUInteger)r - 1];
            [rows addObject:@0];
        }
    }
    if (!error) return planned(ops);
    FLMPlan *plan = [FLMPlan new];
    plan.error = error;
    return plan;
}

FLMPlan *FLMPlanUnsyncKept(FLMModel *before, FLMModel *now, NSArray<NSArray *> *changes) {
    NSArray<NSNumber *> *orig = origins(changes, nil);
    NSMutableArray *ops = [NSMutableArray array];
    for (FLMTrack *t in now.tracks) {
        FLMTrack *b = [before track:orig[(NSUInteger)t.index - 1].intValue];
        if (!b.unsync || t.unsync) continue;
        // FL's Unassign: the mark back; an audio or instrument track now: its own strip
        if (t.mode == 0) [ops addObject:@{@"op": @"pl_unsync", @"track": @(t.index), @"on": @YES}];
        else if (FLMSyncRank(now, t.index) <= now.mixerLast + 1 && now.mixerLast < 500)
            [ops addObject:@{@"op": @"mx_insert_after", @"track": @(FLMSyncRank(now, t.index) - 1)}];
    }
    return planned(ops);
}

NSIndexSet *FLMPlanChangedTracks(FLMModel *before, FLMModel *after, NSArray<NSArray *> *changes) {
    NSArray<NSNumber *> *orig = origins(changes, nil);
    NSMutableIndexSet *out = [NSMutableIndexSet indexSet];
    for (FLMTrack *t in after.tracks) {
        int v = orig[(NSUInteger)t.index - 1].intValue;
        FLMTrack *b = v ? [before track:v] : nil;
        BOOL changed = !v || (b ? b.mode != t.mode || ![b.name isEqual:t.name] || b.color != t.color : t.mode != 0 || t.name.length);
        if (changed) [out addIndex:(NSUInteger)t.index];
    }
    return out;
}

// Rows [from, from + count) moved to start at `to`: orig[i - 1] = the row that is at i now.
static NSArray<NSNumber *> *rotatedRows(int from, int count, int to) {
    int32_t map[502];
    FLMRotationMap(from, count, to, map);
    NSMutableArray *orig = [NSMutableArray arrayWithCapacity:500];
    for (int i = 1; i <= 500; i++) [orig addObject:@(map[i])];
    return orig;
}

// Each row's unsync mark (index 1…500), and the marks once rows [from, from + count) moved to start at `to`.
static void marksOf(FLMModel *model, BOOL unsync[501]) {
    for (int i = 0; i <= 500; i++) unsync[i] = [model track:i].unsync;
}

static void marksRotated(BOOL unsync[501], int from, int count, int to) {
    int32_t map[502];
    BOOL was[501];
    memcpy(was, unsync, sizeof was);
    FLMRotationMap(from, count, to, map);
    for (int i = 1; i <= 500; i++) unsync[i] = was[map[i]];
}

// The strips of the sync rows among [from, from + count) when those rows move to start at row `to`: their first strip
// before (from) and after (to), and how many (count). Unsync rows have none; in a Playlist without them it is the rows'
// own.
typedef struct { int from, count, to; } FLMStripMove;
static FLMStripMove stripMove(const BOOL unsync[501], int from, int count, int to) {
    FLMStripMove m = {1, 0, 1};
    for (int x = 1; x < from; x++) m.from += !unsync[x];
    for (int x = from; x < from + count && x <= 500; x++) m.count += !unsync[x];
    // the rows above its new place: the first to - 1 of the others
    for (int x = 1, seen = 0; x <= 500 && seen < to - 1; x++) {
        if (x >= from && x < from + count) continue;
        seen++;
        m.to += !unsync[x];
    }
    return m;
}

// One reorder op: rows from..from+count-1 to `to`, their strips along in Sync mode when all exist at both places and
// they change place (strip_from, strip_count, strip_to when they aren't the rows' own numbers), the first row's grouped
// byte as it lands (`grouped`, -1: as it is).
static NSDictionary *reorderOp(const BOOL unsync[501], int mixerLast, int from, int count, int to, int grouped, BOOL byNumber) {
    FLMStripMove m = stripMove(unsync, from, count, to);
    BOOL strips = byNumber && m.count && m.from != m.to && m.from + m.count - 1 <= mixerLast && m.to + m.count - 1 <= mixerLast;
    NSMutableDictionary *op = [@{@"op": @"reorder", @"from": @(from), @"to": @(to), @"count": @(count), @"strips": @(strips)} mutableCopy];
    if (strips && (m.from != from || m.count != count || m.to != to)) {
        op[@"strip_from"] = @(m.from);
        op[@"strip_count"] = @(m.count);
        op[@"strip_to"] = @(m.to);
    }
    if (grouped >= 0) op[@"grouped"] = @(grouped);
    return op;
}

// The move as ops: one reorder, then in Sync mode the derive step.
static FLMPlan *reorder(FLMModel *model, int from, int count, int to, int grouped, BOOL byNumber) {
    BOOL unsync[501];
    marksOf(model, unsync);
    NSDictionary *op = reorderOp(unsync, model.mixerLast, from, count, to, grouped, byNumber);
    if (!byNumber) return planned(@[op]);
    return planned(@[op, @{@"op": @"derive", @"orig": rotatedRows(from, count, to)}]);
}

// A group track and its n tracks moved as one block: `to` is the drop slot as for one track. Dropped among another
// group's tracks it is refused: FL can't nest groups.
static FLMPlan *moveBlock(FLMModel *model, FLMTrack *g, int n, int to, BOOL byNumber) {
    int from = g.index;
    if (to > from) to -= n;  // the block's first track's place once moved
    if (to == from || to < 1 || to + n > 500) return planned(@[]);
    int (^after)(int) = ^int(int x) {
        if (x >= from && x <= from + n) return to + (x - from);
        int y = x > from + n ? x - n - 1 : x;
        return y >= to ? y + n + 1 : y;
    };
    for (FLMTrack *b in model.tracks)  // the track right after the block once moved: inside another group, refused
        if (b.grouped && (b.index < from || b.index > from + n) && after(b.index) == to + n + 1)
            return refused(@"FL can't put a group inside another group: drop it above or below that group");
    BOOL unsync[501];
    marksOf(model, unsync);
    FLMStripMove m = stripMove(unsync, from, n + 1, to);
    if (byNumber && (m.from + m.count - 1 > model.mixerLast || m.to + m.count - 1 > model.mixerLast))
        return refused(@"Move it above the first track without a mixer track");
    return reorder(model, from, n + 1, to, -1, byNumber);
}

// The track above row `to` once track `from` is there (one track moved), by its number before; 0 for none.
static int aboveSlot(FLMModel *model, int from, int to) {
    for (int x = 1; x <= MAX((int)model.tracks.count, to) + 1; x++) {
        int y = x > from ? x - 1 : x;  // its number once the move is done
        if (x != from && (y >= to ? y + 1 : y) == to - 1) return x;
    }
    return 0;
}

FLMPlan *FLMPlanMoveTrack(FLMModel *model, int from, int to, BOOL byNumber, NSDictionary *settings) {
    if (from < 1 || to < 1 || from > 500 || to > 500) return refused(@"No such track");
    FLMTrack *t = [model track:from];
    if (from == to) return planned(@[]);
    // A collapsed group is one row: the place right under its group track is the place after its last track, outside
    // the group.
    FLMTrack *a = [model track:aboveSlot(model, from, to)];
    int kids = a && a.index != from ? (int)FLMChildren(model, a).count : 0;
    // not one of its own tracks
    BOOL outside = kids && !a.expanded && (from < a.index || from > a.index + kids);
    if (outside) to = from < a.index ? a.index + kids : a.index + kids + 1;
    if (from == to) return planned(@[]);
    int n = t ? (int)FLMChildren(model, t).count : 0;
    if (n) return moveBlock(model, t, n, to, byNumber);  // a group track moves with its tracks (Ableton)
    // Sync: a move across the end of the strips would shift every track between onto its neighbour's strip. An unsync
    // track has no strip: it moves anywhere.
    BOOL unsync[501];
    marksOf(model, unsync);
    FLMStripMove m = stripMove(unsync, from, 1, to);
    if (byNumber && m.count && (m.from > model.mixerLast) != (m.to > model.mixerLast))
        return refused(@"Move it above the first track without a mixer track");
    a = [model track:aboveSlot(model, from, to)];
    // the group it lands in
    int gp = a.parent > 0 ? a.parent : a && FLMChildren(model, a).count ? a.index : 0;
    BOOL joins = gp && gp != from && !outside;
    return reorder(model, from, 1, to, joins != (t && t.grouped) ? joins : -1, byNumber);
}

int FLMPlanStep(FLMModel *model, int from, int direction, BOOL strips) {
    FLMTrack *t = [model track:from];
    int n = t ? (int)FLMChildren(model, t).count : 0, r = direction > 0 ? from + n + 1 : from - 1;
    // no strip there to trade places with
    while (strips && r >= 1 && r <= 500 && [model track:r].unsync) r += direction;
    if (r < 1 || r > 500) return 0;
    FLMTrack *x = [model track:r];
    if (direction > 0) {  // a group moves past a whole neighbouring group (else it would land inside it: refused)
        int kids = x ? (int)FLMChildren(model, x).count : 0;
        return n > 0 && kids ? r + kids : r;
    }
    // up: past a whole group for a group, or when it is collapsed
    FLMTrack *p = x.grouped ? [model track:x.parent] : nil;
    return p && (n > 0 || !p.expanded) && t.parent != p.index ? p.index : r;
}

// orig of two steps in a row: row i after both was row b[i - 1] after the first, which was row a[...] before it.
static NSArray<NSNumber *> *composed(NSArray<NSNumber *> *a, NSArray<NSNumber *> *b) {
    NSMutableArray *out = [NSMutableArray arrayWithCapacity:b.count];
    for (NSNumber *x in b) [out addObject:x.intValue >= 1 && x.intValue <= (int)a.count ? a[(NSUInteger)x.intValue - 1] : @0];
    return out;
}

FLMPlan *FLMPlanGroupSet(FLMModel *model, NSIndexSet *tracks, BOOL on) {
    if (!tracks.count || tracks.lastIndex - tracks.firstIndex + 1 != tracks.count)
        return refused(on ? @"Select neighbouring tracks to group them" : @"Select the tracks to ungroup");
    int first = (int)tracks.firstIndex, last = (int)tracks.lastIndex;
    NSMutableArray *ops = [NSMutableArray array];
    NSArray *orig = rotatedRows(1, 1, 1);  // the same rows
    BOOL unsync[501];  // the rows' marks as the reorders before leave them
    marksOf(model, unsync);
    if (on) {
        if (first < 2) return refused(@"The first track can't be grouped with the track above");
        [ops addObject:@{@"op": @"pl_grouped", @"first": @(first), @"last": @(last), @"on": @YES}];
    } else {
        // FL's Ungroup rule: an ungrouped track from the middle of its group goes below the group's tracks, in order.
        // Groups bottom-up; in each, the selected tracks from the last: the j-th one to the group's last place but j.
        NSMutableArray<FLMTrack *> *parents = [NSMutableArray array];
        for (NSUInteger i = tracks.firstIndex; i != NSNotFound; i = [tracks indexGreaterThanIndex:i]) {
            FLMTrack *p = [model track:[model track:(int)i].parent];
            if (p && ![parents containsObject:p]) [parents insertObject:p atIndex:0];
        }
        for (FLMTrack *p in parents) {
            int end = p.index + (int)FLMChildren(model, p).count, j = 0;
            for (int c = end; c > p.index; c--) {
                if (![tracks containsIndex:(NSUInteger)c]) continue;
                int to = end - j++;
                if (c == to) [ops addObject:@{@"op": @"pl_grouped", @"first": @(c), @"last": @(c), @"on": @NO}];
                else [ops addObject:reorderOp(unsync, model.mixerLast, c, 1, to, NO, gSync)];
                if (c != to) {
                    orig = composed(orig, rotatedRows(c, 1, to));
                    marksRotated(unsync, c, 1, to);
                }
            }
        }
        if (!ops.count) return refused(@"No grouped track selected");
    }
    if (gSync) [ops addObject:@{@"op": @"derive", @"orig": orig}];
    return planned(ops);
}

// The channels a track's clips play: its notes' channels, and the instrument of each pattern clip by FL's link (an
// empty pattern of an instrument track has no notes yet).
static NSSet<NSNumber *> *played(FLMModel *model, FLMTrack *t) {
    NSMutableSet *s = [NSMutableSet setWithArray:t.laneChannels];
    for (NSNumber *p in t.lanePatterns)
        if (model.patternInstrument[p]) [s addObject:model.patternInstrument[p]];
    return s;
}

FLMPlan *FLMPlanLinks(FLMModel *model) {
    NSMutableArray *ops = [NSMutableArray array];
    for (FLMTrack *t in model.tracks) {
        // an instrument track left without a clip
        if (t.mode != 3 || t.linkChannel < 0 || played(model, t).count) continue;
        FLMTrack *to = nil;
        for (FLMTrack *u in model.tracks)
            if (!to && u.mode == 0 && [played(model, u) isEqualToSet:[NSSet setWithObject:@(t.linkChannel)]]) to = u;
        if (!to) continue;
        [ops addObject:@{@"op": @"pl_mode", @"track": @(t.index), @"mode": @"free"}];
        [ops addObject:@{@"op": @"pl_mode", @"track": @(to.index), @"mode": @"instrument", @"channel": @(t.linkChannel)}];
    }
    return planned(ops);
}

NSString *FLMPreflightError(NSString *anchorsProblem, NSString *hooksProblem) {
    return anchorsProblem ?: hooksProblem;
}
