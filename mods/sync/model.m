// The model's derived rules (model.h): what each track is and plays, each instrument's owning track, Sync mode's strip
// ranks and channel homes. Pure: no FL access.
#import "model.h"

@implementation FLMTrack

- (instancetype)init {
    if ((self = [super init])) {
        _name = _why = @"";
        _laneChannels = _lanePatterns = _clipChannels = _instruments = _syncInstruments = @[];
        _linkMixer = _linkChannel = _mixer = _parent = _instrument = -1;
        _channelColor = 0xFFFFFFFFu;  // FLMNoColor
    }
    return self;
}

@end

@implementation FLMModel

- (instancetype)init {
    if ((self = [super init])) {
        _tracks = @[];
        _channelType = _channelMixer = _mixerColors = @{};
        _mixerNames = @{};
        _mixerDocked = [NSSet set];
        _mixerSeparators = _syncPatterns = [NSIndexSet indexSet];
        _patternInstrument = @{};
    }
    return self;
}

- (FLMTrack *)track:(int)index {
    return index >= 1 && index <= (int)_tracks.count ? _tracks[(NSUInteger)index - 1] : nil;
}

@end

static BOOL isInsert(FLMModel *model, NSNumber *_Nullable mixer) {
    return mixer && mixer.intValue >= 1 && mixer.intValue <= model.mixerLast;
}

void FLMModelDerive(FLMModel *model) {
    NSArray<FLMTrack *> *tracks = model.tracks;
    int above = -1;  // the nearest track so far that isn't "grouped with above"
    for (NSUInteger i = 0; i < tracks.count; i++) {
        FLMTrack *t = tracks[i];
        t.parent = t.grouped ? above : -1;
        if (!t.grouped) above = t.index;
        BOOL groupParent = !t.grouped && i + 1 < tracks.count && tracks[i + 1].grouped;
        NSMutableArray *instruments = [NSMutableArray array];
        for (NSNumber *c in t.laneChannels)
            if ([model.channelType[c] intValue] != 5) [instruments addObject:c];
        t.instruments = instruments;
        t.kind = FLMKindUnmanaged;
        t.mixer = -1;
        t.owner = NO;
        t.why = @"";
        BOOL single = instruments.count == 1 && [model.channelType[instruments[0]] intValue] != 3;
        t.instrument = t.mode == 3 ? t.linkChannel : t.mode != 1 && single ? [instruments[0] intValue] : -1;
        if (groupParent && t.ownStrip && isInsert(model, @(t.linkMixer))) {  // Sync mode's channel group (FLMMarkBuses)
            t.kind = FLMKindBus;
            t.mixer = t.linkMixer;
        } else if (t.mode == 1 || t.mode == 3 || single) {
            NSNumber *mixer = t.mode == 3 ? model.channelMixer[@(t.linkChannel)]
                            : t.mode == 1 ? @(t.linkMixer)
                                          : model.channelMixer[instruments[0]];
            if (isInsert(model, mixer)) {
                t.kind = FLMKindManaged;
                t.mixer = mixer.intValue;
            } else {
                t.why = @"master";
            }
        } else {
            t.why = !t.laneChannels.count ? @"empty" : !instruments.count ? @"automation" : @"multi";
        }
    }
    // The same instrument on two tracks: the topmost one owns it (and, in Sync mode, plays it on its strip).
    NSMutableSet<NSNumber *> *owned = [NSMutableSet set];
    for (FLMTrack *t in tracks) {
        // an unsync track plays as FL routes
        if (t.instrument < 0 || t.unsync || [owned containsObject:@(t.instrument)]) continue;
        t.owner = YES;
        [owned addObject:@(t.instrument)];
    }
}

static NSArray<FLMTrack *> *tracksWhere(FLMModel *model, BOOL (^match)(FLMTrack *t)) {
    return [model.tracks objectsAtIndexes:[model.tracks indexesOfObjectsPassingTest:^BOOL(FLMTrack *t, NSUInteger i, BOOL *stop) {
                             return match(t);
                         }]];
}

NSArray<FLMTrack *> *FLMNumbered(FLMModel *model) {
    return tracksWhere(model, ^BOOL(FLMTrack *t) { return t.owner; });
}

NSArray<FLMTrack *> *FLMBuses(FLMModel *model) {
    return tracksWhere(model, ^BOOL(FLMTrack *t) { return t.kind == FLMKindBus; });
}

NSArray<FLMTrack *> *FLMChildren(FLMModel *model, FLMTrack *parent) {
    return tracksWhere(model, ^BOOL(FLMTrack *t) { return t.parent == parent.index; });
}

int FLMTrackStrip(FLMModel *model, int index, BOOL sync) {
    FLMTrack *t = [model track:index];
    if (t.kind == FLMKindBus || (t.kind == FLMKindManaged && t.mode == 1)) return t.mixer;
    if (sync) return FLMOwnStrip(model, index);
    return t.kind == FLMKindManaged ? t.mixer : -1;
}

// O(tracks) per call (the model holds the used tracks only); cache the ranks if a profile ever shows it.
int FLMSyncCount(FLMModel *model, int first, int last) {
    int n = 0;
    first = MAX(first, 1);
    last = MIN(last, 500);
    for (int i = first; i <= last; i++) n += ![model track:i].unsync;
    return n;
}

int FLMSyncRank(FLMModel *model, int track) {
    if (track < 1 || track > 500 || [model track:track].unsync) return -1;
    int unsync = 0;
    for (FLMTrack *t in model.tracks) {
        if (t.index >= track) break;
        unsync += t.unsync;
    }
    return track - unsync;
}

int FLMOwnStrip(FLMModel *model, int track) {
    int r = FLMSyncRank(model, track);
    return r >= 1 && r <= model.mixerLast ? r : -1;
}

int FLMStripTrack(FLMModel *model, int strip) {
    if (strip < 1 || strip > model.mixerLast) return 0;
    int k = 0;
    for (FLMTrack *t in model.tracks)
        if (!t.unsync && ++k == strip) return t.index;
    int track = (int)model.tracks.count + strip - k;
    return track <= 500 ? track : 0;
}

static BOOL gSkipAudioClips;  // per-clip render on: an audio clip channel's clips route themselves

void FLMChannelHomesSkipAudioClips(BOOL on) { gSkipAudioClips = on; }

NSDictionary<NSNumber *, NSNumber *> *FLMChannelHomes(FLMModel *model) {
    NSMutableDictionary *homes = [NSMutableDictionary dictionary];
    // channel -> tracks playing it
    NSMutableDictionary<NSNumber *, NSMutableSet *> *on = [NSMutableDictionary dictionary];
    for (FLMTrack *t in model.tracks) {
        // An audio track plays on the insert FL links it to; an unsync one as FL routes.
        if (t.mode == 1 || t.unsync) continue;
        // An instrument track's link and the instruments of the track's sync patterns; without the flags, the one
        // instrument of a track whose clips play only that one. A kit's channels (several on one track) stay put.
        NSArray *channels = t.mode == 3 && t.linkChannel >= 0 ? [@[@(t.linkChannel)] arrayByAddingObjectsFromArray:model.patternFlags ? t.syncInstruments : @[]]
                          : model.patternFlags ? t.syncInstruments : t.instruments.count == 1 ? t.instruments : @[];
        for (NSNumber *c in channels) {
            if ([model.channelType[c] intValue] == 3) continue;  // a layer plays through its children
            if (gSkipAudioClips && [model.channelType[c] intValue] == 4) continue;
            if (!homes[c]) homes[c] = @(t.index);
            if (!on[c]) on[c] = [NSMutableSet set];
            [on[c] addObject:@(t.index)];
        }
    }
    [model.homeOverrides enumerateKeysAndObjectsUsingBlock:^(NSNumber *c, NSNumber *t, BOOL *stop) {
        if ([on[c] containsObject:t]) homes[c] = t;
    }];
    return homes;
}

BOOL FLMInSync(FLMModel *model) {
    __block BOOL ok = YES;
    [FLMChannelHomes(model) enumerateKeysAndObjectsUsingBlock:^(NSNumber *c, NSNumber *t, BOOL *stop) {
        int s = FLMSyncRank(model, t.intValue);
        ok = s >= 1 && s <= model.mixerLast && [model.channelMixer[c] intValue] == s;
        *stop = !ok;
    }];
    return ok;
}

NSIndexSet *FLMSyncLegacyPatterns(FLMModel *model) {
    NSMutableIndexSet *on = [NSMutableIndexSet indexSet];
    for (FLMTrack *t in model.tracks) {
        if (t.mode != 0 || t.unsync || t.instruments.count != 1) continue;
        for (NSNumber *p in t.lanePatterns)
            if ([model.patternInstrument[p] isEqual:t.instruments[0]]) [on addIndex:p.unsignedIntegerValue];
    }
    return on;
}
