// Offline test of the ARA mod's Audio Unit format (ara_au.m) through a stand-in for FL's AU host (auwrapper_shim.c,
// built as build/test/auwrapper_x64.dylib): the rebinding, Apple's AUDelay passed through untouched, and, when
// Melodyne's Audio Unit is installed (its licensing is never touched), an ARA AU bound while FL opens it, given a
// region before FL's first Initialize, rendered at its place, changed through the mod's window while a thread renders,
// its state read and set, and its binding dropped when FL disposes it. First, Melodyne's tooltip window across two
// editors' windows (any format). Called last by ara_host.m's main.
#import <AppKit/AppKit.h>
#import <AudioToolbox/AudioToolbox.h>
#import <dlfcn.h>
#import <pthread.h>
#import <stdatomic.h>
#import "ara_au.h"
#import "ara_host.h"
#import "ara_plug.h"

void check(BOOL ok, NSString *what);
FLMARASourceSpec *testSource(void);
void auTests(void);

typedef OSStatus (*OpenFn)(const AudioComponentDescription *, AUGraph *, AudioUnit *);
typedef OSStatus (*UnitFn)(AudioUnit);
typedef OSStatus (*RenderFn)(AudioUnit, AudioUnitRenderActionFlags *, const AudioTimeStamp *, UInt32, UInt32, AudioBufferList *);
typedef OSStatus (*DisposeFn)(AUGraph);
typedef OSStatus (*SetPropertyFn)(AudioUnit, AudioUnitPropertyID, AudioUnitScope, AudioUnitElement, const void *, UInt32);
static SetPropertyFn shimSetProperty;
static OpenFn shimOpen;
static UnitFn shimInitialize, shimUninitialize;
static RenderFn shimRender;
static DisposeFn shimDispose;
static OSStatus (*shimMidi)(AudioUnit, UInt32, UInt32, UInt32);

enum { kAURate = 44100, kAUBlock = 512 };
static double gSongSample;  // FL's song position, read by the unit through its transport callback
static double gSampleTime;
static float gOut[2][kAUBlock];

static OSStatus transport(void *user, Boolean *playing, Boolean *changed, Float64 *sample, Boolean *cycling, Float64 *start, Float64 *end) {
    if (playing) *playing = true;
    if (changed) *changed = false;
    if (sample) *sample = gSongSample;
    if (cycling) *cycling = false;
    if (start) *start = 0;
    if (end) *end = 0;
    return noErr;
}

static OSStatus silentInput(void *ref, AudioUnitRenderActionFlags *flags, const AudioTimeStamp *stamp, UInt32 bus, UInt32 frames,
                            AudioBufferList *data) {
    for (UInt32 b = 0; b < data->mNumberBuffers; b++)
        if (data->mBuffers[b].mData) memset(data->mBuffers[b].mData, 0, data->mBuffers[b].mDataByteSize);
    return noErr;
}

// FL's setup of a unit: host callbacks with a v1 transport proc only, the input's render callback, 512 frames per
// slice, non-interleaved 32-bit float stereo at 44.1 kHz, then Initialize through its host.
static OSStatus setUp(AudioUnit unit) {
    HostCallbackInfo host = {NULL, NULL, NULL, transport, NULL};
    shimSetProperty(unit, kAudioUnitProperty_HostCallbacks, kAudioUnitScope_Global, 0, &host, sizeof host);
    AURenderCallbackStruct input = {silentInput, NULL};
    AudioUnitSetProperty(unit, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0, &input, sizeof input);
    UInt32 frames = kAUBlock;
    AudioUnitSetProperty(unit, kAudioUnitProperty_MaximumFramesPerSlice, kAudioUnitScope_Global, 0, &frames, sizeof frames);
    AudioStreamBasicDescription format = {kAURate, kAudioFormatLinearPCM, kAudioFormatFlagsNativeFloatPacked | kAudioFormatFlagIsNonInterleaved,
                                          4, 1, 4, 2, 32, 0};
    AudioUnitSetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, &format, sizeof format);
    AudioUnitSetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 0, &format, sizeof format);
    return shimInitialize(unit);
}

// One block at song position `pos` through FL's host into gOut.
static OSStatus renderBlock(AudioUnit unit, int64_t pos) {
    struct { UInt32 count; AudioBuffer buffers[2]; } list = {2, {{1, kAUBlock * 4, gOut[0]}, {1, kAUBlock * 4, gOut[1]}}};
    AudioTimeStamp stamp = {.mSampleTime = gSampleTime, .mFlags = kAudioTimeStampSampleTimeValid};
    AudioUnitRenderActionFlags flags = 0;
    gSongSample = (double)pos;
    OSStatus status = shimRender(unit, &flags, &stamp, 0, kAUBlock, (AudioBufferList *)&list);
    gSampleTime += kAUBlock;
    return status;
}

// 2.5 s rendered from the song's start: the energy inside the regions and outside them, and the largest difference to
// the regions' source at its place.
static void measure(AudioUnit unit, NSArray<FLMARARegionSpec *> *regions, double *inside, double *outside, double *worst) {
    *inside = *outside = *worst = 0;
    float source[2][kAUBlock];
    for (int64_t pos = 0; pos < (int64_t)(2.5 * kAURate); pos += kAUBlock) {
        renderBlock(unit, pos);
        for (int i = 0; i < kAUBlock; i++) {
            int64_t p = pos + i;
            FLMARARegionSpec *in = nil;
            for (FLMARARegionSpec *r in regions)
                if (p >= llround(r.start * kAURate) && p < llround((r.start + r.duration) * kAURate)) in = r;
            if (in) {
                float *buffers[2] = {&source[0][0], &source[1][0]};
                in.source.read(in.source.readContext, p - llround(in.start * kAURate) + llround(in.sourceStart * kAURate), 1, 2,
                               (void *const *)buffers, false);
            }
            for (int c = 0; c < 2; c++) {
                double v = gOut[c][i];
                if (in) *inside += v * v, *worst = MAX(*worst, fabs(v - source[c][0]));
                else *outside += v * v;
            }
        }
    }
}

static _Atomic int gPlaying;
static AudioUnit gPlayed;
static void *player(void *arg) {  // FL's mixer thread: one block every 11 ms
    for (int64_t pos = 0; atomic_load(&gPlaying); pos += kAUBlock) {
        renderBlock(gPlayed, pos);
        usleep(11000);
    }
    return NULL;
}

static FLMARARegionSpec *region(FLMARASourceSpec *source, double start, double duration, uint32_t clip) {
    FLMARARegionSpec *r = [FLMARARegionSpec new];
    r.source = source;
    r.name = @"clip";
    r.start = start;
    r.duration = duration;
    r.sourceStart = 0;
    r.color = -1;
    r.clipID = clip;
    r.track = 1;
    return r;
}

// Melodyne 5.4.2's tooltip as MelodyneCoreF implements it: one window for the process, its delegate holding the window
// that showed it unretained (setParentWindow:), attached to it as a child (windowDidUpdate:), sending it
// removeChildWindow: when it closes (windowWillClose:), shown again without a new parent while it exists, hidden by an
// editor's teardown only when visible. The delegate class carries Melodyne's name; instead of messaging a freed window
// its close counts it.
static int gTipFreedParent;
@interface GNCocoaWindowDelegate_Test : NSObject <NSWindowDelegate> {
  @public
    __unsafe_unretained NSWindow *_parentWindow;
    __weak NSWindow *_parentAlive;
    BOOL _isAttachedToParent;
}
@end
@implementation GNCocoaWindowDelegate_Test
- (void)windowWillClose:(NSNotification *)note {
    if (_parentWindow && _isAttachedToParent) {
        if (_parentAlive) [_parentWindow removeChildWindow:note.object];
        else gTipFreedParent++;
    }
    _parentWindow = nil;
    _isAttachedToParent = NO;
}
@end

static NSWindow *gTip;
static GNCocoaWindowDelegate_Test *gTipDelegate;

static NSWindow *offscreen(CGFloat width) {
    NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(-20000, -20000, width, 40) styleMask:NSWindowStyleMaskBorderless
                                                backing:NSBackingStoreBuffered defer:NO];
    w.releasedWhenClosed = NO;
    w.alphaValue = 0;
    w.ignoresMouseEvents = YES;
    return w;
}

static void tipHide(void) {
    [gTip close];
    gTip = nil;
    gTipDelegate = nil;
}

// An editor in a window of its own, the tooltip up, FL closing the window (MacVcl's dispose: close, then release) and
// the editor's teardown after it.
static void tipSession(NSWindow *__weak *seen) {
    @autoreleasepool {
        NSWindow *editor = offscreen(300);
        if (seen) *seen = editor;
        [editor orderFront:nil];
        if (!gTip) {
            gTip = offscreen(100);
            gTipDelegate = [GNCocoaWindowDelegate_Test new];
            gTipDelegate->_parentWindow = gTipDelegate->_parentAlive = editor;
            gTip.delegate = gTipDelegate;
        }
        [gTip orderFront:nil];
        if (gTipDelegate->_parentWindow && !gTipDelegate->_isAttachedToParent) {
            gTipDelegate->_isAttachedToParent = YES;
            [gTipDelegate->_parentWindow addChildWindow:gTip ordered:NSWindowAbove];
        }
        [editor close];
        if (gTip.isVisible) tipHide();
    }
    CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.02, false);
}

static void tipTests(void) {
    FLMARAKeepTooltipParents();
    NSWindow *__weak first = nil;
    tipSession(&first);  // the tooltip goes out of sight with its window and stays
    tipSession(NULL);    // shown again in a later editor, then closed
    if (gTip) tipHide();
    CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.02, false);
    check(gTipFreedParent == 0, @"tooltip: Melodyne's tooltip shown again in a later editor never messages an earlier editor's freed window");
    check(!first, @"tooltip: that window goes once the tooltip is gone");
}

void auTests(void) {
    tipTests();
    FLMARAAUStart();
    void *shim = dlopen("build/test/auwrapper_x64.dylib", RTLD_NOW | RTLD_LOCAL);
    shimOpen = shim ? dlsym(shim, "shim_open") : NULL;
    shimInitialize = shim ? dlsym(shim, "shim_initialize") : NULL;
    shimUninitialize = shim ? dlsym(shim, "shim_uninitialize") : NULL;
    shimRender = shim ? dlsym(shim, "shim_render") : NULL;
    shimDispose = shim ? dlsym(shim, "shim_dispose") : NULL;
    shimSetProperty = shim ? dlsym(shim, "shim_set_property") : NULL;
    shimMidi = shim ? dlsym(shim, "shim_midi") : NULL;
    check(shimOpen && shimDispose && shimSetProperty && FLMARAAUHooked(), @"au: the stand-in for FL's AU host loaded, its AU calls rebound by name");
    if (!shimOpen || !FLMARAAUHooked()) return;
    const FLMARAFormatOps *ops = FLMARAFormatGet(FLMARAFormatAU);

    // A plain AU while a binding is pending: untouched, the arming stays for FL's load to end.
    __block int binds = 0;
    FLMARASetPending(^(void *plug, FLMARAFormat format) { binds++; });
    AudioComponentDescription delay = {kAudioUnitType_Effect, kAudioUnitSubType_Delay, kAudioUnitManufacturer_Apple, 0, 0};
    AUGraph graph = NULL;
    AudioUnit unit = NULL;
    double inside = 0, outside = 0, worst = 0;
    check(shimOpen(&delay, &graph, &unit) == noErr && unit && !binds && FLMARAPending() && FLMARAGateOf(unit) < 0,
          @"au: Apple's AUDelay opened while armed isn't bound and the arming stays");
    check(setUp(unit) == noErr && renderBlock(unit, 0) == noErr, @"au: its Initialize and render pass through the rebound calls");
    shimDispose(graph);
    FLMARASetPending(nil);

    AudioComponentDescription melodyne = {'aumf', 'MPLG', 'CLMY', 0, 0};
    if (!AudioComponentFindNext(NULL, &melodyne)) {
        printf("SKIP au: Melodyne's Audio Unit isn't installed\n");
        return;
    }
    // FL opens Melodyne's AU with a binding pending: bound inside FL's open, before its first Initialize.
    __block FLMARADocument *doc = nil;
    __block const ARAPlugInExtensionInstance *bound = NULL;
    __block BOOL gated = NO;
    FLMARASetPending(^(void *plug, FLMARAFormat format) {
        NSString *e = nil;
        doc = format == FLMARAFormatAU ? [FLMARADocument documentForFactory:ops->factory(plug) error:&e] : nil;
        bound = doc ? ops->bind(plug, doc.controller) : NULL;
        gated = bound && ops->gateInstall(plug);
    });
    graph = NULL;
    unit = NULL;
    OSStatus opened = shimOpen(&melodyne, &graph, &unit);
    const ARAFactory *factory = doc ? doc.factory : NULL;
    check(opened == noErr && bound && gated && !FLMARAPending() && factory && !strcmp(factory->plugInName, "Melodyne"),
          [NSString stringWithFormat:@"au: Melodyne's AU bound as FL opened it (%s %s), the arming used", factory ? factory->plugInName : "",
                                     factory ? factory->version : ""]);
    if (!bound) return;
    FLMARASourceSpec *source = testSource();
    FLMARARegionSpec *first = region(source, 0.5, 0.75, 1);
    NSString *error = nil;
    check([doc stageTrack:1 name:@"Track 1" regions:@[first] archive:nil error:&error] && [doc swapTrack:1 on:bound] == 1,
          @"au: a region given to its playback renderer before FL's first Initialize");
    [doc retireTrack:1];
    check(setUp(unit) == noErr, @"au: FL's setup and Initialize through its host");
    measure(unit, @[first], &inside, &outside, &worst);
    check(inside > 1 && outside < inside * 1e-3, [NSString stringWithFormat:@"au: the region rendered at its place (energy %.1f inside, %.3g outside, "
                                                                            @"worst %.2g against the source)", inside, outside, worst]);

    // Clips added while FL renders: the mod's window (FL's Uninitialize and Initialize inside it recorded only).
    FLMARARegionSpec *second = region(source, 1.5, 0.75, 2);
    gPlayed = unit;
    atomic_store(&gPlaying, 1);
    pthread_t thread;
    pthread_create(&thread, NULL, player, NULL);
    usleep(200000);
    double gap = 0;
    __block BOOL staged = NO;
    __block OSStatus midi = -1;
    BOOL done = FLMARAWithGate(unit, ^{
        NSString *e = nil;
        midi = shimMidi(unit, 0x90, 60, 100);  // FL's MIDI inside the window: dropped, never reaching the uninitialized unit
        shimUninitialize(unit);  // FL changing its rate inside the window: recorded, not passed on
        staged = [doc stageTrack:1 name:@"Track 1" regions:@[first, second] archive:nil error:&e] && [doc swapTrack:1 on:bound] == 2;
        [doc retireTrack:1];
        shimInitialize(unit);
    }, &gap);
    usleep(200000);
    atomic_store(&gPlaying, 0);
    pthread_join(thread, NULL);
    check(done && staged, [NSString stringWithFormat:@"au: a region added through the mod's window while a thread renders (%.1f ms)", gap]);
    check(midi == noErr, @"au: FL's MIDI inside the window dropped by the gate");
    measure(unit, @[first, second], &inside, &outside, &worst);
    check(inside > 2 && outside < inside * 1e-3, [NSString stringWithFormat:@"au: both regions render after the window (energy %.1f inside, "
                                                                            @"%.3g outside)", inside, outside]);

    // A region moved in time while FL plays (FL's clip drag: in place, ARA's property update): the frames after the
    // move that don't match the region at its new place, in real-time blocks (Melodyne renders ahead). The playing
    // region shifted by 0.1 s at 0.74 s, inside it (without the mod's relocate, Melodyne keeps playing the old place).
    FLMARARegionSpec *moved = region(source, 0.6, 0.75, 1);
    int wrong = 0;
    float want[2][1];
    for (int64_t pos = 0; pos < (int64_t)(2.5 * kAURate); pos += kAUBlock) {
        if (pos == 64 * kAUBlock) {
            check([doc moveTracks:@{@1: @[moved, second]} on:bound], @"au: the playing region moved in place while FL plays");
            FLMARAGateRelocate(unit);
        }
        renderBlock(unit, pos);
        usleep(11000);
        for (int i = 0; pos >= 64 * kAUBlock && i < kAUBlock; i++) {
            int64_t p = pos + i;
            FLMARARegionSpec *in = nil;
            for (FLMARARegionSpec *r in @[moved, second])
                if (p >= llround(r.start * kAURate) && p < llround((r.start + r.duration) * kAURate)) in = r;
            float *buffers[2] = {&want[0][0], &want[1][0]};
            want[0][0] = want[1][0] = 0;
            if (in) in.source.read(in.source.readContext, p - llround(in.start * kAURate), 1, 2, (void *const *)buffers, false);
            wrong += fabsf(gOut[0][i] - want[0][0]) > 1e-3f || fabsf(gOut[1][i] - want[1][0]) > 1e-3f;
        }
    }
    check(wrong == 0, [NSString stringWithFormat:@"au: after the move every frame plays the region at its new place (%d wrong)", wrong]);

    NSData *state = ops->state(unit);
    check(state.length > 0 && ops->setState(unit, state), [NSString stringWithFormat:@"au: its own state read (%lu bytes) and set",
                                                                                     (unsigned long)state.length]);

    // FL disposes the unit's graph: out of render state, the session told, the gate gone; then the document goes.
    __block BOOL ended = NO;
    FLMARASetTerminated(^(void *plug) {
        ended = plug == unit;
        [doc unassignTrack:1 from:bound];
    });
    shimDispose(graph);
    check(ended && FLMARAGateOf(unit) < 0, @"au: FL's dispose ended the binding first, its gate gone");
    FLMARASetTerminated(nil);
    [doc destroy];
    check([FLMARADocument assertCount] == 0, @"au: no ARA API violation reported");
}
