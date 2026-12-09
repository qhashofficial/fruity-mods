// Channel groups in Sync mode (derive.h): the shade of a group's tracks, the group strips and their separators, and the
// ops that keep the groups whole after the Playlist's structure changed.
#import "derive.h"

// Each channel moves 35% of the way to the color's luminance, then to 90% (0x00BBGGRR; the high byte kept).
NSNumber *FLMChildShade(NSNumber *color) {
    uint32_t c = color.unsignedIntValue, out = c & 0xFF000000u;
    double r = c & 0xFF, g = c >> 8 & 0xFF, b = c >> 16 & 0xFF, y = 0.299 * r + 0.587 * g + 0.114 * b;
    double ch[3] = {r, g, b};
    for (int i = 0; i < 3; i++) out |= (uint32_t)MIN(255, lround((y + (ch[i] - y) * 0.65) * 0.9)) << (8 * i);
    return @(out);
}

NSNumber *FLMDeriveRecolor(uint32_t color, uint32_t from, uint32_t to, NSString *groupColors) {
    if ([groupColors isEqual:@"off"] || from == to || (color & 0xFFFFFF) != FLMChildShade(@(from & 0xFFFFFF)).unsignedIntValue) return nil;
    return FLMChildShade(@(to & 0xFFFFFF));
}

int FLMGroupStrip(FLMModel *m, int index) {
    int p = [m track:index].parent, strip = p > 0 ? FLMOwnStrip(m, p) : -1;
    return strip > 0 && FLMOwnStrip(m, index) > 0 ? strip : 0;  // an unsync track has no strip to send
}

// Each group of `m` whose track has a strip: its track -> @[the strip before its strips, the strip after its last
// track's] (0 where that strip doesn't exist).
static NSDictionary<NSNumber *, NSArray<NSNumber *> *> *boundaries(FLMModel *m) {
    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    for (FLMTrack *p in m.tracks) {
        int own = FLMOwnStrip(m, p.index);
        if (p.grouped || own < 1) continue;
        int last = 0;  // its last track
        for (int i = p.index + 1; [m track:i].grouped; i++) last = i;
        if (!last) continue;
        int first = [m.mixerDocked containsObject:@(own)] ? own + 1 : own, after = own + FLMSyncCount(m, p.index + 1, last) + 1;
        out[@(p.index)] = @[@(first <= m.mixerLast ? first : 0), @(after <= m.mixerLast ? after : 0)];
    }
    return out;
}

NSIndexSet *FLMGroupSeparators(FLMModel *m) {
    NSMutableIndexSet *out = [NSMutableIndexSet indexSet];
    for (NSArray<NSNumber *> *b in boundaries(m).allValues)
        for (NSNumber *s in b)
            if (s.intValue > 0) [out addIndex:s.unsignedIntegerValue];
    return out;
}

NSArray<NSDictionary *> *FLMDeriveGroups(FLMModel *before, FLMModel *after, NSArray<NSNumber *> *orig, NSDictionary *settings) {
    NSIndexSet *seps0 = before.mixerSeparators, *seps1 = after.mixerSeparators;
    int rows = MAX((int)after.tracks.count, FLMStripTrack(after, after.mixerLast));
    int (^from)(int) = ^int(int i) { return !orig ? i : i >= 1 && i <= (int)orig.count ? orig[(NSUInteger)i - 1].intValue : 0; };
    NSMutableDictionary<NSNumber *, NSNumber *> *to = [NSMutableDictionary dictionary];  // before row -> after row
    for (int i = 1; i <= MAX(rows, (int)orig.count); i++)
        if (from(i) > 0) to[@(from(i))] = @(i);
    int (^stripNow)(int) = ^int(int s) {  // a strip of `before` now: strips move with their tracks (0: gone)
        NSNumber *row = to[@(FLMStripTrack(before, s))];
        return row ? MAX(FLMOwnStrip(after, row.intValue), 0) : 0;
    };
    NSMutableArray *ops = [NSMutableArray array];
    NSString *inherit = settings[@"group_colors"] ?: @"children";
    NSNumber *plain = settings[@"_default_track_color"];
    // FL's default track color unknown: no color goes back to it
    if (plain.unsignedIntValue == 0xFFFFFFFFu) plain = nil;
    for (int i = 1; i <= rows; i++) {
        // Routes follow the strips: a strip that is now in another group than before (a new strip in a group included:
        // one whose track had none before, an unsync track made sync).
        int o = from(i), s = FLMOwnStrip(after, i), g0 = o > 0 ? FLMGroupStrip(before, o) : 0, g1 = FLMGroupStrip(after, i);
        int g0now = g0 > 0 ? stripNow(g0) : 0;  // the old group's strip now (0: gone, FL handed its senders on)
        if (s >= 1 && !(g0 > 0 && g0now == g1) && (g0 || g1)) {
            if (g0now > 0) [ops addObject:@{@"op": @"bus_unroute", @"children": @[@(s)], @"bus": @(g0now)}];
            if (g1 > 0) [ops addObject:@{@"op": @"bus_route", @"children": @[@(s)], @"bus": @(g1)}];
        }
        // Colors follow the tracks: a track that joined a group (moved, grouped or inserted into it) takes its child
        // shade as Group colors says, on its strip too; one that left drops the shade the old group gave: its Playlist
        // track goes back to its color without a group (an instrument track's channel's, else FL's plain one), its
        // strip to its track's. Each side drops the shade on its own (FL recolors an instrument track by itself,
        // leaving its strip in the shade). A color the user set stays. A strip appearing under a track changes no
        // color.
        FLMTrack *t = [after track:i], *was = o > 0 ? [before track:o] : nil;
        int p0 = was.parent > 0 ? was.parent : 0, p1 = t.parent > 0 ? t.parent : 0, p0now = p0 > 0 ? [to[@(p0)] intValue] : 0;
        if (!t || [inherit isEqual:@"off"] || (p0 > 0 && p0now == p1) || (!p0 && !p1)) continue;
        uint32_t color = t.color & 0xFFFFFF, none = plain ? plain.unsignedIntValue & 0xFFFFFF : 0xFFFFFFFFu;
        // the old group's shade
        NSNumber *shade0 = p0 > 0 && plain ? FLMChildShade(@([before track:p0].color & 0xFFFFFF)) : nil;
        BOOL ownColor = plain && color != none && !(shade0 && color == shade0.unsignedIntValue);
        NSNumber *now = nil;  // the track's color after the change, nil: as it is
        if (p1 > 0 && !([inherit isEqual:@"keep"] && ownColor)) now = FLMChildShade(@([after track:p1].color & 0xFFFFFF));
        else if (p1 == 0 && shade0 && color == shade0.unsignedIntValue)
            now = @(t.mode == 3 && t.channelColor != 0xFFFFFFFFu ? t.channelColor & 0xFFFFFF : none);
        if (now && now.unsignedIntValue != color) [ops addObject:@{@"op": @"pl_name", @"track": @(i), @"color": now}];
        if (s < 1) continue;
        NSNumber *own = after.mixerColors[@(s)];  // the strip's own color, nil: FL's default
        uint32_t stripColor = own ? own.unsignedIntValue & 0xFFFFFF : 0xFFFFFFFFu, trackColor = now ? now.unsignedIntValue : color;
        if (!(now && p1 > 0) && !(p1 == 0 && shade0 && stripColor == shade0.unsignedIntValue)) continue;
        // FL's default track color: no color of its own on the strip
        uint32_t want = trackColor == none ? 0xFFFFFFFFu : trackColor;
        if (want != stripColor) [ops addObject:@{@"op": @"mx_name", @"track": @(s), @"color": @(want)}];
    }
    if (settings[@"group_separators"] && ![settings[@"group_separators"] boolValue]) return ops;
    // A group keeps the separators it had (on its new boundaries) and a new group gets them; a group that had none (the
    // user removed them, or the project is older than the setting) gets none. The groups' separators before that are
    // still there and no group wants any more go.
    NSIndexSet *want0 = FLMGroupSeparators(before), *want1 = FLMGroupSeparators(after);
    NSDictionary<NSNumber *, NSArray<NSNumber *> *> *b0 = boundaries(before);
    NSMutableIndexSet *set = [NSMutableIndexSet indexSet];
    [boundaries(after) enumerateKeysAndObjectsUsingBlock:^(NSNumber *p, NSArray<NSNumber *> *b, BOOL *stop) {
        NSArray<NSNumber *> *old = from(p.intValue) > 0 ? b0[@(from(p.intValue))] : nil;
        for (NSUInteger k = 0; k < 2; k++) {
            BOOL had = old && old[k].intValue > 0 && [seps0 containsIndex:old[k].unsignedIntegerValue];
            if (b[k].intValue > 0 && (!old || had) && ![seps1 containsIndex:b[k].unsignedIntegerValue]) [set addIndex:b[k].unsignedIntegerValue];
        }
    }];
    NSMutableIndexSet *mine = [NSMutableIndexSet indexSet];  // the groups' separators before, on their strips now
    [want0 enumerateIndexesUsingBlock:^(NSUInteger s, BOOL *stop) {
        int now = [seps0 containsIndex:s] ? stripNow((int)s) : 0;
        if (now > 0) [mine addIndex:(NSUInteger)now];
    }];
    [mine enumerateIndexesUsingBlock:^(NSUInteger s, BOOL *stop) {
        if ([seps1 containsIndex:s] && ![want1 containsIndex:s]) [ops addObject:@{@"op": @"mx_separator", @"track": @(s), @"on": @NO}];
    }];
    [set enumerateIndexesUsingBlock:^(NSUInteger s, BOOL *stop) {
        [ops addObject:@{@"op": @"mx_separator", @"track": @(s), @"on": @YES}];
    }];
    return ops;
}
