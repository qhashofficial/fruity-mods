// The pure rules for instruments on tracks and track duplicates (instr_rules.h).
#import "instr_rules.h"
#import "derive.h"
#import "plan.h"

FLMInstrPlace FLMInstrumentPlace(FLMModel *model, int track, BOOL sync, NSString **why) {
    NSString *no = !sync ? @"Turn on Sync mode to add an instrument to a track" : track < 1 || track > 500 ? @"No such track" : nil;
    FLMTrack *t = no ? nil : [model track:track];
    if (!no && !t) return FLMInstrHere;  // a row past the model's is empty
    if (!no && t.mode == 0 && !t.unsync && !t.laneChannels.count && !t.lanePatterns.count && !t.clipChannels.count &&
        !FLMChildren(model, t).count)
        return FLMInstrHere;
    if (!no) no = FLMPlanAddTrack(model, track, YES).error;
    if (!no) return FLMInstrBelow;
    if (why) *why = no;
    return FLMInstrRefused;
}

NSArray<NSNumber *> *FLMInstrumentPalette(void) {
    // Hues taken in turns around the circle, so neighbouring tracks never look alike (RGB written as FL's BGR).
    static NSArray<NSNumber *> *palette;
    if (!palette) {
        NSMutableArray *a = [NSMutableArray array];
        for (NSNumber *rgb in @[@0xC2554F, @0x3F9E8B, @0xB89A3A, @0x4C72B8, @0x4E9E58, @0xB0559A, @0xC27A3C, @0x6E62B8,
                                @0x8FA83E, @0xB85470, @0x3E8FA8, @0x9358B0]) {
            uint32_t c = rgb.unsignedIntValue;
            [a addObject:@(((c & 0xFF) << 16) | (c & 0xFF00) | (c >> 16))];
        }
        palette = a;
    }
    return palette;
}

NSNumber *FLMInstrumentColor(FLMModel *model, int track, uint32_t defaultColor, BOOL palette) {
    FLMTrack *t = [model track:track];
    if (!palette || (t && t.color != defaultColor)) return nil;
    FLMTrack *parent = t.parent >= 1 ? [model track:t.parent] : nil;
    if (parent) return FLMChildShade(@(parent.color));
    NSArray<NSNumber *> *colors = FLMInstrumentPalette();
    NSUInteger best = 0, fewest = NSUIntegerMax;
    for (NSUInteger i = 0; i < colors.count; i++) {
        NSUInteger used = 0;
        for (FLMTrack *x in model.tracks) used += x.color == colors[i].unsignedIntValue;
        if (used < fewest) {
            fewest = used;
            best = i;
        }
    }
    return colors[best];
}

NSArray<NSString *> *FLMRecentPush(NSArray<NSString *> *recent, NSString *path, NSUInteger keep) {
    NSMutableArray *a = [NSMutableArray arrayWithObject:path];
    for (NSString *p in recent)
        if (a.count < keep && ![p isEqual:path]) [a addObject:p];
    return keep ? a : @[];
}

NSString *FLMInstrumentTitle(NSString *presetPath) { return presetPath.lastPathComponent.stringByDeletingPathExtension; }

NSRect FLMHeaderPlusRect(NSRect header, CGFloat strip, NSRect line) {
    if (NSIsEmptyRect(line) || NSWidth(header) - strip < 60) return NSZeroRect;
    NSRect r = NSMakeRect(NSMaxX(header) - strip - 3 - 12, NSMaxY(header) - 3 - 12, 12, 12);
    return NSMinY(r) < NSMaxY(line) ? NSZeroRect : r;
}

NSRange FLMDuplicateSource(FLMModel *model, int track) {
    FLMTrack *t = [model track:track];
    NSArray<FLMTrack *> *children = t ? FLMChildren(model, t) : @[];
    return NSMakeRange((NSUInteger)track, 1 + children.count);
}

int FLMCloneRow(FLMModel *model, int last) {
    int d = last + 1;
    if (![model track:d].grouped) return d;
    while ([model track:d + 1].grouped) d++;  // the rest of that group's block
    return d + 1;
}

NSString *FLMDuplicateError(FLMModel *model, int track, BOOL sync) {
    if (!sync) return @"Turn on Sync mode to duplicate a track";
    if (track < 1 || track > 500) return @"No such track";
    NSRange src = FLMDuplicateSource(model, track);
    if ((int)model.tracks.count + (int)src.length > 500 || [model track:500].name.length) return @"The Playlist is full";
    int strips = 0;
    for (NSUInteger r = src.location; r < NSMaxRange(src); r++) {
        if ([model track:(int)r].mode == 1)  // FL's clone links an audio track's copy to an insert of its own choosing
            return @"An audio track can't be duplicated yet: FL would give the copy another track's mixer track";
        strips += ![model track:(int)r].unsync;
    }
    if (MAX(model.mixerLast, FLMSyncCount(model, 1, (int)NSMaxRange(src) - 1)) + strips > 500) return @"The mixer is full";
    return nil;
}

NSDictionary *FLMTrackSignature(FLMModel *model, int track, NSArray<NSArray<NSArray *> *> *laneClips) {
    FLMTrack *t = [model track:track];
    NSArray<NSArray *> *clips = track >= 1 && track < (int)laneClips.count ? laneClips[(NSUInteger)track] : @[];
    return @{@"name": t.name ?: @"", @"color": @(t.color), @"mode": @(t.mode), @"link_mixer": @(t.linkMixer),
             @"link_channel": @(t.linkChannel), @"unsync": @(t.unsync), @"clips": @(clips.count),
             @"first": clips.count ? clips[0][0] : @(-1)};
}

int FLMTrackResolve(FLMModel *model, NSDictionary *signature, NSArray<NSArray<NSArray *> *> *laneClips, int row) {
    if (row >= 1 && [FLMTrackSignature(model, row, laneClips) isEqual:signature]) return row;  // still where it was copied
    int found = 0;
    for (FLMTrack *t in model.tracks) {
        if (![FLMTrackSignature(model, t.index, laneClips) isEqual:signature]) continue;
        if (found) return 0;  // two rows look the same: neither is sure
        found = t.index;
    }
    return found;
}
