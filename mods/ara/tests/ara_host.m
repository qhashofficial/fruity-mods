// Offline test of the ARA module's host side against Celemony's ARATestPlugIn: the proxy factory, the one-shot wrap of
// initialize and the binding, one track's regions, note analysis and rendering through IAudioProcessor. No FL, no MIDI
// ports. Usage: build/test/ara_host <ARATestPlugIn.vst3>; run by `make test-ara`. Prints PASS/FAIL lines; exit status =
// number of failures.
#import <AppKit/AppKit.h>
#import <pthread.h>
#import <mach/mach_time.h>
#import <stdatomic.h>
#import <mach/thread_act.h>
#import <mach/thread_policy.h>
#import "ara_host.h"
#import "ara_vst3.h"
#import "ara_sample.h"
#import "ara_state.h"

static int failures;

void check(BOOL ok, NSString *what);
FLMARASourceSpec *testSource(void);
void auTests(void);

void check(BOOL ok, NSString *what) {
    printf("%s %s\n", ok ? "PASS" : "FAIL", what.UTF8String);
    if (!ok) failures++;
}

// The VST3 structs the test fills (ivstaudioprocessor.h, ivstprocesscontext.h; natural alignment on macOS).
typedef struct { int32_t numChannels; uint64_t silenceFlags; float **channelBuffers32; } AudioBusBuffers;
typedef struct { int32_t processMode, symbolicSampleSize, maxSamplesPerBlock; double sampleRate; } ProcessSetup;
typedef struct {
    uint32_t state;
    double sampleRate;
    int64_t projectTimeSamples, systemTime, continousTimeSamples;
    double projectTimeMusic, barPositionMusic, cycleStartMusic, cycleEndMusic, tempo;
    int32_t timeSigNumerator, timeSigDenominator;
    uint8_t keyNote, rootNote;
    int16_t chordMask;
    int32_t smpteOffsetSubframes;
    uint32_t framesPerSecond, frameRateFlags;
    int32_t samplesToNextClock;
} ProcessContext;
typedef struct {
    int32_t processMode, symbolicSampleSize, numSamples, numInputs, numOutputs;
    AudioBusBuffers *inputs, *outputs;
    void *inputParameterChanges, *outputParameterChanges, *inputEvents, *outputEvents;
    ProcessContext *processContext;
} ProcessData;
_Static_assert(sizeof(ProcessContext) == 112, "ProcessContext layout");
_Static_assert(sizeof(ProcessData) == 80, "ProcessData layout");

static inline void **vt(void *object) { return *(void ***)object; }

enum { kRate = 44100, kBlock = 512, kFrames = 2 * kRate };

// FL's TWAVSample as the reader sees it: channels u8 +0x78, format u8 +0x79 (1: 32-bit float), frame shift +0x7c,
// frames s64 +0x98, interleaved frames at +0x90; FL's range reader stood in for by pointer arithmetic.
static void rangeInit(void *range) { memset(range, 0, 32); }
static const uint8_t *rangePointer(void *range, void *sample, int64_t first, int64_t last) {
    return *(uint8_t **)((uint8_t *)sample + 0x90) + (first << *(int32_t *)((uint8_t *)sample + 0x7c));
}
static void rangeDone(void *range) {}
static const uint8_t kFormatBytes[6] = {2, 4, 8, 1, 2, 3};
static NSMutableDictionary<NSString *, NSData *> *gReference;  // per source key: what it must render, channel after channel

static void *flSample(int format) {
    uint8_t *sample = calloc(1, 0x100);
    int bps = kFormatBytes[format];
    uint8_t *data = calloc((size_t)kFrames, 2 * (size_t)bps);
    for (int i = 0; i < kFrames; i++) {
        float v[2] = {0.5f * (float)sin(2 * M_PI * 440.0 * i / kRate), (float)(i % 1000) / 1000.0f - 0.5f};
        for (int c = 0; c < 2; c++) {
            if (format == 1) memcpy(data + (size_t)(2 * i + c) * 4, &v[c], 4);
            else *(int16_t *)(data + (size_t)(2 * i + c) * 2) = (int16_t)lrintf(v[c] * 32767.0f);
        }
    }
    sample[0x78] = 2;
    sample[0x79] = (uint8_t)format;
    *(int32_t *)(sample + 0x7c) = bps == 4 ? 3 : 2;
    *(uint8_t **)(sample + 0x90) = data;
    *(int64_t *)(sample + 0x98) = kFrames;
    return sample;
}

FLMARASourceSpec *testSource(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        FLMARASampleLayout layout = {rangeInit, rangePointer, rangeDone, kFormatBytes, 0x78, 0x79, 0x98};
        FLMARASampleSetLayout(&layout);
        gReference = [NSMutableDictionary dictionary];
    });
    FLMARASourceSpec *spec = [FLMARASourceSpec new];
    spec.key = @"src:test";
    spec.name = @"test tone";
    spec.rate = kRate;
    spec.channels = 2;
    spec.frames = kFrames;
    void *sample = flSample(1);
    spec.origin = sample;
    spec.read = FLMARASampleRead;
    spec.readContext = FLMARASampleServe(sample);
    NSMutableData *reference = [NSMutableData dataWithLength:2 * kFrames * sizeof(float)];
    float *ref = reference.mutableBytes;
    float *planar[2] = {ref, ref + kFrames};
    FLMARASampleRead(spec.readContext, 0, kFrames, 2, (void *const *)planar, false);
    gReference[spec.key] = reference;
    return spec;
}

// Renders 2.5 s and compares with the regions' source samples at their song times (apart), silence elsewhere.
static void renderAll(void *processor, NSArray<FLMARARegionSpec *> *regions, NSString *what) {
    float inL[kBlock] = {0}, inR[kBlock] = {0}, outL[kBlock], outR[kBlock];
    float *in[2] = {inL, inR}, *out[2] = {outL, outR};
    double worst = 0, energyInside = 0, energyOutside = 0;
    for (int64_t pos = 0; pos < (int64_t)(2.5 * kRate); pos += kBlock) {
        AudioBusBuffers inputs = {2, 0, in}, outputs = {2, 0, out};
        ProcessContext context = {.state = 2 /* playing */, .sampleRate = kRate, .projectTimeSamples = pos, .tempo = 120};
        ProcessData data = {0, 0, kBlock, 1, 1, &inputs, &outputs, NULL, NULL, NULL, NULL, &context};
        ((int32_t (*)(void *, ProcessData *))vt(processor)[9])(processor, &data);
        for (int i = 0; i < kBlock; i++) {
            int64_t p = pos + i, first = 0, offset = 0;
            const float *src = NULL;
            for (FLMARARegionSpec *r in regions)
                if (p >= llround(r.start * kRate) && p < llround(r.start * kRate) + llround(r.duration * kRate)) {
                    src = gReference[r.source.key].bytes;
                    first = llround(r.start * kRate);
                    offset = llround(r.sourceStart * kRate);
                }
            BOOL inside = src != NULL;
            for (int c = 0; c < 2; c++) {
                double want = inside ? src[(int64_t)c * kFrames + p - first + offset] : 0.0;
                worst = MAX(worst, fabs(out[c][i] - want));
                if (inside) energyInside += out[c][i] * out[c][i];
                else energyOutside += out[c][i] * out[c][i];
            }
        }
    }
    check(worst < 1e-6 && energyInside > 1 && energyOutside == 0, [NSString stringWithFormat:@"%@ (worst %.2g)", what, worst]);
}

static void render(void *processor, FLMARARegionSpec *region, NSString *what) { renderAll(processor, @[region], what); }

// Which Playlist tracks a plug-in on a strip takes, through the clip strip FLMClipStrip gives: a strip rule's answer
// when it has one (Sync: track N on strip N), else the clip's channel's target (FL's own routing).
static void stripTests(void) {
    NSArray *clips = @[@[@3, @10], @[@5, @10], @[@5, @11], @[@7, @12]];
    NSDictionary *targets = @{@10: @4, @11: @4, @12: @6};
    NSIndexSet *(^of)(int, int (^)(int)) = ^NSIndexSet *(int strip, int (^rule)(int)) {
        return FLMARATracksOfStrip(clips, strip, ^int(int track, int channel) {  // as FLMClipStrip decides
            int s = rule ? rule(track) : -1;
            return s > 0 ? s : [targets[@(channel)] intValue];
        });
    };
    NSMutableIndexSet *three5 = [NSMutableIndexSet indexSetWithIndex:3];
    [three5 addIndex:5];
    check([of(4, nil) isEqual:three5] && [of(6, nil) isEqual:[NSIndexSet indexSetWithIndex:7]] && of(9, nil).count == 0,
          @"strips without a rule: strip 4 takes tracks 3 and 5 (their channels play there), strip 6 track 7, strip 9 none");
    int (^sync)(int) = ^int(int track) { return track; };
    check([of(5, sync) isEqual:[NSIndexSet indexSetWithIndex:5]] && of(4, sync).count == 0,
          @"strips with Sync's rule (track N on strip N): strip 5 takes track 5 alone, strip 4 none whatever the channels' targets");
    int (^partial)(int) = ^int(int track) { return track == 7 ? -1 : track; };
    check([of(6, partial) isEqual:[NSIndexSet indexSetWithIndex:7]], @"a rule without a strip for track 7: its clips play on their channel's target, strip 6");

    // The saved chunk: tracks and archive read back; an older chunk (one track) still read; an unknown one refused.
    NSData *archive = [@"archive" dataUsingEncoding:NSUTF8StringEncoding], *got = nil;
    NSIndexSet *tracks = nil;
    check(FLMARAChunkRead(FLMARAChunkMake(three5, archive), &tracks, &got) && [tracks isEqual:three5] && [got isEqual:archive],
          @"chunk: tracks 3 and 5 and the archive saved and read back");
    check(FLMARAChunkRead(FLMARAChunkMake([NSIndexSet indexSet], [NSData data]), &tracks, &got) && !tracks.count && !got,
          @"chunk: a plug-in no clip played through yet saved with no tracks, bound again at load");
    int32_t old[3] = {1, 39, 0x41524121};
    check(FLMARAChunkRead([NSData dataWithBytes:old length:sizeof old], &tracks, &got) && [tracks isEqual:[NSIndexSet indexSetWithIndex:39]] &&
              got.length == 4, @"chunk: version 1 (one track) read");
    int32_t bad[3] = {2, 5, 1};
    check(!FLMARAChunkRead([NSData dataWithBytes:bad length:sizeof bad], &tracks, &got) &&
              !FLMARAChunkRead([NSData dataWithBytes:(int32_t[]){3, 1} length:8], &tracks, &got),
          @"chunk: a short or unknown one refused");
}

// The overlap model for plug-ins with content-based fades: pure region math, no plug-in needed.
static void trimTests(void) {
    FLMARARegionSpec *(^spec)(double, double, double) = ^(double start, double duration, double content) {
        FLMARARegionSpec *r = [FLMARARegionSpec new];
        r.start = start;
        r.duration = duration;
        r.contentDuration = content;
        return r;
    };
    double rate = 44100;
    FLMARARegionSpec *a = spec(10000 / rate, 30000 / rate, 0), *b = spec(26461 / rate, 20000 / rate, 0), *c = spec(90000 / rate, 1000 / rate, 0);
    FLMARARegionSpec *s = spec(0, 44100 / rate, 22050 / rate), *t = spec(11025 / rate, 1000 / rate, 0);  // s stretched x2
    FLMARARegionSpec *same = spec(200000 / rate, 1000 / rate, 0), *later = spec(200000 / rate, 3000 / rate, 0);
    NSMutableArray *regions = [@[c, b, a, same, later] mutableCopy];
    FLMARATrimOverlaps(regions);
    NSMutableArray *stretched = [@[t, s] mutableCopy];  // apart from the others: s is cut by t only
    FLMARATrimOverlaps(stretched);
    check(llround(a.duration * rate) == 16461 && (a.flags & kARAPlaybackTransformationContentBasedFadeAtTail) &&
              (b.flags & kARAPlaybackTransformationContentBasedFadeAtHead) && llround(b.start * rate) == 26461,
          @"overlap: the earlier region ends on the later one's first sample, fades at the cut on both sides");
    check(c.flags == 0 && llround(c.duration * rate) == 1000, @"a region that overlaps nothing is untouched");
    check(llround(s.duration * rate) == 11025 && llround(s.contentDuration * rate) == 5513, @"a stretched region keeps its ratio when cut");
    check(![regions containsObject:same] && [regions containsObject:later], @"a region another starts with is dropped (the later one plays)");
    check([regions indexOfObject:a] < [regions indexOfObject:b], @"regions in song order");
}

// ARA_DRAIN's audio threads: FL's real-time audio thread, a plug-in's process called block after block in real time
// under the engine lock the main thread also takes.
typedef struct {
    void *processor;
    unsigned seed;
    _Atomic uint64_t callStart;  // mach time while inside process, 0 outside
    _Atomic int64_t blocks, slow;  // calls, calls over 5 ms
    _Atomic double worstMs;
    volatile int stop;
    BOOL parallel;  // processed beside the engine lock (FL's mixer threads run inserts of different tracks at once)
} Player;
static pthread_mutex_t gEngine = PTHREAD_MUTEX_INITIALIZER;

static void *play(void *arg) {
    Player *p = arg;
    mach_timebase_info_data_t tb;
    mach_timebase_info(&tb);
    double perMs = 1e6 * tb.denom / tb.numer;
    thread_time_constraint_policy_data_t rt = {(uint32_t)(10 * perMs), (uint32_t)(2 * perMs), (uint32_t)(10 * perMs), 1};
    thread_policy_set(pthread_mach_thread_np(pthread_self()), THREAD_TIME_CONSTRAINT_POLICY, (thread_policy_t)&rt,
                      THREAD_TIME_CONSTRAINT_POLICY_COUNT);
    const double rate = 48000;
    float inL[1024] = {0}, inR[1024] = {0}, oL[1024], oR[1024];
    float *in[2] = {inL, inR}, *out[2] = {oL, oR};
    int64_t pos = 0;
    uint64_t next = mach_absolute_time();
    while (!p->stop) {
        int n = 64 + rand_r(&p->seed) % 961;
        AudioBusBuffers inputs = {2, 0, in}, outputs = {2, 0, out};
        // ARA_TRANSPORT: "play" (default: the song loops every 2.5 s), "stop" (FL stopped: still processing, the song
        // position held at 1 s) or "jump" (playing, the position somewhere else every block).
        const char *transport = getenv("ARA_TRANSPORT") ?: "play";
        BOOL stopped = strcmp(transport, "stop") == 0;
        int64_t song = stopped ? (int64_t)rate : strcmp(transport, "jump") == 0 ? rand_r(&p->seed) % (int64_t)(2.5 * rate)
                                                                                 : pos % (int64_t)(2.5 * rate);
        ProcessContext context = {.state = stopped ? 0 : 2, .sampleRate = rate, .projectTimeSamples = song, .tempo = 120};
        ProcessData data = {0, 0, n, 1, 1, &inputs, &outputs, NULL, NULL, NULL, NULL, &context};
        if (!p->parallel) pthread_mutex_lock(&gEngine);
        uint64_t t0 = mach_absolute_time();
        atomic_store(&p->callStart, t0);
        ((int32_t (*)(void *, ProcessData *))vt(p->processor)[9])(p->processor, &data);
        atomic_store(&p->callStart, 0);
        double ms = (mach_absolute_time() - t0) / perMs;
        if (!p->parallel) pthread_mutex_unlock(&gEngine);
        if (ms > atomic_load(&p->worstMs)) atomic_store(&p->worstMs, ms);
        if (ms > 5) atomic_fetch_add(&p->slow, 1);
        atomic_fetch_add(&p->blocks, 1);
        pos += n;
        next += (uint64_t)(n / rate * 1000 * perMs);
        mach_wait_until(next);
    }
    return NULL;
}

#define B4(x) (uint8_t)((x) >> 24), (uint8_t)((x) >> 16), (uint8_t)((x) >> 8), (uint8_t)(x)
static const uint8_t kIEditController[16] = {B4(0xDCD7BBE3u), B4(0x7742448Du), B4(0xA874AACCu), B4(0x979C759Eu)};
static const uint8_t kIConnectionPoint[16] = {B4(0x70A4156Fu), B4(0x6E6E4026u), B4(0x989148BFu), B4(0xAA60D8D1u)};

// The plug-in's editor (its edit controller's view, which shows the ARA editor) in a small window of its own.
static void openEditor(void *factory, void *component, int index) {
    void *controller = NULL;
    if (FLMVst3QueryInterface(component, kIEditController, &controller) != 0 || !controller) {
        uint8_t cid[16];
        if (((int32_t (*)(void *, uint8_t *))vt(component)[5])(component, cid) != 0) return;
        ((int32_t (*)(void *, const void *, const void *, void **))vt(factory)[6])(factory, cid, kIEditController, &controller);
        if (!controller) return;
        ((int32_t (*)(void *, void *))vt(controller)[3])(controller, NULL);
        void *a = NULL, *b = NULL;
        FLMVst3QueryInterface(component, kIConnectionPoint, &a);
        FLMVst3QueryInterface(controller, kIConnectionPoint, &b);
        if (a && b) {
            ((int32_t (*)(void *, void *))vt(a)[3])(a, b);
            ((int32_t (*)(void *, void *))vt(b)[3])(b, a);
        }
    }
    void *view = ((void *(*)(void *, const char *))vt(controller)[17])(controller, "editor");
    if (!view) {
        printf("editor %d: no view\n", index);
        return;
    }
    struct { int32_t left, top, right, bottom; } size = {0, 0, 800, 500};
    ((int32_t (*)(void *, void *))vt(view)[9])(view, &size);
    NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(40 + 60 * index, 40 + 60 * index, size.right - size.left, size.bottom - size.top)
                                              styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
    w.releasedWhenClosed = NO;
    w.title = [NSString stringWithFormat:@"ARA drain test %d", index];
    [w orderFront:nil];
    printf("editor %d: attached %d\n", index, ((int32_t (*)(void *, void *, const char *))vt(view)[4])(view, (__bridge void *)w.contentView, "NSView"));
    CFBridgingRetain(w);
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        FLMARAVst3Start();
        trimTests();
        stripTests();
        if (argc < 2) {
            printf("FAIL usage: ara_host <ARATestPlugIn.vst3>\n");
            return 1;
        }
        NSURL *url = [NSURL fileURLWithPath:@(argv[1])];
        CFBundleRef bundle = CFBundleCreate(NULL, (__bridge CFURLRef)url);
        check(bundle && CFBundleLoadExecutable(bundle), @"the plug-in's bundle loads");
        if (failures) return failures;
        BOOL (*entry)(CFBundleRef) = CFBundleGetFunctionPointerForName(bundle, CFSTR("bundleEntry"));
        BOOL (*bundleExit)(void) = CFBundleGetFunctionPointerForName(bundle, CFSTR("bundleExit"));
        void *(*getFactory)(void) = CFBundleGetFunctionPointerForName(bundle, CFSTR("GetPluginFactory"));
        check(entry && getFactory && entry(bundle), @"bundleEntry");
        void *factory = getFactory();
        check(factory && FLMARAFactoryHasARA(factory), @"the factory offers an ARA main factory class");

        void *proxy = FLMARAWrapFactory(factory);
        check(proxy && FLMARAIsProxy(proxy) && !FLMARAIsProxy(factory), @"proxy factory made");
        void *again = NULL;
        static const uint8_t kFactory2[16] = {0x00, 0x07, 0xB6, 0x50, 0xF2, 0x4B, 0x4C, 0x0B, 0xA4, 0x64, 0xED, 0xB9, 0xF0, 0x0B, 0x2A, 0xBB};
        check(FLMVst3QueryInterface(proxy, kFactory2, &again) == 0 && again == proxy, @"the proxy answers IPluginFactory2 itself");
        if (again) FLMVst3Release(again);

        struct { uint8_t cid[16]; int32_t cardinality; char category[32]; char name[64]; } info;
        int32_t classes = ((int32_t (*)(void *))vt(proxy)[4])(proxy);
        BOOL found = NO;
        for (int32_t i = 0; i < classes && !found; i++) {
            memset(&info, 0, sizeof info);
            ((int32_t (*)(void *, int32_t, void *))vt(proxy)[5])(proxy, i, &info);
            found = strcmp(info.category, "Audio Module Class") == 0;
        }
        check(found, [NSString stringWithFormat:@"audio class through the proxy: %s", info.name]);

        // Created while nothing is armed: stays plain, no vtable change.
        void *plain = NULL;
        ((int32_t (*)(void *, const void *, const void *, void **))vt(proxy)[6])(proxy, info.cid, FLMIIDComponent, &plain);
        void **plainVt = plain ? vt(plain) : NULL;
        check(plain && FLMVst3Initialize(plain, NULL) == 0 && vt(plain) == plainVt, @"unarmed: the component is left alone");
        if (plain) {
            ((int32_t (*)(void *))vt(plain)[4])(plain);  // terminate
            FLMVst3Release(plain);
        }

        __block const ARAPlugInExtensionInstance *bound = NULL;
        __block FLMARADocument *doc = nil;
        FLMARASetPending(^(void *component, FLMARAFormat f) {
            const ARAFactory *araFactory = FLMARAComponentFactory(component);
            NSString *error = nil;
            doc = araFactory ? [FLMARADocument documentForFactory:araFactory error:&error] : nil;
            bound = [doc bind:component];
            if (!bound) printf("bind failed: %s\n", (error ?: @"no extension").UTF8String);
        });
        void *component = NULL;
        ((int32_t (*)(void *, const void *, const void *, void **))vt(proxy)[6])(proxy, info.cid, FLMIIDComponent, &component);
        check(component != NULL, @"component created through the proxy");
        if (!component) return failures;
        void **wrapped = vt(component);
        check(FLMVst3Initialize(component, NULL) == 0, @"initialize through the wrapped vtable");
        check(vt(component) == wrapped && wrapped[3] != NULL, @"initialize back to the plug-in's own in the kept vtable copy");
        check(bound != NULL && !FLMARAPending(), @"bound with all roles right after initialize, the arming used up");
        check(bound && bound->playbackRendererRef != NULL, @"the instance is a playback renderer");
        check(FLMARARendererEmpty(component), @"a fresh playback renderer counts as empty (FL's calls answered with silence)");

        // ARA_MOVE=<shift seconds>: FL's time drag while playing. An audio thread plays in real time (512-frame
        // blocks); at 1.0 s song time the region moves by the shift (moveTrack: its playback start only, the plug-in
        // active). The output after the move is compared with the source at the new place: how many frames until it
        // matches (the gap). ARA_MOVE_IDLE=<ms>: the host's notifyModelUpdates (idle) every that many ms (0: never), as
        // FL's tick would.
        if (getenv("ARA_MOVE")) {
            double shift = atof(getenv("ARA_MOVE")), idleMs = getenv("ARA_MOVE_IDLE") ? atof(getenv("ARA_MOVE_IDLE")) : 500;
            void *processor = NULL;
            FLMVst3QueryInterface(component, FLMIIDAudioProcessor, &processor);
            uint64_t stereo = 3;
            ((int32_t (*)(void *, uint64_t *, int32_t, uint64_t *, int32_t))vt(processor)[3])(processor, &stereo, 1, &stereo, 1);
            ((int32_t (*)(void *, int32_t, int32_t, int32_t, uint8_t))vt(component)[10])(component, 0, 0, 0, 1);
            ((int32_t (*)(void *, int32_t, int32_t, int32_t, uint8_t))vt(component)[10])(component, 0, 1, 0, 1);
            ProcessSetup setup = {0, 0, kBlock, kRate};
            ((int32_t (*)(void *, ProcessSetup *))vt(processor)[7])(processor, &setup);
            FLMARARegionSpec *clip = [FLMARARegionSpec new];
            clip.source = testSource();
            clip.name = @"clip";
            clip.start = 0.5;
            clip.duration = 1.5;
            NSString *e = nil;
            if (getenv("ARA_MOVE_GATED")) FLMARAGateInstall(component);
            [doc stageTrack:7 name:@"Track" regions:@[clip] archive:nil error:&e];
            [doc swapTrack:7 on:bound];
            FLMVst3SetActive(component, YES);
            FLMVst3SetProcessing(processor, YES);
            for (int i = 0; i < 1000 && [doc analysisIncomplete]; i++) {  // Melodyne analyses before it renders
                [doc idle];
                [NSThread sleepForTimeInterval:0.01];
            }
            int64_t total = (int64_t)(2.5 * kRate);
            float *outL = calloc((size_t)total + kBlock, sizeof(float));
            static _Atomic int64_t played;
            static _Atomic int kick;  // ARA_MOVE_KICK: 1 a dummy call elsewhere in the song, 2 a dummy call stopped, before the next block
            atomic_store(&played, 0);
            atomic_store(&kick, 0);
            int kickMode = getenv("ARA_MOVE_KICK") ? atoi(getenv("ARA_MOVE_KICK")) : 0;
            dispatch_semaphore_t done = dispatch_semaphore_create(0);
            dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0), ^{  // FL's audio thread, in real time
                float inL[kBlock] = {0}, inR[kBlock] = {0}, oR[kBlock];
                for (int64_t pos = 0; pos < total; pos += kBlock) {
                    float *in[2] = {inL, inR}, *out[2] = {outL + pos, oR};
                    int k = atomic_exchange(&kick, 0);
                    if (k) {  // the renderer told to start over at this block (its output discarded)
                        float scratchL[kBlock], scratchR[kBlock];
                        float *scratch[2] = {scratchL, scratchR};
                        AudioBusBuffers ki = {2, 0, in}, ko = {2, 0, scratch};
                        ProcessContext kc = {.state = k == 2 ? 0 : 2, .sampleRate = kRate, .projectTimeSamples = k == 2 ? pos : pos + 10 * kRate, .tempo = 120};
                        ProcessData kd = {0, 0, 1, 1, 1, &ki, &ko, NULL, NULL, NULL, NULL, &kc};
                        ((int32_t (*)(void *, ProcessData *))vt(processor)[9])(processor, &kd);
                    }
                    AudioBusBuffers inputs = {2, 0, in}, outputs = {2, 0, out};
                    ProcessContext context = {.state = 2, .sampleRate = kRate, .projectTimeSamples = pos, .tempo = 120};
                    ProcessData data = {0, 0, kBlock, 1, 1, &inputs, &outputs, NULL, NULL, NULL, NULL, &context};
                    ((int32_t (*)(void *, ProcessData *))vt(processor)[9])(processor, &data);
                    atomic_store(&played, pos + kBlock);
                    usleep((useconds_t)(kBlock * 1e6 / kRate));
                }
                dispatch_semaphore_signal(done);
            });
            CFAbsoluteTime lastIdle = CFAbsoluteTimeGetCurrent();
            BOOL moved = NO;
            int64_t movedAt = 0;
            while (dispatch_semaphore_wait(done, DISPATCH_TIME_NOW)) {
                if (!moved && atomic_load(&played) >= kRate) {  // 1.0 s: FL's drop
                    clip.start = 0.5 + shift;
                    [doc moveTracks:@{@7: @[clip]} on:bound];
                    if (getenv("ARA_MOVE_GATED")) FLMARAGateRelocate(component);  // the mod's own way, through its gate
                    atomic_store(&kick, kickMode);
                    movedAt = atomic_load(&played);
                    moved = YES;
                }
                if (idleMs > 0 && (CFAbsoluteTimeGetCurrent() - lastIdle) * 1000 >= idleMs) {
                    [doc idle];
                    lastIdle = CFAbsoluteTimeGetCurrent();
                }
                usleep(1000);
            }
            const float *src = gReference[clip.source.key].bytes;
            int64_t first = llround(clip.start * kRate), last = llround((clip.start + clip.duration) * kRate);
            int64_t wrong = 0, lastWrong = movedAt, silent = 0;
            for (int64_t p = movedAt; p < MIN(last, total); p++) {  // the moved region from the move on
                int64_t at = p - first;
                float want = at >= 0 && at < kFrames ? src[at] : 0;
                if (fabs(outL[p] - want) >= 1e-3) {
                    wrong++;
                    lastWrong = p;
                    silent += fabs(outL[p]) < 1e-6;
                }
            }
            printf("move: kick %d, shift %.3f s at frame %lld, idle every %.0f ms: %lld wrong frames (%lld silent), the last %.1f ms after the move\n",
                   kickMode, shift, movedAt, idleMs, wrong, silent, (lastWrong - movedAt) * 1000.0 / kRate);
            check(lastWrong - movedAt <= kBlock, @"move: the moved region plays from its new place within a block");
            fflush(stdout);
            _exit(failures);
        }

        // ARA_RENDER=<seconds>: a 44.1 kHz source rendered at ARA_RATE (default 48000) in blocks of varying size
        // (64…1024, as FL may call), timed per block, with a second thread processing as FL's audio thread does when
        // ARA_THREAD=1 and the region swapped in under a lock halfway (deactivated around it); the sine channel is
        // checked for jumps.
        if (getenv("ARA_RENDER")) {
            double seconds = atof(getenv("ARA_RENDER")), rate = getenv("ARA_RATE") ? atof(getenv("ARA_RATE")) : 48000;
            void *processor = NULL;
            FLMVst3QueryInterface(component, FLMIIDAudioProcessor, &processor);
            uint64_t stereo = 3;
            ((int32_t (*)(void *, uint64_t *, int32_t, uint64_t *, int32_t))vt(processor)[3])(processor, &stereo, 1, &stereo, 1);
            ((int32_t (*)(void *, int32_t, int32_t, int32_t, uint8_t))vt(component)[10])(component, 0, 0, 0, 1);
            ((int32_t (*)(void *, int32_t, int32_t, int32_t, uint8_t))vt(component)[10])(component, 0, 1, 0, 1);
            ProcessSetup setup = {0, 0, 1024, rate};
            ((int32_t (*)(void *, ProcessSetup *))vt(processor)[7])(processor, &setup);
            FLMARARegionSpec *whole = [FLMARARegionSpec new];
            whole.source = testSource();  // 2 s at 44.1 kHz
            whole.name = @"clip";
            whole.start = 0.5;
            whole.duration = 1.9;
            NSString *e = nil;
            if (getenv("ARA_GATED")) FLMARAGateInstall(component);  // ARA_GATED=1: through the mod's wrappers, as in FL
            [doc stageTrack:7 name:@"Track" regions:getenv("ARA_DRAIN_EMPTY") ? @[] : @[whole] archive:nil error:&e];
            [doc swapTrack:7 on:bound];
            FLMVst3SetActive(component, YES);
            FLMVst3SetProcessing(processor, YES);
            int64_t total = (int64_t)(seconds * rate), pos = 0;
            float *outL = calloc((size_t)total + 1024, sizeof(float));
            double worstUs = 0, sumUs = 0, rightPeak = 0;
            int blocks = 0;
            srand(7);
            mach_timebase_info_data_t tb;
            mach_timebase_info(&tb);
            while (pos < total) {
                int n = 64 + rand() % 961;
                float inL[1024] = {0}, inR[1024] = {0}, oR[1024];
                for (int i = 0; getenv("ARA_INPUT") && i < n; i++) inL[i] = inR[i] = 0.25f * (float)sin(0.05 * (pos + i));  // FL's own audio in
                float *in[2] = {inL, inR}, *out[2] = {outL + pos, oR};
                AudioBusBuffers inputs = {2, 0, in}, outputs = {2, 0, out};
                int64_t song = pos % (int64_t)(2.5 * rate);  // loops over the region, like a cycle
                ProcessContext context = {.state = 2, .sampleRate = rate, .projectTimeSamples = song, .tempo = 120};
                ProcessData data = {0, 0, n, 1, 1, &inputs, &outputs, NULL, NULL, NULL, NULL, &context};
                uint64_t t0 = mach_absolute_time();
                ((int32_t (*)(void *, ProcessData *))vt(processor)[9])(processor, &data);
                double us = (double)(mach_absolute_time() - t0) * tb.numer / tb.denom / 1000.0;
                worstUs = MAX(worstUs, us);
                sumUs += us;
                for (int i = 0; i < n; i++) rightPeak = MAX(rightPeak, fabs(oR[i]));
                blocks++;
                pos += n;
            }
            // Jumps in the sine channel: a 440 Hz sine at amplitude 0.5 steps by at most 0.5 * 2π * 440 / rate.
            double limit = 0.5 * 2 * M_PI * 440 / rate * 1.5;
            int jumps = 0;
            int64_t firstJump = -1;
            for (int64_t k = 1; k < total; k++) {
                double d = fabs(outL[k] - outL[k - 1]);
                if (d > limit && fabs(outL[k]) > 1e-6 && fabs(outL[k - 1]) > 1e-6) {
                    if (firstJump < 0) firstJump = k;
                    jumps++;
                }
            }
            double peak = 0;
            for (int64_t k = 0; k < total; k++) peak = MAX(peak, fabs(outL[k]));
            printf("render: %d blocks of 64-1024 at %.0f Hz, mean %.1f us, worst %.1f us per block; output peak %.3f; jumps %d (first at %lld)\\n",
                   blocks, rate, sumUs / blocks, worstUs, peak, jumps, firstJump);
            uint64_t hash = 1469598103934665603ull;  // FNV-1a of the left output's bits: the null test compares runs
            for (int64_t k = 0; k < total; k++) {
                uint32_t bits;
                memcpy(&bits, &outL[k], 4);
                hash = (hash ^ bits) * 1099511628211ull;
            }
            printf("render output: hash %016llx, right channel peak %.3f\n", hash, rightPeak);
            fflush(stdout);
            _exit(0);
        }

        // ARA_DRAIN=<seconds>: FL's threads offline (ARA_EDITOR=1: with each instance's editor open). A real-time
        // audio thread per instance renders blocks of 64…1024 at 48 kHz in real time under an engine lock the main
        // thread takes every 10 ms (FL's mixer lock). ARA_TWO=1: a second instance on the same document (ARA_TWO=2:
        // on its own), its own track and source, bound and staged after 1 s while the first plays.
        // ARA_IDLE: what else the main thread does: "none", "runloop" (its run loop turns) or "notify"
        // (notifyModelUpdates every 20 ms, as ARA asks of hosts). A process call over 2 s is a hang (sampled).
        if (getenv("ARA_DRAIN")) {
            double seconds = atof(getenv("ARA_DRAIN"));
            NSString *idle = getenv("ARA_IDLE") ? @(getenv("ARA_IDLE")) : @"none";
            void *(^start)(FLMARADocument *, void *, const ARAPlugInExtensionInstance *, int, NSString *, double) =
                ^void *(FLMARADocument *d, void *c, const ARAPlugInExtensionInstance *ext, int track, NSString *key, double at) {
                    void *processor = NULL;
                    FLMVst3QueryInterface(c, FLMIIDAudioProcessor, &processor);
                    uint64_t stereo = 3;
                    ((int32_t (*)(void *, uint64_t *, int32_t, uint64_t *, int32_t))vt(processor)[3])(processor, &stereo, 1, &stereo, 1);
                    ((int32_t (*)(void *, int32_t, int32_t, int32_t, uint8_t))vt(c)[10])(c, 0, 0, 0, 1);
                    ((int32_t (*)(void *, int32_t, int32_t, int32_t, uint8_t))vt(c)[10])(c, 0, 1, 0, 1);
                    ProcessSetup setup = {0, 0, 1024, 48000};
                    ((int32_t (*)(void *, ProcessSetup *))vt(processor)[7])(processor, &setup);
                    FLMARARegionSpec *r = [FLMARARegionSpec new];
                    r.source = testSource();
                    r.source.key = key;
                    r.name = key;
                    r.start = getenv("ARA_DRAIN_AT") ? atof(getenv("ARA_DRAIN_AT")) : at;  // ARA_DRAIN_AT: the region elsewhere (3600: silenced, past the song)
                    r.duration = 1.9;
                    r.color = -1;
                    NSString *e = nil;
                    [d stageTrack:track name:key regions:getenv("ARA_DRAIN_EMPTY") ? @[] : @[r] archive:nil error:&e];  // ARA_DRAIN_EMPTY=1: no regions (FL playing a bound plug-in whose clips left or wait)
                    [d swapTrack:track on:ext];
                    FLMVst3SetActive(c, YES);
                    FLMVst3SetProcessing(processor, YES);
                    return processor;
                };
            static Player players[2];
            FLMARAGateInstall(component);  // the mod's wrappers, as in FL
            players[0] = (Player){.processor = start(doc, component, bound, 1, @"src:first", 0.5), .seed = 7};
            BOOL editors = getenv("ARA_EDITOR") != NULL;  // ARA_EDITOR=1: each instance's editor open, as in FL
            if (editors) {
                [NSApplication sharedApplication];
                [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
                [NSApp finishLaunching];
                openEditor(proxy, component, 1);
            }
            pthread_t threads[2];
            pthread_create(&threads[0], NULL, play, &players[0]);
            static volatile int playing = 1;
            static double stallLimitS = 2;
            static int count = 1;
            dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{  // the watchdog
                mach_timebase_info_data_t tb;
                mach_timebase_info(&tb);
                while (playing) {
                    for (int k = 0; k < count; k++) {
                        uint64_t t0 = atomic_load(&players[k].callStart);
                        if (t0 && (double)(mach_absolute_time() - t0) * tb.numer / tb.denom / 1e9 > stallLimitS) {
                            printf("HANG: instance %d's process call hasn't returned for %.0f s (after %lld blocks)\n", k + 1,
                                   stallLimitS, (long long)atomic_load(&players[k].blocks));
                            fflush(stdout);
                            char cmd[160];
                            snprintf(cmd, sizeof cmd, "/usr/bin/sample %d 2 -file /tmp/ara_drain_hang.txt >/dev/null 2>&1", getpid());
                            system(cmd);
                            printf("sampled to /tmp/ara_drain_hang.txt\n");
                            fflush(stdout);
                            _exit(3);
                        }
                    }
                    usleep(100000);
                }
            });
            const ARAPlugInExtensionInstance *second = NULL;
            void *component2 = NULL;
            __block FLMARADocument *doc2 = nil;
            double began = CFAbsoluteTimeGetCurrent(), lastNotify = 0;
            while (CFAbsoluteTimeGetCurrent() - began < seconds) {
                if (getenv("ARA_TWO") && !component2 && CFAbsoluteTimeGetCurrent() - began > 1) {
                    __block const ARAPlugInExtensionInstance *got = NULL;
                    BOOL own = atoi(getenv("ARA_TWO")) == 2;  // ARA_TWO=2: on a document of its own, as the mod binds
                    doc2 = own ? [FLMARADocument documentForFactory:FLMARAComponentFactory(component) error:NULL] : doc;
                    FLMARASetPending(^(void *c, FLMARAFormat f) { got = [doc2 bind:c]; });
                    ((int32_t (*)(void *, const void *, const void *, void **))vt(proxy)[6])(proxy, info.cid, FLMIIDComponent, &component2);
                    FLMVst3Initialize(component2, NULL);
                    second = got;
                    printf("second instance bound: %s\n", second ? "yes" : "no");
                    fflush(stdout);
                    if (!second) break;
                    players[1] = (Player){.processor = start(doc2, component2, second, 2, @"src:second", 0.25), .seed = 11,
                                          .parallel = getenv("ARA_PARALLEL") != NULL};  // ARA_PARALLEL=1: both at once
                    pthread_create(&threads[1], NULL, play, &players[1]);
                    count = 2;
                    if (editors) openEditor(proxy, component2, 2);
                }
                pthread_mutex_lock(&gEngine);  // a window event in FL
                pthread_mutex_unlock(&gEngine);
                double now = CFAbsoluteTimeGetCurrent();
                if ([idle isEqual:@"notify"] && now - lastNotify >= 0.02) {
                    for (FLMARADocument *d in [FLMARADocument all]) [d idle];
                    lastNotify = now;
                }
                if ([idle isEqual:@"runloop"]) CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.01, false);
                else usleep(10000);
            }
            playing = 0;
            for (int k = 0; k < count; k++) {
                players[k].stop = 1;
                pthread_join(threads[k], NULL);
                printf("instance %d: %lld blocks, %lld over 5 ms, worst %.1f ms\n", k + 1, (long long)atomic_load(&players[k].blocks),
                       (long long)atomic_load(&players[k].slow), atomic_load(&players[k].worstMs));
            }
            printf("drain (%s, %d instance%s, %lu document%s, %.0f s): no hang; violations %d\n", idle.UTF8String, count,
                   count > 1 ? "s" : "", (unsigned long)[FLMARADocument all].count, [FLMARADocument all].count > 1 ? "s" : "", seconds,
                   [FLMARADocument assertCount]);
            fflush(stdout);
            _exit(0);
        }

        // ARA_GATE=1: a clip added while FL plays, through the mod's own deactivation window: an audio thread keeps
        // calling process (through the gate's wrapper) in real time while the main thread adds a region: no crash, no
        // violation, the new region renders afterwards; the window's length and the calls it answered with silence.
        if (getenv("ARA_GATE")) {
            check(FLMARAGateInstall(component), @"gate: wrappers installed on the bound component");
            FLMARARegionSpec *a = [FLMARARegionSpec new], *b = [FLMARARegionSpec new];
            a.source = testSource();
            b.source = a.source;
            a.name = @"a";
            b.name = @"b";
            a.start = 0.25;
            b.start = 1.25;
            a.duration = b.duration = 0.5;
            NSString *e = nil;
            BOOL none = getenv("ARA_GATE_NONE") != NULL;  // ARA_GATE_NONE=1: no sequence at all (a plug-in no clip plays through yet)
            if (!none) [doc stageTrack:1 name:@"Track 1" regions:getenv("ARA_GATE_EMPTY") ? @[] : @[a] archive:nil error:&e];
            if (!none) [doc swapTrack:1 on:bound];
            static void *processor;
            FLMVst3QueryInterface(component, FLMIIDAudioProcessor, &processor);
            uint64_t stereo = 3;
            ((int32_t (*)(void *, uint64_t *, int32_t, uint64_t *, int32_t))vt(processor)[3])(processor, &stereo, 1, &stereo, 1);
            ((int32_t (*)(void *, int32_t, int32_t, int32_t, uint8_t))vt(component)[10])(component, 0, 0, 0, 1);
            ((int32_t (*)(void *, int32_t, int32_t, int32_t, uint8_t))vt(component)[10])(component, 0, 1, 0, 1);
            ProcessSetup setup = {0, 0, kBlock, kRate};
            ((int32_t (*)(void *, ProcessSetup *))vt(processor)[7])(processor, &setup);
            FLMVst3SetActive(component, YES);
            FLMVst3SetProcessing(processor, YES);
            // ARA_EDITOR=1: the plug-in's editor open in a window, the run loop turning (as in FL with Melodyne's
            // window open); ARA_PLAIN=1: a second instance of the plug-in alive without ARA (as one on FL's Master).
            if (getenv("ARA_EDITOR")) {
                [NSApplication sharedApplication];
                [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
                [NSApp finishLaunching];
                openEditor(proxy, component, 1);
            }
            if (getenv("ARA_PLAIN")) {
                void *plainOne = NULL;
                ((int32_t (*)(void *, const void *, const void *, void **))vt(proxy)[6])(proxy, info.cid, FLMIIDComponent, &plainOne);
                check(plainOne && FLMVst3Initialize(plainOne, NULL) == 0 && FLMVst3SetActive(plainOne, YES) == 0,
                      @"gate: a second instance alive without ARA");
            }
            void (^turn)(double) = ^(double seconds) { CFRunLoopRunInMode(kCFRunLoopDefaultMode, seconds, false); };
            static volatile int running = 1;
            static _Atomic int blocks;
            dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0), ^{  // FL's audio thread
                float inL[kBlock] = {0}, inR[kBlock] = {0}, outL[kBlock], outR[kBlock];
                float *in[2] = {inL, inR}, *out[2] = {outL, outR};
                for (int64_t pos = 0; running; pos = (pos + kBlock) % (int64_t)(2.5 * kRate)) {
                    AudioBusBuffers inputs = {2, 0, in}, outputs = {2, 0, out};
                    ProcessContext context = {.state = 2, .sampleRate = kRate, .projectTimeSamples = pos, .tempo = 120};
                    ProcessData data = {0, 0, kBlock, 1, 1, &inputs, &outputs, NULL, NULL, NULL, NULL, &context};
                    ((int32_t (*)(void *, ProcessData *))vt(processor)[9])(processor, &data);
                    atomic_fetch_add(&blocks, 1);
                    usleep((useconds_t)(kBlock * 1e6 / kRate));
                }
            });
            turn(0.5);
            BOOL empty = getenv("ARA_GATE_EMPTY") || none;  // Melodyne's crash: the first clip on a bound empty track
            NSArray *now = empty ? @[a] : @[a, b];
            // ARA_GATE_MANY=N: N short clips restaged (all new regions), the old ones destroyed after the window
            // (Melodyne 5.4.2 crashes there at times) or, with ARA_GATE_RETIRE_IN=1, inside it as the mod does.
            if (getenv("ARA_GATE_MANY")) {
                NSMutableArray *many = [NSMutableArray array];
                for (int k = 0; k < atoi(getenv("ARA_GATE_MANY")); k++) {
                    FLMARARegionSpec *m = [FLMARARegionSpec new];
                    m.source = a.source;
                    m.name = @"m";
                    m.start = 0.25 + 0.007 * k;
                    m.duration = 0.005;
                    m.sourceStart = 0.007 * k;
                    m.clipID = (uint32_t)k + 10;
                    [many addObject:m];
                }
                BOOL inside = getenv("ARA_GATE_RETIRE_IN") != NULL;  // the old regions destroyed in the window (inactive)
                FLMARAWithGate(component, ^{
                    [doc stageTrack:1 name:@"Track 1" regions:many archive:nil error:NULL];
                    [doc swapTrack:1 on:bound];
                    if (inside) [doc retireTrack:1];
                }, NULL);
                [doc retireTrack:1];
                turn(0.3);
                now = many;
            }
            double gap = 0;
            int before = atomic_load(&blocks);
            void (^change)(void) = ^{
                NSString *e2 = nil;
                int key = getenv("ARA_GATE_OTHER") ? 2 : 1;  // ARA_GATE_OTHER=1: into a new sequence, the empty one left as it is
                [doc stageTrack:key name:@"Track" regions:now archive:nil error:&e2];  // a clip added while playing
                [doc swapTrack:key on:bound];
            };
            if (getenv("ARA_GATE_DIRECT")) change();  // dev: no window (an ARA violation; to tell the editor's part apart)
            BOOL done = FLMARAWithGate(component, ^{
                if (!getenv("ARA_GATE_NOOP") && !getenv("ARA_GATE_DIRECT")) change();
                if (getenv("ARA_GATE_RETIRE_IN")) [doc retireTrack:getenv("ARA_GATE_OTHER") ? 2 : 1];
                // FL's MIDI setup change resets processing on its main thread, also inside the window (re-entrant).
                FLMVst3SetProcessing(processor, NO);
                FLMVst3SetProcessing(processor, YES);
            }, &gap);
            [doc retireTrack:getenv("ARA_GATE_OTHER") ? 2 : 1];
            if (getenv("ARA_GATE_DROP")) [doc dropTrack:1 from:bound];  // ARA_GATE_DROP=1 (with OTHER): the empty one leaves, as the session drops it
            turn(0.5);
            if (getenv("ARA_GATE_MOVE")) {  // ARA_GATE_MOVE=1: then its clips dragged onto another track of the instance, live
                check([doc moveTracks:@{@2: now} on:bound], @"gate: the regions onto a new sequence in place, the editor open");
                [doc dropTrack:1 from:bound];
                turn(0.5);
            }
            running = 0;
            usleep(50000);
            check(done && atomic_load(&blocks) > before + 20, [NSString stringWithFormat:@"gate: regions changed while the audio thread ran "
                                                                                          @"(window %.1f ms, %d blocks after)", gap, atomic_load(&blocks) - before]);
            float inL[kBlock] = {0}, inR[kBlock] = {0}, outL[kBlock], outR[kBlock];
            float *in[2] = {inL, inR}, *out[2] = {outL, outR};
            double energy = 0;
            double from = empty ? 0.25 : 1.25;
            for (int64_t pos = (int64_t)(from * kRate); pos < (int64_t)((from + 0.5) * kRate); pos += kBlock) {  // the added region
                AudioBusBuffers inputs = {2, 0, in}, outputs = {2, 0, out};
                ProcessContext context = {.state = 2, .sampleRate = kRate, .projectTimeSamples = pos, .tempo = 120};
                ProcessData data = {0, 0, kBlock, 1, 1, &inputs, &outputs, NULL, NULL, NULL, NULL, &context};
                ((int32_t (*)(void *, ProcessData *))vt(processor)[9])(processor, &data);
                for (int k = 0; k < kBlock; k++) energy += outL[k] * outL[k];
            }
            check(energy > 1, [NSString stringWithFormat:@"gate: the added region renders (energy %.1f)", energy]);
            printf("gate: violations %d\n", [FLMARADocument assertCount]);
            check([FLMARADocument assertCount] == 0, @"gate: no ARA violation");
            fflush(stdout);
            _exit(failures);
        }

        // ARA_SILENCE=1: a clip moved away while FL plays: of two rendering regions, the one whose clip left moves far
        // past the song in place (no deactivation, no region removed): the other renders on, the moved one is silent.
        if (getenv("ARA_SILENCE")) {
            FLMARARegionSpec *a = [FLMARARegionSpec new], *b = [FLMARARegionSpec new];
            a.source = testSource();
            b.source = a.source;
            a.name = @"a";
            b.name = @"b";
            a.start = 1.0;
            b.start = 1.75;
            a.duration = b.duration = 0.5;
            b.sourceStart = 0.5;
            NSString *e = nil;
            [doc stageTrack:1 name:@"Track 1" regions:@[a, b] archive:nil error:&e];
            [doc swapTrack:1 on:bound];
            void *processor = NULL;
            FLMVst3QueryInterface(component, FLMIIDAudioProcessor, &processor);
            uint64_t stereo = 3;
            ((int32_t (*)(void *, uint64_t *, int32_t, uint64_t *, int32_t))vt(processor)[3])(processor, &stereo, 1, &stereo, 1);
            ((int32_t (*)(void *, int32_t, int32_t, int32_t, uint8_t))vt(component)[10])(component, 0, 0, 0, 1);
            ((int32_t (*)(void *, int32_t, int32_t, int32_t, uint8_t))vt(component)[10])(component, 0, 1, 0, 1);
            ProcessSetup setup = {0, 0, kBlock, kRate};
            ((int32_t (*)(void *, ProcessSetup *))vt(processor)[7])(processor, &setup);
            FLMVst3SetActive(component, YES);
            FLMVst3SetProcessing(processor, YES);
            float inL[kBlock] = {0}, inR[kBlock] = {0}, outL[kBlock], outR[kBlock];
            float *in[2] = {inL, inR}, *out[2] = {outL, outR};
            for (int64_t pos = 0; pos < 3 * kRate; pos += kBlock) {  // playing first, as FL is when the clip moves
                AudioBusBuffers inputs = {2, 0, in}, outputs = {2, 0, out};
                ProcessContext context = {.state = 2, .sampleRate = kRate, .projectTimeSamples = pos, .tempo = 120};
                ProcessData data = {0, 0, kBlock, 1, 1, &inputs, &outputs, NULL, NULL, NULL, NULL, &context};
                ((int32_t (*)(void *, ProcessData *))vt(processor)[9])(processor, &data);
            }
            int silenced = [doc silenceTrack:1 keeping:@[a]];  // active and processing: in place
            check(silenced == 1 && [doc silenceTrack:1 keeping:@[a]] == 0, @"silence: the region whose clip left moved past the song, once");
            render(processor, a, @"silence: the remaining region renders, the moved one is silent (no deactivation)");
            printf("silence: violations %d\n", [FLMARADocument assertCount]);
            check([FLMARADocument assertCount] == 0, @"silence: no ARA violation");
            fflush(stdout);
            _exit(failures);
        }

        // ARA_STATE=1: the automatic re-insert carrying the plug-in's own state: the old instance's IComponent state
        // set on the new one, bound and rendering its region with the archive restored, which it must keep rendering.
        if (getenv("ARA_STATE")) {
            FLMARARegionSpec *region = [FLMARARegionSpec new];
            region.source = testSource();
            region.name = @"clip";
            region.start = 1.0;
            region.duration = 0.5;
            region.sourceStart = 0.25;
            NSString *e = nil;
            [doc stageTrack:1 name:@"Track 1" regions:@[region] archive:nil error:&e];
            [doc swapTrack:1 on:bound];
            NSData *state = FLMVst3GetState(component);
            NSData *archive = [doc archive];
            check(state != nil && archive.length > 0, [NSString stringWithFormat:@"state: the plug-in's own state %lu bytes, archive %lu bytes",
                                                                                  (unsigned long)state.length, (unsigned long)archive.length]);
            ((int32_t (*)(void *))vt(component)[4])(component);
            [doc unassignTrack:1 from:bound];
            [doc destroy];
            FLMVst3Release(component);
            __block const ARAPlugInExtensionInstance *again = NULL;
            __block FLMARADocument *doc2 = nil;
            FLMARASetPending(^(void *c, FLMARAFormat f) {
                doc2 = [FLMARADocument documentForFactory:FLMARAComponentFactory(c) error:NULL];
                again = [doc2 bind:c];
                NSString *e2 = nil;
                [doc2 stageTrack:1 name:@"Track 1" regions:@[region] archive:archive error:&e2];
                [doc2 swapTrack:1 on:again];
            });
            void *c2 = NULL;
            ((int32_t (*)(void *, const void *, const void *, void **))vt(proxy)[6])(proxy, info.cid, FLMIIDComponent, &c2);
            check(c2 && FLMVst3Initialize(c2, NULL) == 0 && again, @"state: the plug-in made again and bound");
            void *processor = NULL;
            FLMVst3QueryInterface(c2, FLMIIDAudioProcessor, &processor);
            uint64_t stereo = 3;
            ((int32_t (*)(void *, uint64_t *, int32_t, uint64_t *, int32_t))vt(processor)[3])(processor, &stereo, 1, &stereo, 1);
            ((int32_t (*)(void *, int32_t, int32_t, int32_t, uint8_t))vt(c2)[10])(c2, 0, 0, 0, 1);
            ((int32_t (*)(void *, int32_t, int32_t, int32_t, uint8_t))vt(c2)[10])(c2, 0, 1, 0, 1);
            ProcessSetup setup = {0, 0, kBlock, kRate};
            ((int32_t (*)(void *, ProcessSetup *))vt(processor)[7])(processor, &setup);
            FLMVst3SetActive(c2, YES);
            FLMVst3SetProcessing(processor, YES);
            check(FLMVst3SetState(c2, state) == 0, @"state: the old state set on the new, active plug-in");
            render(processor, region, @"state: it still renders its region after the old state");
            printf("state: violations %d\n", [FLMARADocument assertCount]);
            check([FLMARADocument assertCount] == 0, @"state: no ARA violation");
            fflush(stdout);
            _exit(failures);
        }

        // ARA_PARTIAL=1: the automatic re-insert after a clip was removed: an archive of two sources (both analysed)
        // restored into a new document that has only one of them, its region given before activation: no violation, the
        // remaining source's analysis comes back without a new one, and it renders.
        if (getenv("ARA_PARTIAL")) {
            FLMARARegionSpec *a = [FLMARARegionSpec new], *b = [FLMARARegionSpec new];
            a.source = testSource();
            a.source.key = @"src:a";
            b.source = testSource();
            b.source.key = @"src:b";
            for (FLMARARegionSpec *r in @[a, b]) {
                r.name = r.source.key;
                r.duration = 0.5;
            }
            a.start = 1.0;
            b.start = 1.75;
            NSString *e = nil;
            check([doc stageTrack:1 name:@"Track 1" regions:@[a, b] archive:nil error:&e] && [doc swapTrack:1 on:bound] == 2,
                  @"partial: two sources, two regions");
            [doc requestNotes];
            for (int k = 0; k < 500 && [doc analysisIncomplete]; k++) {
                [doc idle];
                [NSThread sleepForTimeInterval:0.01];
            }
            NSData *archive = [doc archive];
            check(archive.length > 0, [NSString stringWithFormat:@"partial: archived %lu bytes", (unsigned long)archive.length]);
            ((int32_t (*)(void *))vt(component)[4])(component);  // the old plug-in goes (FL's delete)
            [doc unassignTrack:1 from:bound];
            [doc destroy];
            FLMVst3Release(component);
            __block const ARAPlugInExtensionInstance *again = NULL;
            __block FLMARADocument *doc2 = nil;
            FLMARASetPending(^(void *c, FLMARAFormat f) {
                doc2 = [FLMARADocument documentForFactory:FLMARAComponentFactory(c) error:NULL];
                again = [doc2 bind:c];
                FLMARARegionSpec *only = [FLMARARegionSpec new];  // clip b was removed
                only.source = testSource();
                only.source.key = @"src:a";
                only.name = @"src:a";
                only.start = 1.0;
                only.duration = 0.5;
                NSString *e2 = nil;
                [doc2 stageTrack:1 name:@"Track 1" regions:@[only] archive:archive error:&e2];
                [doc2 swapTrack:1 on:again];
            });
            void *c2 = NULL;
            ((int32_t (*)(void *, const void *, const void *, void **))vt(proxy)[6])(proxy, info.cid, FLMIIDComponent, &c2);
            check(c2 && FLMVst3Initialize(c2, NULL) == 0 && again, @"partial: the plug-in made again and bound");
            NSArray *notes = doc2.notes;
            check(notes.count == 1 && [notes.firstObject[@"count"] intValue] > 0 && ![doc2 analysisIncomplete],
                  [NSString stringWithFormat:@"partial: the remaining source's analysis restored without a new one (%@ notes)",
                                             notes.firstObject[@"count"]]);
            printf("partial: violations %d\n", [FLMARADocument assertCount]);
            check([FLMARADocument assertCount] == 0, @"partial: no ARA violation");
            fflush(stdout);
            _exit(failures);
        }


        // ARA_SEQUENCE=1: the call order in which Melodyne crashes, step by step (each printed before it runs): bound
        // with no region sequence, active and processing, then deactivated, a first sequence with a source (frames
        // ready) and a region staged (start ARA_SEQ_START, default -0.0), swapped in, reactivated, processing.
        if (getenv("ARA_SEQUENCE")) {
            void *processor = NULL;
            FLMVst3QueryInterface(component, FLMIIDAudioProcessor, &processor);
            uint64_t stereo = 3;
            ((int32_t (*)(void *, uint64_t *, int32_t, uint64_t *, int32_t))vt(processor)[3])(processor, &stereo, 1, &stereo, 1);
            ((int32_t (*)(void *, int32_t, int32_t, int32_t, uint8_t))vt(component)[10])(component, 0, 0, 0, 1);
            ((int32_t (*)(void *, int32_t, int32_t, int32_t, uint8_t))vt(component)[10])(component, 0, 1, 0, 1);
            ProcessSetup setup = {0, 0, kBlock, kRate};
            ((int32_t (*)(void *, ProcessSetup *))vt(processor)[7])(processor, &setup);
            void (^blocks)(int) = ^(int n) {
                float inL[kBlock] = {0}, inR[kBlock] = {0}, outL[kBlock], outR[kBlock];
                float *in[2] = {inL, inR}, *out[2] = {outL, outR};
                for (int k = 0; k < n; k++) {
                    AudioBusBuffers inputs = {2, 0, in}, outputs = {2, 0, out};
                    ProcessContext context = {.state = 2, .sampleRate = kRate, .projectTimeSamples = k * kBlock, .tempo = 120};
                    ProcessData data = {0, 0, kBlock, 1, 1, &inputs, &outputs, NULL, NULL, NULL, NULL, &context};
                    ((int32_t (*)(void *, ProcessData *))vt(processor)[9])(processor, &data);
                }
            };
            printf("step: activate and process with no regions\n"); fflush(stdout);
            FLMVst3SetActive(component, YES);
            FLMVst3SetProcessing(processor, YES);
            blocks(16);
            // ARA_THREAD=1: an audio thread keeps calling process (taking `lock` per block, as FL's does) while the
            // main thread deactivates, swaps and reactivates under the same lock.
            static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
            static volatile int running = 0;
            if (getenv("ARA_THREAD")) {
                running = 1;
                static void (^audioBlocks)(int);
                audioBlocks = blocks;
                dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0), ^{
                    while (running) {
                        pthread_mutex_lock(&lock);
                        audioBlocks(1);
                        pthread_mutex_unlock(&lock);
                        usleep(2000);
                    }
                });
                usleep(200000);
                pthread_mutex_lock(&lock);
            }
            printf("step: deactivate\n"); fflush(stdout);
            FLMVst3SetProcessing(processor, NO);
            FLMVst3SetActive(component, NO);
            FLMARARegionSpec *first = [FLMARARegionSpec new];
            first.source = testSource();
            first.name = @"clip";
            first.start = getenv("ARA_SEQ_START") ? atof(getenv("ARA_SEQ_START")) : -0.0;
            first.duration = 0.5;
            printf("step: stage a first sequence, source and region (start %g)\n", first.start); fflush(stdout);
            NSString *e = nil;
            BOOL staged = [doc stageTrack:5 name:@"Track 3" regions:@[first] archive:nil error:&e];
            printf("step: swap into the renderer (staged %d)\n", staged); fflush(stdout);
            int n = [doc swapTrack:5 on:bound];
            [doc retireTrack:5];
            printf("step: reactivate and process (%d regions)\n", n); fflush(stdout);
            FLMVst3SetActive(component, YES);
            FLMVst3SetProcessing(processor, YES);
            if (getenv("ARA_THREAD")) {
                pthread_mutex_unlock(&lock);
                usleep(500000);  // the audio thread renders the new region
                running = 0;
                usleep(50000);
            } else {
                blocks(64);
            }
            printf("step: done, violations %d\n", [FLMARADocument assertCount]); fflush(stdout);
            _exit(0);
        }
        if (!bound) return failures;

        FLMARARegionSpec *region = [FLMARARegionSpec new];
        region.source = testSource();
        region.name = @"clip";
        region.start = 1.0;
        region.duration = 0.5;
        region.sourceStart = 0.25;
        NSString *error = nil;
        check([doc stageTrack:1 name:@"Track 1" regions:@[region] archive:nil error:&error] && [doc hasTrack:1], @"track 1's model staged");
        check([doc swapTrack:1 on:bound] == 1, @"the region is the renderer's");
        [doc retireTrack:1];

        void *processor = NULL;
        check(FLMVst3QueryInterface(component, FLMIIDAudioProcessor, &processor) == 0 && processor, @"IAudioProcessor");
        uint64_t stereo = 3;
        ((int32_t (*)(void *, uint64_t *, int32_t, uint64_t *, int32_t))vt(processor)[3])(processor, &stereo, 1, &stereo, 1);
        ((int32_t (*)(void *, int32_t, int32_t, int32_t, uint8_t))vt(component)[10])(component, 0, 0, 0, 1);  // audio input bus
        ((int32_t (*)(void *, int32_t, int32_t, int32_t, uint8_t))vt(component)[10])(component, 0, 1, 0, 1);  // audio output bus
        ProcessSetup setup = {0, 0, kBlock, kRate};
        check(((int32_t (*)(void *, ProcessSetup *))vt(processor)[7])(processor, &setup) == 0, @"setupProcessing");
        check(FLMVst3SetActive(component, YES) == 0, @"setActive");
        FLMVst3SetProcessing(processor, YES);  // the SDK's AudioEffect answers kNotImplemented; FL ignores the answer too
        render(processor, region, @"rendered: the region's source samples at its song time, silence elsewhere");

        // FL frees the frames the source reads (its FreeData): reads in flight end, later ones are silence; FL's new
        // frames (another sample object, 16-bit) given to the same source: the plug-in renders them (sample access off
        // and on, the content changed in one edit cycle).
        check(FLMARASampleFreeing(region.source.origin), @"freeing: the sample was read by ARA");
        float l[8], r8[8];
        float *pair[2] = {l, r8};
        FLMARASampleRead(region.source.readContext, 1000, 8, 2, (void *const *)pair, false);
        check(l[0] == 0 && r8[7] == 0, @"freeing: later reads of the freed frames are silence");
        void *replaced = flSample(0);
        FLMARASourceSpec *spec = [FLMARASourceSpec new];  // as the session reads FL again: new, with the same key
        for (NSString *k in @[@"key", @"name", @"rate", @"channels", @"frames"]) [spec setValue:[region.source valueForKey:k] forKey:k];
        spec.read = FLMARASampleRead;
        spec.origin = replaced;
        spec.readContext = FLMARASampleServe(replaced);
        region.source = spec;
        NSMutableData *newFrames = [NSMutableData dataWithLength:2 * kFrames * sizeof(float)];
        float *planar[2] = {newFrames.mutableBytes, (float *)newFrames.mutableBytes + kFrames};
        FLMARASampleRead(region.source.readContext, 0, kFrames, 2, (void *const *)planar, false);
        gReference[region.source.key] = newFrames;
        check([doc refreshSources:@[region]] == 1, @"freeing: the source takes FL's new frames");
        for (int i = 0; i < 300 && [doc analysisIncomplete]; i++) {
            [doc idle];
            [NSThread sleepForTimeInterval:0.01];
        }
        render(processor, region, @"freeing: FL's new 16-bit frames rendered, read in place");

        // A clip moved: the watcher's rebuild (new regions staged, the renderer swapped while inactive, old ones gone).
        region.start = 1.25;
        region.sourceStart = 0.5;
        check([doc stageTrack:1 name:@"Track 1" regions:@[region] archive:nil error:&error], @"moved region staged");
        FLMVst3SetProcessing(processor, NO);
        FLMVst3SetActive(component, NO);
        check([doc swapTrack:1 on:bound] == 1, @"the renderer swapped to the moved region while inactive");
        check(!FLMARARendererEmpty(component), @"a renderer with a region is rendered");
        FLMVst3SetActive(component, YES);
        FLMVst3SetProcessing(processor, YES);
        [doc retireTrack:1];
        render(processor, region, @"rendered after the move: the new song time and source offset");

        // Moved again while the plug-in stays active: the region's properties change in one edit cycle.
        region.start = 0.75;
        region.sourceStart = 0.1;
        check([doc moveTracks:@{@1: @[region]} on:bound], @"moved in place, no deactivation");
        render(processor, region, @"rendered after the in-place move");
        // A time move as FL's clip drag makes it, step after step, the plug-in active: only the playback region's
        // playback time changes; rendered at once from its new place, no content update of its modification or source.
        for (int step = 0; step < 4; step++) [doc idle];
        int changes = [FLMARADocument contentChanges];
        for (int step = 1; step <= 8; step++) {
            region.start = 0.75 + step * 0.01;
            [doc moveTracks:@{@1: @[region]} on:bound];
        }
        render(processor, region, @"a time move in 8 steps: rendered at once from the new start");
        for (int step = 0; step < 20; step++) {
            [doc idle];
            [NSThread sleepForTimeInterval:0.01];
        }
        check([FLMARADocument contentChanges] == changes,
              [NSString stringWithFormat:@"a time move: no content update of the modification or source (%d)", [FLMARADocument contentChanges] - changes]);

        int asked = [doc requestNotes];
        for (int i = 0; i < 500 && [doc analysisIncomplete]; i++) {
            [doc idle];
            [NSThread sleepForTimeInterval:0.01];
        }
        [doc idle];
        NSArray *notes = doc.notes;
        check(asked == 1 && !doc.analysisIncomplete && [notes.firstObject[@"count"] intValue] > 0,
              [NSString stringWithFormat:@"note analysis read back: %@ notes", notes.firstObject[@"count"]]);
        NSDictionary *source = [doc.stats[@"sources"] firstObject];
        check([source[@"served"] longLongValue] >= kFrames && [source[@"lowest"] longLongValue] == 0 &&
                  [source[@"highest"] longLongValue] == kFrames - 1,
              [NSString stringWithFormat:@"the plug-in read the source through the host: %@ frames served", source[@"served"]]);
        // A second Playlist track's clip on the same strip (FL's routing): its own sequence in the instance's document,
        // both rendered; then that clip dragged onto track 1 and the first onto a new track 3, live: the regions change
        // sequence in place (no deactivation, no content update), the emptied sequence leaves.
        FLMARARegionSpec *other = [FLMARARegionSpec new];
        other.source = region.source;
        other.name = @"other clip";
        other.start = 1.6;
        other.duration = 0.3;
        other.clipID = 2;
        region.clipID = 1;
        check([doc moveTracks:@{@1: @[region], @2: @[other]} on:bound] == NO, @"a region added isn't a move in place");
        check([doc stageTrack:2 name:@"Track 2" regions:@[other] archive:nil error:&error], @"track 2's model staged beside track 1's");
        FLMVst3SetProcessing(processor, NO);
        FLMVst3SetActive(component, NO);
        check([doc swapTrack:2 on:bound] == 2 && [doc.tracks isEqual:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(1, 2)]],
              @"two sequences, one renderer holding both tracks' regions");
        FLMVst3SetActive(component, YES);
        FLMVst3SetProcessing(processor, YES);
        [doc retireTrack:2];
        renderAll(processor, @[region, other], @"both tracks' regions rendered by the one instance");
        for (int step = 0; step < 20; step++) {  // the new region's own notifications first (Melodyne sends one late)
            [doc idle];
            [NSThread sleepForTimeInterval:0.01];
        }
        changes = [FLMARADocument contentChanges];
        other.start = 1.5;
        BOOL moved = [doc moveTracks:@{@1: @[other], @3: @[region]} on:bound];
        [doc dropTrack:2 from:bound];
        NSArray *seqs = doc.stats[@"tracks"];
        check(moved && [doc hasTrack:1] && [doc hasTrack:3] && ![doc hasTrack:2] && seqs.count == 2 && !FLMARARendererEmpty(component),
              @"regions onto other tracks of the instance in place: track 3's sequence made, track 2's emptied one dropped");
        renderAll(processor, @[region, other], @"rendered after the move between sequences, no deactivation");
        for (int step = 0; step < 20; step++) [doc idle];
        check([FLMARADocument contentChanges] == changes, @"a move between sequences: no content update");
        NSData *archive = [doc archive];
        check(archive.length > 0, [NSString stringWithFormat:@"the instance's sources archived: %lu bytes", (unsigned long)archive.length]);
        [doc moveTracks:@{@1: @[region, other]} on:bound];  // back to one sequence for the rest
        [doc dropTrack:3 from:bound];

        // A second plug-in bound to the same document for the same Playlist track (FL: a second ARA insert on the
        // strip). It gets its own region sequence (key 2): its fresh renderer is only ever given regions, never asked
        // to drop one it doesn't hold (the plug-in aborts on that, as when both shared one sequence per track).
        __block const ARAPlugInExtensionInstance *second = NULL;
        FLMARASetPending(^(void *c, FLMARAFormat f) { second = [doc bind:c]; });
        void *component2 = NULL;
        ((int32_t (*)(void *, const void *, const void *, void **))vt(proxy)[6])(proxy, info.cid, FLMIIDComponent, &component2);
        check(component2 && FLMVst3Initialize(component2, NULL) == 0 && second, @"a second instance bound to the same document");
        check([doc stageTrack:2 name:@"Track 1" regions:@[region] archive:nil error:&error] && [doc swapTrack:2 on:second] == 1,
              @"its own sequence: regions only added to its fresh renderer");
        [doc retireTrack:2];
        renderAll(processor, @[region, other], @"the first plug-in still renders its own regions");

        // Teardown as FL's terminate tells the mod: the plug-in is terminated but not yet released, so its renderer
        // still holds its regions; they leave the renderer before the document is destroyed.
        ((int32_t (*)(void *))vt(component2)[4])(component2);  // terminate
        [doc unassignTrack:2 from:second];
        FLMVst3Release(component2);
        FLMVst3SetProcessing(processor, NO);
        FLMVst3SetActive(component, NO);
        FLMVst3Release(processor);
        ((int32_t (*)(void *))vt(component)[4])(component);  // terminate
        [doc unassignTrack:1 from:bound];
        check(FLMARARendererEmpty(component), @"its renderer empty again once the track is unassigned");
        [doc destroy];
        FLMVst3Release(component);
        check([FLMARADocument all].count == 0, @"document destroyed, ARA uninitialized for the factory");

        // Rebind from a saved chunk: a new instance, a new document, the archive restored into the staged model.
        bound = NULL;
        doc = nil;
        FLMARASetPending(^(void *c, FLMARAFormat f) {
            NSString *e = nil;
            doc = [FLMARADocument documentForFactory:FLMARAComponentFactory(c) error:&e];
            bound = [doc bind:c];
        });
        component = NULL;
        ((int32_t (*)(void *, const void *, const void *, void **))vt(proxy)[6])(proxy, info.cid, FLMIIDComponent, &component);
        check(component && FLMVst3Initialize(component, NULL) == 0 && bound && doc, @"a second instance bound to a new document");
        if (!bound) return failures;
        check([doc stageTrack:1 name:@"Track 1" regions:@[region] archive:archive error:&error] && [doc swapTrack:1 on:bound] == 1,
              @"track 1 staged again with its archive restored");
        notes = doc.notes;
        check([notes.firstObject[@"count"] intValue] > 0 && ![doc analysisIncomplete],
              [NSString stringWithFormat:@"the restored source has its notes without a new analysis: %@", notes.firstObject[@"count"]]);
        ((int32_t (*)(void *))vt(component)[4])(component);
        FLMVst3Release(component);
        [doc destroy];
        FLMVst3Release(proxy);  // the last reference: releases the real factory
        check([FLMARADocument assertCount] == 0, @"no ARA API violation reported by the plug-in");
        if (bundleExit) bundleExit();
        auTests();  // the Audio Unit format (tests/ara_au.m)
    }
    printf("ara host: %d failed\n", failures);
    return failures;
}
