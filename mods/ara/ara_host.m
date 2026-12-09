// The ARA host side (ara_host.h): the five host interfaces (audio access, archiving, content access, model updates,
// playback requests) and the document that keeps a plug-in instance's sources, region sequences and regions.
#import "ara_host.h"
#import "ara_vst3.h"
#import "log.h"

#import <stdatomic.h>

@implementation FLMARASourceSpec
@end

@implementation FLMARARegionSpec
- (instancetype)init {
    if ((self = [super init])) _color = -1;
    return self;
}
@end

NSIndexSet *FLMARATracksOfStrip(NSArray<NSArray<NSNumber *> *> *clips, int strip, int (^clipStrip)(int track, int channel)) {
    NSMutableIndexSet *tracks = [NSMutableIndexSet indexSet];
    for (NSArray<NSNumber *> *c in clips)
        if (c[0].intValue > 0 && clipStrip(c[0].intValue, c[1].intValue) == strip) [tracks addIndex:c[0].unsignedIntegerValue];
    return tracks;
}

static ARAColor araColor(int64_t bgr) { return (ARAColor){(bgr & 0xff) / 255.0f, ((bgr >> 8) & 0xff) / 255.0f, ((bgr >> 16) & 0xff) / 255.0f}; }

void FLMARATrimOverlaps(NSMutableArray<FLMARARegionSpec *> *regions) {
    [regions sortUsingComparator:^NSComparisonResult(FLMARARegionSpec *x, FLMARARegionSpec *y) {
        return x.start < y.start ? NSOrderedAscending : x.start > y.start ? NSOrderedDescending : NSOrderedSame;
    }];
    for (NSUInteger k = 0; k + 1 < regions.count; k++) {
        FLMARARegionSpec *a = regions[k], *b = regions[k + 1];
        if (b.start >= a.start + a.duration) continue;
        double kept = MAX(0, b.start - a.start);
        if (a.contentDuration > 0) a.contentDuration *= a.duration > 0 ? kept / a.duration : 0;  // a stretched region keeps its ratio
        a.duration = kept;
        a.flags |= kARAPlaybackTransformationContentBasedFadeAtTail;
        b.flags |= kARAPlaybackTransformationContentBasedFadeAtHead;
    }
    [regions filterUsingPredicate:[NSPredicate predicateWithFormat:@"duration > 0"]];
}

static _Atomic int gAsserts;

// ARA's assert hook: a violation a plug-in reports is logged, never stops FL.
static void ARA_CALL reportViolation(ARAAssertCategory category, const void *argument, const char *diagnosis) {
    atomic_fetch_add(&gAsserts, 1);
    FLMLog(@"ara: API violation reported by the plug-in (category %d, %p): %s", (int)category, argument, diagnosis);
}
static ARAAssertFunction gAssertFunction = reportViolation;

typedef struct {
    _Atomic int64_t served, lowest, highest;
} ReadStats;

// An ARA object of ours: the plug-in's ref and what the host ref points at.
@interface FLMARAObject : NSObject
@property (nonatomic) void *ref;
@property (copy) NSString *name;
@end
@implementation FLMARAObject
@end

@interface FLMARASource : FLMARAObject
@property (strong) FLMARASourceSpec *spec;
@property (strong) FLMARAObject *modification;  // one per source
@property (copy) NSString *analysis;  // "", "started 30%", "done"
@property (nonatomic) ReadStats *reads;
@end
@implementation FLMARASource
- (void)dealloc { free(_reads); }
@end

@interface FLMARARegion : FLMARAObject
@property (strong) FLMARAObject *modification;
@property (copy) NSString *sourceKey;
@property double start, duration, sourceStart, contentDuration;
@property uint32_t flags, clipID;
@property int64_t color;
@end
@implementation FLMARARegion
- (void)take:(FLMARARegionSpec *)r {  // the place and look `r` gives
    self.name = r.name;
    _color = r.color;
    _start = r.start;
    _duration = r.duration;
    _sourceStart = r.sourceStart;
    _contentDuration = r.contentDuration;
    _flags = r.flags;
    _clipID = r.clipID;
}
- (NSArray *)span { return @[@(_start), @(_duration), @(_sourceStart)]; }  // dev: where it plays, as the plug-in has it
@end

@interface FLMARATrack : FLMARAObject
@property BOOL shown;  // given to the editor renderer
@property const void *renderer;  // the instance whose playback renderer holds its regions
@property (copy) NSArray<FLMARARegion *> *regions;  // current
@property (copy) NSArray<FLMARARegion *> *retired;  // replaced by stageTrack, destroyed by retireTrack
@end
@implementation FLMARATrack
@end

// What the plug-in reads through (ara_sample.m: FL's frames in place). readSamples may run on the plug-in's render
// thread: plain C, no locks, no allocation, no Objective-C.
typedef struct {
    bool (*read)(void *, int64_t, int64_t, int, void *const[], bool);
    void *context;
    int channels;
    bool use64;
    ReadStats *reads;
} Reader;

typedef struct {
    ARAContentType type;
    ARAInt32 count;
    ARAContentBarSignature signature;
    ARAContentTempoEntry tempo[];  // count entries
} MusicalReader;

@interface FLMARADocument ()
- (FLMARASource *)sourceForHostRef:(ARAAudioSourceHostRef)ref;
@property (copy) NSData *tempoMap;  // ARAContentTempoEntry[], at least 2
@property int beatsPerBar, beatUnit;
@end

static inline FLMARADocument *docOf(const void *hostRef) { return (__bridge FLMARADocument *)hostRef; }

#pragma mark - audio access (any thread)

static ARAAudioReaderHostRef ARA_CALL createReader(ARAAudioAccessControllerHostRef controller, ARAAudioSourceHostRef source,
                                                   ARABool use64BitSamples) {
    FLMARASource *s = (__bridge FLMARASource *)source;
    if (!s.spec.read) return NULL;
    Reader *r = calloc(1, sizeof(Reader));
    *r = (Reader){s.spec.read, s.spec.readContext, s.spec.channels, use64BitSamples != kARAFalse, s.reads};
    return (ARAAudioReaderHostRef)r;
}

static ARABool ARA_CALL readSamples(ARAAudioAccessControllerHostRef controller, ARAAudioReaderHostRef readerRef,
                                    ARASamplePosition position, ARASampleCount count, void *const buffers[]) {
    const Reader *r = (const Reader *)readerRef;
    if (!r->read(r->context, position, count, r->channels, buffers, r->use64)) return kARAFalse;
    ReadStats *s = r->reads;
    atomic_fetch_add(&s->served, count);
    int64_t low = atomic_load(&s->lowest), high = atomic_load(&s->highest);
    while (position < low && !atomic_compare_exchange_weak(&s->lowest, &low, position)) {}
    while (position + count - 1 > high && !atomic_compare_exchange_weak(&s->highest, &high, position + count - 1)) {}
    return kARATrue;
}

static void ARA_CALL destroyReader(ARAAudioAccessControllerHostRef controller, ARAAudioReaderHostRef reader) { free((void *)reader); }

static const ARAAudioAccessControllerInterface kAudioAccess = {
    ARA_IMPLEMENTED_STRUCT_SIZE(ARAAudioAccessControllerInterface, destroyAudioReader), createReader, readSamples, destroyReader};

#pragma mark - archiving to and from memory

static ARASize ARA_CALL archiveSize(ARAArchivingControllerHostRef controller, ARAArchiveReaderHostRef reader) {
    return ((__bridge NSData *)reader).length;
}

static ARABool ARA_CALL archiveRead(ARAArchivingControllerHostRef controller, ARAArchiveReaderHostRef reader, ARASize position,
                                    ARASize length, ARAByte buffer[]) {
    NSData *data = (__bridge NSData *)reader;
    if (position + length > data.length) return kARAFalse;
    memcpy(buffer, (const uint8_t *)data.bytes + position, length);
    return kARATrue;
}

static ARABool ARA_CALL archiveWrite(ARAArchivingControllerHostRef controller, ARAArchiveWriterHostRef writer, ARASize position,
                                     ARASize length, const ARAByte buffer[]) {
    NSMutableData *data = (__bridge NSMutableData *)writer;
    if (data.length < position + length) data.length = position + length;
    memcpy((uint8_t *)data.mutableBytes + position, buffer, length);
    return kARATrue;
}

static void ARA_CALL archivingProgress(ARAArchivingControllerHostRef controller, float value) {}

static ARAPersistentID ARA_CALL archiveID(ARAArchivingControllerHostRef controller, ARAArchiveReaderHostRef reader) {
    return docOf(controller).factory->documentArchiveID;
}

static const ARAArchivingControllerInterface kArchiving = {
    ARA_IMPLEMENTED_STRUCT_SIZE(ARAArchivingControllerInterface, getDocumentArchiveID), archiveSize, archiveRead, archiveWrite,
    archivingProgress, archivingProgress, archiveID};

#pragma mark - content access: the song's tempo and bar signature

static ARABool ARA_CALL musicalAvailable(ARAContentAccessControllerHostRef controller, ARAMusicalContextHostRef context, ARAContentType type) {
    return (type == kARAContentTypeTempoEntries || type == kARAContentTypeBarSignatures) ? kARATrue : kARAFalse;
}

static ARAContentGrade ARA_CALL musicalGrade(ARAContentAccessControllerHostRef controller, ARAMusicalContextHostRef context, ARAContentType type) {
    return kARAContentGradeAdjusted;
}

static ARAContentReaderHostRef ARA_CALL musicalReader(ARAContentAccessControllerHostRef controller, ARAMusicalContextHostRef context,
                                                     ARAContentType type, const ARAContentTimeRange *range) {
    if (!musicalAvailable(controller, context, type)) return NULL;
    FLMARADocument *doc = docOf(controller);
    NSData *map = doc.tempoMap.length >= 2 * sizeof(ARAContentTempoEntry) ? doc.tempoMap : nil;
    ARAContentTempoEntry fallback[2] = {{0.0, 0.0}, {0.5, 1.0}};  // 120 bpm
    MusicalReader *r = calloc(1, sizeof(MusicalReader) + (map ? map.length : sizeof fallback));
    r->type = type;
    r->count = map ? (ARAInt32)(map.length / sizeof(ARAContentTempoEntry)) : 2;
    memcpy(r->tempo, map ? map.bytes : fallback, map ? map.length : sizeof fallback);
    r->signature = (ARAContentBarSignature){doc.beatsPerBar ?: 4, doc.beatUnit ?: 4, 0.0};
    return (ARAContentReaderHostRef)r;
}

static ARABool ARA_CALL sourceAvailable(ARAContentAccessControllerHostRef controller, ARAAudioSourceHostRef source, ARAContentType type) {
    return kARAFalse;  // FL knows nothing about a sample's notes or tempo
}

static ARAContentGrade ARA_CALL sourceGrade(ARAContentAccessControllerHostRef controller, ARAAudioSourceHostRef source, ARAContentType type) {
    return kARAContentGradeInitial;
}

static ARAContentReaderHostRef ARA_CALL sourceReader(ARAContentAccessControllerHostRef controller, ARAAudioSourceHostRef source,
                                                    ARAContentType type, const ARAContentTimeRange *range) {
    return NULL;
}

static ARAInt32 ARA_CALL readerCount(ARAContentAccessControllerHostRef controller, ARAContentReaderHostRef reader) {
    return ((MusicalReader *)reader)->type == kARAContentTypeTempoEntries ? ((MusicalReader *)reader)->count : 1;
}

static const void *ARA_CALL readerEvent(ARAContentAccessControllerHostRef controller, ARAContentReaderHostRef reader, ARAInt32 index) {
    MusicalReader *r = (MusicalReader *)reader;
    return r->type == kARAContentTypeTempoEntries ? (const void *)&r->tempo[index] : (const void *)&r->signature;
}

static void ARA_CALL readerDestroy(ARAContentAccessControllerHostRef controller, ARAContentReaderHostRef reader) { free((void *)reader); }

static const ARAContentAccessControllerInterface kContentAccess = {
    ARA_IMPLEMENTED_STRUCT_SIZE(ARAContentAccessControllerInterface, destroyContentReader), musicalAvailable, musicalGrade,
    musicalReader, sourceAvailable, sourceGrade, sourceReader, readerCount, readerEvent, readerDestroy};

#pragma mark - model updates and playback requests (logged)

static void ARA_CALL analysisProgress(ARAModelUpdateControllerHostRef controller, ARAAudioSourceHostRef sourceRef,
                                      ARAAnalysisProgressState state, float value) {
    FLMARASource *source = [docOf(controller) sourceForHostRef:sourceRef];
    NSString *what = state == kARAAnalysisProgressStarted ? @"started" : state == kARAAnalysisProgressCompleted ? @"done" : @"at";
    source.analysis = state == kARAAnalysisProgressCompleted ? @"done" : [NSString stringWithFormat:@"%@ %.0f%%", what, 100.0 * value];
    if (state != kARAAnalysisProgressUpdated) FLMLog(@"ara: analysis of %@ %@ (%.0f%%)", source.name, what, 100.0 * value);
}

static _Atomic int gContentChanges;  // the plug-in's content updates of sources and modifications (dev, tests)

static void ARA_CALL sourceChanged(ARAModelUpdateControllerHostRef controller, ARAAudioSourceHostRef source,
                                   const ARAContentTimeRange *range, ARAContentUpdateFlags flags) {
    atomic_fetch_add(&gContentChanges, 1);
    FLMLog(@"ara: content of %@ changed (flags %#x)", [docOf(controller) sourceForHostRef:source].name, (unsigned)flags);
}

static void ARA_CALL modificationChanged(ARAModelUpdateControllerHostRef controller, ARAAudioModificationHostRef modification,
                                         const ARAContentTimeRange *range, ARAContentUpdateFlags flags) {
    atomic_fetch_add(&gContentChanges, 1);
    FLMLog(@"ara: modification %@ changed (flags %#x)", ((__bridge FLMARAObject *)modification).name, (unsigned)flags);
}

static void ARA_CALL regionChanged(ARAModelUpdateControllerHostRef controller, ARAPlaybackRegionHostRef region,
                                   const ARAContentTimeRange *range, ARAContentUpdateFlags flags) {
    FLMLogDebug(@"ara: region %@ changed (flags %#x)", ((__bridge FLMARAObject *)region).name, (unsigned)flags);
}

static void ARA_CALL documentChanged(ARAModelUpdateControllerHostRef controller) {
    FLMLog(@"ara: the plug-in changed its document data");
}

static const ARAModelUpdateControllerInterface kModelUpdate = {
    ARA_IMPLEMENTED_STRUCT_SIZE(ARAModelUpdateControllerInterface, notifyDocumentDataChanged), analysisProgress, sourceChanged,
    modificationChanged, regionChanged, documentChanged};

static void (^gTransport)(NSString *, double, double);

// The plug-in may ask from any thread: FL's transport is driven from the main queue.
static void transport(NSString *action, double a, double b) {
    FLMLog(@"ara: the plug-in asks: %@ %.3f %.3f", action, a, b);
    void (^handler)(NSString *, double, double) = gTransport;
    if (handler) dispatch_async(dispatch_get_main_queue(), ^{ handler(action, a, b); });
}

static void ARA_CALL requestStart(ARAPlaybackControllerHostRef controller) { transport(@"start", 0, 0); }
static void ARA_CALL requestStop(ARAPlaybackControllerHostRef controller) { transport(@"stop", 0, 0); }
static void ARA_CALL requestPosition(ARAPlaybackControllerHostRef controller, ARATimePosition position) { transport(@"locate", position, 0); }
static void ARA_CALL requestCycle(ARAPlaybackControllerHostRef controller, ARATimePosition start, ARATimeDuration duration) {
    transport(@"cycle", start, duration);
}
static void ARA_CALL requestEnableCycle(ARAPlaybackControllerHostRef controller, ARABool enable) {
    transport(enable ? @"cycle_on" : @"cycle_off", 0, 0);
}

static const ARAPlaybackControllerInterface kPlayback = {
    ARA_IMPLEMENTED_STRUCT_SIZE(ARAPlaybackControllerInterface, requestEnableCycle), requestStart, requestStop, requestPosition,
    requestCycle, requestEnableCycle};

#pragma mark - the document

static NSMutableArray<FLMARADocument *> *gDocuments;

static BOOL factoryInUse(const ARAFactory *factory) {
    for (FLMARADocument *d in gDocuments)
        if (d.factory == factory) return YES;
    return NO;
}

static ARAPlaybackRegionProperties regionProperties(FLMARARegionSpec *r, ARARegionSequenceRef sequence, ARAColor *color) {
    *color = araColor(r.color);
    return (ARAPlaybackRegionProperties){.structSize = ARA_IMPLEMENTED_STRUCT_SIZE(ARAPlaybackRegionProperties, color),
                                         .transformationFlags = r.flags,
                                         .startInModificationTime = r.sourceStart, .durationInModificationTime = r.contentDuration ?: r.duration,
                                         .startInPlaybackTime = r.start, .durationInPlaybackTime = r.duration,
                                         .regionSequenceRef = sequence, .name = r.name.UTF8String, .color = r.color >= 0 ? color : NULL};
}

@implementation FLMARADocument {
    ARADocumentControllerHostInstance _host;
    const ARADocumentControllerInstance *_instance;
    const ARADocumentControllerInterface *_ifc;
    void *_context;  // ARAMusicalContextRef
    NSMutableDictionary<NSString *, FLMARASource *> *_sources;
    NSMutableDictionary<NSNumber *, FLMARATrack *> *_tracks;
}

+ (NSArray<FLMARADocument *> *)all { return gDocuments ? [gDocuments copy] : @[]; }
+ (int)contentChanges { return atomic_load(&gContentChanges); }

+ (int)assertCount { return atomic_load(&gAsserts); }
+ (void)setTransport:(void (^)(NSString *, double, double))handler { gTransport = [handler copy]; }


+ (instancetype)documentForFactory:(const ARAFactory *)factory error:(NSString **)error {
    if (!gDocuments) gDocuments = [NSMutableArray array];
    if (factory->lowestSupportedApiGeneration > kARAAPIGeneration_2_0_Final ||
        factory->highestSupportedApiGeneration < kARAAPIGeneration_2_0_Final) {
        if (error) *error = [NSString stringWithFormat:@"%s doesn't support ARA 2.0 final", factory->plugInName];
        return nil;
    }
    FLMARADocument *d = [[self alloc] initWithFactory:factory];
    if (!d) {
        if (error) *error = [NSString stringWithFormat:@"%s made no document controller", factory->plugInName];
        return nil;
    }
    [gDocuments addObject:d];
    return d;
}

- (instancetype)initWithFactory:(const ARAFactory *)factory {
    if (!(self = [super init])) return nil;
    _factory = factory;
    _sources = [NSMutableDictionary dictionary];
    _tracks = [NSMutableDictionary dictionary];
    ARAInterfaceConfiguration config = {ARA_IMPLEMENTED_STRUCT_SIZE(ARAInterfaceConfiguration, assertFunctionAddress),
                                        kARAAPIGeneration_2_0_Final, &gAssertFunction};
    BOOL first = !factoryInUse(factory);  // ARA is initialized once per factory, for all its documents
    if (first) factory->initializeARAWithConfiguration(&config);
    void *me = (__bridge void *)self;
    _host = (ARADocumentControllerHostInstance){ARA_IMPLEMENTED_STRUCT_SIZE(ARADocumentControllerHostInstance, playbackControllerInterface),
                                                me, &kAudioAccess, me, &kArchiving, me, &kContentAccess, me, &kModelUpdate, me, &kPlayback};
    ARADocumentProperties props = {ARA_IMPLEMENTED_STRUCT_SIZE(ARADocumentProperties, name), "FL Studio project"};
    _instance = factory->createDocumentControllerWithDocument(&_host, &props);
    if (!_instance) {
        if (first) factory->uninitializeARA();
        return nil;
    }
    _ifc = _instance->documentControllerInterface;
    _controller = _instance->documentControllerRef;
    FLMLog(@"ara: document controller for %s %s (%s)", factory->plugInName, factory->version, factory->factoryID);
    return self;
}

- (FLMARASource *)sourceForHostRef:(ARAAudioSourceHostRef)ref { return (__bridge FLMARASource *)ref; }

- (void)edit:(void (^)(void))body {
    if (_guard) _guard(body);
    else body();
}

- (const ARAPlugInExtensionInstance *)bind:(void *)component { return FLMARABind(component, _controller); }

- (FLMARASource *)sourceFor:(FLMARASourceSpec *)spec fresh:(NSMutableArray<FLMARASource *> *)fresh {
    FLMARASource *source = _sources[spec.key];
    if (source) return source;
    source = [FLMARASource new];
    source.spec = spec;
    source.name = spec.name;
    source.analysis = @"";
    source.reads = calloc(1, sizeof(ReadStats));
    atomic_store(&source.reads->lowest, INT64_MAX);
    atomic_store(&source.reads->highest, -1);
    ARAAudioSourceProperties props = {ARA_IMPLEMENTED_STRUCT_SIZE(ARAAudioSourceProperties, channelArrangement), spec.name.UTF8String,
                                      spec.key.UTF8String, spec.frames, spec.rate, spec.channels, kARAFalse,
                                      kARAChannelArrangementUndefined, NULL};
    source.ref = _ifc->createAudioSource(_controller, (__bridge void *)source, &props);
    FLMARAObject *modification = [FLMARAObject new];
    modification.name = spec.name;
    NSString *modKey = [@"mod:" stringByAppendingString:spec.key];
    ARAAudioModificationProperties mp = {ARA_IMPLEMENTED_STRUCT_SIZE(ARAAudioModificationProperties, persistentID), spec.name.UTF8String,
                                         modKey.UTF8String};
    modification.ref = _ifc->createAudioModification(_controller, source.ref, (__bridge void *)modification, &mp);
    source.modification = modification;
    _sources[spec.key] = source;
    [fresh addObject:source];
    return source;
}

- (BOOL)stageTrack:(int)track name:(NSString *)name regions:(NSArray<FLMARARegionSpec *> *)regions archive:(NSData *)archive
             error:(NSString **)error {
    [self refreshSources:regions];
    NSMutableArray<FLMARASource *> *fresh = [NSMutableArray array];
    NSMutableArray<FLMARARegion *> *made = [NSMutableArray array];
    __block FLMARATrack *sequence = _tracks[@(track)];
    __block BOOL restored = YES;
    [self edit:^{
        _ifc->beginEditing(_controller);
        if (!_context) {
            ARAMusicalContextProperties props = {ARA_IMPLEMENTED_STRUCT_SIZE(ARAMusicalContextProperties, color), "Song", 0, NULL};
            _context = _ifc->createMusicalContext(_controller, (__bridge void *)self, &props);
        }
        if (!sequence) {
            sequence = [FLMARATrack new];
            sequence.name = name;
            sequence.regions = @[];
            sequence.retired = @[];
            ARARegionSequenceProperties sp = {ARA_IMPLEMENTED_STRUCT_SIZE(ARARegionSequenceProperties, color), name.UTF8String, track, _context, NULL};
            sequence.ref = _ifc->createRegionSequence(_controller, (__bridge void *)sequence, &sp);
            _tracks[@(track)] = sequence;
        }
        for (FLMARARegionSpec *r in regions) {
            FLMARASource *source = [self sourceFor:r.source fresh:fresh];
            FLMARARegion *region = [FLMARARegion new];
            [region take:r];
            region.modification = source.modification;
            region.sourceKey = r.source.key;
            ARAColor color;
            ARAPlaybackRegionProperties rp = regionProperties(r, sequence.ref, &color);
            region.ref = _ifc->createPlaybackRegion(_controller, source.modification.ref, (__bridge void *)region, &rp);
            if (region.ref) [made addObject:region];
        }
        if (archive) restored = _ifc->restoreObjectsFromArchive(_controller, (__bridge void *)archive, NULL) != kARAFalse;
        _ifc->endEditing(_controller);
        for (FLMARASource *s in fresh)
            if (s.spec.read) _ifc->enableAudioSourceSamplesAccess(_controller, s.ref, kARATrue);
    }];
    sequence.retired = [sequence.retired arrayByAddingObjectsFromArray:sequence.regions];
    sequence.regions = made;
    if (archive) FLMLog(@"ara: %@ restored from %lu archived bytes: %@", name, (unsigned long)archive.length, restored ? @"ok" : @"the plug-in reported a failure");
    if (made.count != regions.count && error) *error = [NSString stringWithFormat:@"the plug-in refused %lu regions", regions.count - made.count];
    return made.count == regions.count;
}

- (int)swapTrack:(int)track on:(const ARAPlugInExtensionInstance *)instance {
    FLMARATrack *sequence = _tracks[@(track)];
    if (!sequence || !instance->playbackRendererRef || !instance->playbackRendererInterface) return 0;
    // The editor renderer previews the whole region sequence (as ARA hosts give it what the editor shows; never its
    // regions one by one as well: Melodyne rejects both). Without it, Melodyne with its editor open on the empty
    // sequence crashes on the first region (it reads a null preview object).
    if (instance->editorRendererRef && instance->editorRendererInterface && !sequence.shown) {
        instance->editorRendererInterface->addRegionSequence(instance->editorRendererRef, sequence.ref);
        sequence.shown = YES;
    }
    for (FLMARARegion *r in sequence.retired) instance->playbackRendererInterface->removePlaybackRegion(instance->playbackRendererRef, r.ref);
    for (FLMARARegion *r in sequence.regions) instance->playbackRendererInterface->addPlaybackRegion(instance->playbackRendererRef, r.ref);
    sequence.renderer = instance;
    int rendered = [self renderedOn:instance];
    FLMARARendererRegions(instance, rendered);
    return rendered;
}

- (int)renderedOn:(const void *)instance {
    int n = 0;
    for (FLMARATrack *t in _tracks.allValues) n += t.renderer == instance ? (int)t.regions.count : 0;
    return n;
}

- (void)unassignTrack:(int)track from:(const ARAPlugInExtensionInstance *)instance {
    FLMARATrack *sequence = _tracks[@(track)];
    if (!sequence || !instance->playbackRendererRef || !instance->playbackRendererInterface) return;
    for (FLMARARegion *r in sequence.regions) instance->playbackRendererInterface->removePlaybackRegion(instance->playbackRendererRef, r.ref);
    sequence.renderer = NULL;
    FLMARARendererRegions(instance, [self renderedOn:instance]);
    if (instance->editorRendererRef && instance->editorRendererInterface && sequence.shown) {
        instance->editorRendererInterface->removeRegionSequence(instance->editorRendererRef, sequence.ref);
        sequence.shown = NO;
    }
}

- (BOOL)selectTracks:(NSArray<NSNumber *> *)tracks on:(const ARAPlugInExtensionInstance *)instance {
    if (!instance->editorViewRef || !instance->editorViewInterface) return NO;
    NSMutableData *regionRefs = [NSMutableData data], *sequenceRefs = [NSMutableData data];
    for (NSNumber *key in tracks) {
        FLMARATrack *sequence = _tracks[key];
        if (!sequence) continue;
        ARARegionSequenceRef s = sequence.ref;
        [sequenceRefs appendBytes:&s length:sizeof s];
        for (FLMARARegion *r in sequence.regions) {
            ARAPlaybackRegionRef p = r.ref;
            [regionRefs appendBytes:&p length:sizeof p];
        }
    }
    ARAViewSelection selection = {ARA_IMPLEMENTED_STRUCT_SIZE(ARAViewSelection, timeRange),
                                  regionRefs.length / sizeof(ARAPlaybackRegionRef), regionRefs.bytes,
                                  sequenceRefs.length / sizeof(ARARegionSequenceRef), sequenceRefs.bytes, NULL};
    instance->editorViewInterface->notifySelection(instance->editorViewRef, &selection);
    return YES;
}

- (void)lookTrack:(int)track name:(NSString *)name color:(uint32_t)bgr {
    FLMARATrack *sequence = _tracks[@(track)];
    if (!sequence || !_context) return;
    ARAColor color = {(bgr & 0xff) / 255.0f, ((bgr >> 8) & 0xff) / 255.0f, ((bgr >> 16) & 0xff) / 255.0f};
    ARARegionSequenceProperties sp = {ARA_IMPLEMENTED_STRUCT_SIZE(ARARegionSequenceProperties, color), name.UTF8String, track, _context, &color};
    [self edit:^{
        _ifc->beginEditing(_controller);
        _ifc->updateRegionSequenceProperties(_controller, sequence.ref, &sp);
        _ifc->endEditing(_controller);
        sequence.name = name;
    }];
}

- (void)retireTrack:(int)track {
    FLMARATrack *sequence = _tracks[@(track)];
    if (!sequence.retired.count) return;
    [self edit:^{
        _ifc->beginEditing(_controller);
        for (FLMARARegion *r in sequence.retired) _ifc->destroyPlaybackRegion(_controller, r.ref);
        _ifc->endEditing(_controller);
        sequence.retired = @[];
    }];
}

- (BOOL)hasTrack:(int)track { return _tracks[@(track)] != nil; }

- (int)silenceTrack:(int)track keeping:(NSArray<FLMARARegionSpec *> *)regions {
    FLMARATrack *sequence = _tracks[@(track)];
    __block int silenced = 0;
    [self edit:^{
        for (FLMARARegion *region in sequence.regions) {
            BOOL kept = region.start > FLMARAFarOffset / 2;  // muted or silenced already: far past the song
            for (FLMARARegionSpec *r in regions)
                kept |= [r.source.key isEqual:region.sourceKey] && fabs(r.start - region.start) < 1e-9 && fabs(r.duration - region.duration) < 1e-9 &&
                        fabs(r.sourceStart - region.sourceStart) < 1e-9;
            if (kept) continue;
            if (!silenced++) _ifc->beginEditing(_controller);
            region.start += FLMARAFarOffset;  // as a muted track's regions: an edit in place, heard at once while playing
            ARAColor color = araColor(region.color);
            ARAPlaybackRegionProperties rp = {.structSize = ARA_IMPLEMENTED_STRUCT_SIZE(ARAPlaybackRegionProperties, color),
                                              .transformationFlags = region.flags, .startInModificationTime = region.sourceStart,
                                              .durationInModificationTime = region.contentDuration ?: region.duration,
                                              .startInPlaybackTime = region.start, .durationInPlaybackTime = region.duration,
                                              .regionSequenceRef = sequence.ref, .name = region.name.UTF8String,
                                              .color = region.color >= 0 ? &color : NULL};
            _ifc->updatePlaybackRegionProperties(_controller, region.ref, &rp);
        }
        if (silenced) _ifc->endEditing(_controller);
    }];
    return silenced;
}

- (NSIndexSet *)tracks {
    NSMutableIndexSet *keys = [NSMutableIndexSet indexSet];
    for (NSNumber *k in _tracks) [keys addIndex:k.unsignedIntegerValue];
    return keys;
}

- (BOOL)moveTracks:(NSDictionary<NSNumber *, NSArray<FLMARARegionSpec *> *> *)tracks on:(const ARAPlugInExtensionInstance *)instance {
    NSMutableArray<FLMARARegion *> *left = [NSMutableArray array];
    for (FLMARATrack *t in _tracks.allValues) [left addObjectsFromArray:t.regions];
    NSMapTable<FLMARARegionSpec *, FLMARARegion *> *pair = [NSMapTable strongToStrongObjectsMapTable];
    for (int pass = 0; pass < 2; pass++)  // its own clip's region first, then any of the same source
        for (NSNumber *key in tracks)
            for (FLMARARegionSpec *r in tracks[key]) {
                if ([pair objectForKey:r]) continue;
                for (FLMARARegion *g in left)
                    if ([g.sourceKey isEqual:r.source.key] && (pass || g.clipID == r.clipID)) {
                        [pair setObject:g forKey:r];
                        [left removeObject:g];
                        break;
                    }
            }
    NSUInteger specs = 0;
    for (NSNumber *key in tracks) specs += tracks[key].count;
    if (left.count || pair.count != specs) return NO;
    NSMutableArray<NSNumber *> *fresh = [NSMutableArray array];
    for (NSNumber *key in tracks)
        if (!_tracks[key]) [fresh addObject:key];
    if (fresh.count) {  // the sequences first, shown in the editor renderer before a region goes into them
        [self edit:^{
            _ifc->beginEditing(_controller);
            for (NSNumber *key in fresh) {
                FLMARATrack *sequence = [FLMARATrack new];
                sequence.name = [NSString stringWithFormat:@"Track %@", key];
                sequence.regions = sequence.retired = @[];
                ARARegionSequenceProperties sp = {ARA_IMPLEMENTED_STRUCT_SIZE(ARARegionSequenceProperties, color), sequence.name.UTF8String,
                                                  key.intValue, _context, NULL};
                sequence.ref = _ifc->createRegionSequence(_controller, (__bridge void *)sequence, &sp);
                sequence.renderer = instance;
                _tracks[key] = sequence;
            }
            _ifc->endEditing(_controller);
        }];
        for (NSNumber *key in fresh)
            if (instance->editorRendererRef && instance->editorRendererInterface) {
                instance->editorRendererInterface->addRegionSequence(instance->editorRendererRef, _tracks[key].ref);
                _tracks[key].shown = YES;
            }
    }
    __block BOOL editing = NO;
    [self edit:^{
        for (NSNumber *key in tracks) {
            FLMARATrack *sequence = _tracks[key];
            for (FLMARARegionSpec *r in tracks[key]) {
                FLMARARegion *region = [pair objectForKey:r];
                BOOL here = [_tracks[key].regions containsObject:region];
                if (here && region.start == r.start && region.duration == r.duration && region.sourceStart == r.sourceStart &&
                    region.contentDuration == r.contentDuration && region.flags == r.flags && region.color == r.color && [region.name isEqual:r.name])
                    continue;
                if (!editing) _ifc->beginEditing(_controller);
                editing = YES;
                ARAColor color;
                ARAPlaybackRegionProperties rp = regionProperties(r, sequence.ref, &color);
                _ifc->updatePlaybackRegionProperties(_controller, region.ref, &rp);
                [region take:r];
            }
        }
        if (editing) _ifc->endEditing(_controller);
    }];
    for (NSNumber *key in _tracks) {
        NSMutableArray<FLMARARegion *> *regions = [NSMutableArray array];
        for (FLMARARegionSpec *r in tracks[key]) [regions addObject:[pair objectForKey:r]];
        _tracks[key].regions = regions;
    }
    return YES;
}

- (void)dropTrack:(int)track from:(const ARAPlugInExtensionInstance *)instance {
    FLMARATrack *sequence = _tracks[@(track)];
    if (!sequence || sequence.regions.count || sequence.retired.count) return;
    if (sequence.shown && instance->editorRendererRef && instance->editorRendererInterface)
        instance->editorRendererInterface->removeRegionSequence(instance->editorRendererRef, sequence.ref);
    [self edit:^{
        _ifc->beginEditing(_controller);
        _ifc->destroyRegionSequence(_controller, sequence.ref);
        _ifc->endEditing(_controller);
    }];
    [_tracks removeObjectForKey:@(track)];
}

- (int)refreshSources:(NSArray<FLMARARegionSpec *> *)regions {
    NSMutableArray<FLMARASource *> *moved = [NSMutableArray array];
    for (FLMARARegionSpec *r in regions) {
        FLMARASource *s = _sources[r.source.key];
        if (!s || s.spec.readContext == r.source.readContext || [moved containsObject:s]) continue;
        _ifc->enableAudioSourceSamplesAccess(_controller, s.ref, kARAFalse);  // returns once the plug-in's reads ended
        s.spec = r.source;
        [moved addObject:s];
    }
    if (!moved.count) return 0;
    [self edit:^{
        self->_ifc->beginEditing(self->_controller);
        for (FLMARASource *s in moved) self->_ifc->updateAudioSourceContent(self->_controller, s.ref, NULL, kARAContentUpdateEverythingChanged);
        self->_ifc->endEditing(self->_controller);
        for (FLMARASource *s in moved) self->_ifc->enableAudioSourceSamplesAccess(self->_controller, s.ref, kARATrue);
    }];
    FLMLog(@"ara: %lu sources read FL's new frames", (unsigned long)moved.count);
    return (int)moved.count;
}

- (NSData *)archive {
    NSMutableArray<FLMARASource *> *sources = [NSMutableArray array];
    for (FLMARATrack *t in _tracks.allValues)
        for (FLMARARegion *r in t.regions)
            for (FLMARASource *s in _sources.allValues)
                if (s.modification == r.modification && ![sources containsObject:s]) [sources addObject:s];
    ARAAudioSourceRef sourceRefs[sources.count + 1];
    ARAAudioModificationRef modRefs[sources.count + 1];
    for (NSUInteger i = 0; i < sources.count; i++) {
        sourceRefs[i] = sources[i].ref;
        modRefs[i] = sources[i].modification.ref;
    }
    ARAStoreObjectsFilter filter = {ARA_IMPLEMENTED_STRUCT_SIZE(ARAStoreObjectsFilter, audioModificationRefs), kARATrue, sources.count,
                                    sourceRefs, sources.count, modRefs};
    NSMutableData *archive = [NSMutableData data];
    if (!_ifc->storeObjectsToArchive(_controller, (__bridge void *)archive, &filter)) return nil;
    return archive;
}

- (void)setTempoMap:(NSData *)entries beatsPerBar:(int)beats beatUnit:(int)unit {
    if ([entries isEqual:_tempoMap] && beats == _beatsPerBar && unit == _beatUnit) return;
    self.tempoMap = entries;
    _beatsPerBar = beats;
    _beatUnit = unit;
    if (!_context) return;
    [self edit:^{
        _ifc->beginEditing(_controller);
        _ifc->updateMusicalContextContent(_controller, _context, NULL, kARAContentUpdateEverythingChanged);
        _ifc->endEditing(_controller);
    }];
}

- (BOOL)analysesNotes {
    for (ARASize i = 0; i < _factory->analyzeableContentTypesCount; i++)
        if (_factory->analyzeableContentTypes[i] == kARAContentTypeNotes) return YES;
    return NO;
}

- (int)requestNotes {
    if (![self analysesNotes]) return 0;
    ARAContentType types[1] = {kARAContentTypeNotes};
    int n = 0;
    for (FLMARASource *s in _sources.allValues) {
        _ifc->requestAudioSourceContentAnalysis(_controller, s.ref, 1, types);
        n++;
    }
    return n;
}

- (BOOL)analysisIncomplete {
    for (FLMARASource *s in _sources.allValues)
        if (_ifc->isAudioSourceContentAnalysisIncomplete(_controller, s.ref, kARAContentTypeNotes)) return YES;
    return NO;
}

- (void)idle { _ifc->notifyModelUpdates(_controller); }

- (NSArray<NSDictionary *> *)notes {
    NSMutableArray *out = [NSMutableArray array];
    for (FLMARASource *s in _sources.allValues) {
        NSMutableArray *first = [NSMutableArray array];
        int count = 0;
        if (_ifc->isAudioSourceContentAvailable(_controller, s.ref, kARAContentTypeNotes)) {
            ARAContentReaderRef reader = _ifc->createAudioSourceContentReader(_controller, s.ref, kARAContentTypeNotes, NULL);
            count = _ifc->getContentReaderEventCount(_controller, reader);
            for (int i = 0; i < count && i < 8; i++) {
                const ARAContentNote *n = _ifc->getContentReaderDataForEvent(_controller, reader, i);
                [first addObject:@{@"pitch": @(n->pitchNumber), @"hz": @(n->frequency), @"start": @(n->startPosition),
                                   @"length": @(n->noteDuration), @"volume": @(n->volume)}];
            }
            _ifc->destroyContentReader(_controller, reader);
        }
        [out addObject:@{@"source": s.name, @"key": s.spec.key, @"count": @(count), @"first": first}];
    }
    return out;
}

- (NSDictionary *)stats {
    NSMutableArray *sources = [NSMutableArray array];
    for (FLMARASource *s in _sources.allValues) {
        int64_t low = atomic_load(&s.reads->lowest), high = atomic_load(&s.reads->highest);
        [sources addObject:@{@"name": s.name, @"key": s.spec.key, @"frames": @(s.spec.frames), @"rate": @(s.spec.rate),
                             @"channels": @(s.spec.channels), @"served": @(atomic_load(&s.reads->served)),
                             @"lowest": low == INT64_MAX ? NSNull.null : @(low), @"highest": high < 0 ? NSNull.null : @(high),
                             @"analysis": s.analysis ?: @""}];
    }
    NSMutableArray *tracks = [NSMutableArray array];
    for (NSNumber *t in _tracks)
        [tracks addObject:@{@"track": t, @"regions": @(_tracks[t].regions.count), @"name": _tracks[t].name ?: @"",
                            @"first_region": _tracks[t].regions.firstObject.name ?: @"",
                            @"spans": [_tracks[t].regions valueForKey:@"span"]}];
    NSUInteger entries = _tempoMap.length / sizeof(ARAContentTempoEntry);
    const ARAContentTempoEntry *e = _tempoMap.bytes;
    return @{@"plugin": @(_factory->plugInName), @"sources": sources, @"tracks": tracks, @"tempo_entries": @(entries),
             @"factory_transformations": @(_factory->supportedPlaybackTransformationFlags), @"factory_version": @(_factory->version),
             @"first_bpm": entries >= 2 ? @(60.0 / (e[1].timePosition - e[0].timePosition)) : NSNull.null,
             @"signature": [NSString stringWithFormat:@"%d/%d", _beatsPerBar ?: 4, _beatUnit ?: 4]};
}

- (void)requestFromPlugIn:(NSString *)action at:(double)seconds {  // dev: the plug-in's side of the playback controller
    if ([action isEqual:@"start"]) requestStart((__bridge void *)self);
    else if ([action isEqual:@"stop"]) requestStop((__bridge void *)self);
    else if ([action isEqual:@"locate"]) requestPosition((__bridge void *)self, seconds);
}

- (void)destroy {
    for (FLMARASource *s in _sources.allValues) _ifc->enableAudioSourceSamplesAccess(_controller, s.ref, kARAFalse);
    _ifc->beginEditing(_controller);
    for (FLMARATrack *t in _tracks.allValues) {
        for (FLMARARegion *r in [t.regions arrayByAddingObjectsFromArray:t.retired]) _ifc->destroyPlaybackRegion(_controller, r.ref);
        _ifc->destroyRegionSequence(_controller, t.ref);
    }
    for (FLMARASource *s in _sources.allValues) {
        _ifc->destroyAudioModification(_controller, s.modification.ref);
        _ifc->destroyAudioSource(_controller, s.ref);
    }
    if (_context) _ifc->destroyMusicalContext(_controller, _context);
    _ifc->endEditing(_controller);
    _ifc->destroyDocumentController(_controller);
    [_tracks removeAllObjects];
    [_sources removeAllObjects];
    [gDocuments removeObject:self];
    if (!factoryInUse(_factory)) _factory->uninitializeARA();
}

@end
