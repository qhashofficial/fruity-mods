// FL's side of Splice's audio (fl_audio.h); anchors/<build>.json names every FL function and field the hook uses.
#import <mach/mach_time.h>
#import <stdatomic.h>
#import "fl_audio.h"
#import "anchors.h"
#import "hooks.h"
#import "inline_hook.h"
#import "log.h"
#import "splice_logic.h"

enum { kMaxFrames = 8192 };  // the unit's MaximumFramesPerSlice (au_host); a longer chunk is rendered in pieces, all
                             // with the transport of the chunk's start

// Resolved at install, read on FL's audio thread.
static __unsafe_unretained FLMSPLAUHost *gHost;
static __unsafe_unretained FLMSPLAUHost *gListener;
static void (*gOrigPass)(void);
static double (*gPosition)(void);
static uint8_t *gTracks;
static void *const *gPreview;
static const int32_t *gChunk, *gPlaying, *gPpq, *gRate;
static const double *gBpm;
static const uint8_t *gRendering;
static NSInteger gStride, gTarget, gBuffer, gLock, gInput, gEnter, gLeave;

// FL's audio thread only.
static float gLeft[kMaxFrames], gRight[kMaxFrames];
static float gInLeft[kMaxFrames], gInRight[kMaxFrames];
static double gListenTime;
static bool gWasPlaying;
static double gRunSum, gRunLast;  // the run's beats played forward, the last chunk's beat
static double gSampleTime;
static FLMSPLRun gRun;

// Written there, read anywhere.
static _Atomic float gGain = 1, gPeak;
static _Atomic bool gMute;  // written on the main thread, read on the audio thread
static _Atomic int64_t gHeardFrames, gStarts;
static _Atomic double gRunBeats, gRunBefore;  // the current (or last) run's beats, and the run's before it
static _Atomic float gHeardPeak;
static _Atomic double gBeat, gTempo = 120;
static _Atomic bool gIsPlaying;
static _Atomic int64_t gChunks, gRenders, gFrames, gRateSkips;
static _Atomic uint64_t gLongest;  // mach ticks
static _Atomic int gStrip = -1;
static BOOL gHooked;

// One chunk: FL's transport, the unit's render, the add into the preview channel's strip as FL adds a channel's buffer
// (the strip's lock, the add, the lock, "input in this chunk").
static void inject(void) {
    int frames = *gChunk;
    if (frames <= 0 || *gRendering) return;  // an export never holds a preview
    atomic_fetch_add(&gChunks, 1);
    double rate = *gRate, bpm = *gBpm > 0 ? *gBpm : 120;
    BOOL playing = *gPlaying == 1;  // 2: the count-in, the song isn't moving
    atomic_store(&gTempo, bpm);
    atomic_store(&gIsPlaying, playing);
    double beat = FLMSPLRunBeat(&gRun, gPosition(), frames, *gPpq, bpm, rate, playing);
    atomic_store(&gBeat, beat);
    if (playing && !gWasPlaying) {  // every start, also between two looks of the main thread; the run counted from here
        atomic_store(&gRunBefore, gRunSum);
        gRunSum = 0;
        atomic_fetch_add(&gStarts, 1);
    } else if (playing) {
        gRunSum += fmax(beat - gRunLast, 0);  // a jump back of FL's adds nothing
    }
    gRunLast = beat;
    if (playing) atomic_store(&gRunBeats, gRunSum);  // kept after the stop: the run's length
    gWasPlaying = playing;
    void *channel = *gPreview;
    int strip = channel ? *(int32_t *)((uint8_t *)channel + gTarget) : 0;
    if (strip < 0 || strip > 500) strip = 0;  // FL's own rule for a target past its tracks: the master
    uint8_t *track = gTracks + (size_t)strip * gStride;
    float *out = *(float **)(track + gBuffer);
    void *lock = *(void **)(track + gLock);
    if (!out || !lock) return;
    for (int done = 0; done < frames;) {
        int n = MIN(frames - done, kMaxFrames);
        struct { AudioBufferList list; AudioBuffer second; } b;
        AudioBufferList *abl = &b.list;
        abl->mNumberBuffers = 2;
        abl->mBuffers[0] = (AudioBuffer){1, (UInt32)n * sizeof(float), gLeft};
        abl->mBuffers[1] = (AudioBuffer){1, (UInt32)n * sizeof(float), gRight};
        AudioTimeStamp ts = {.mSampleTime = gSampleTime, .mFlags = kAudioTimeStampSampleTimeValid};
        OSStatus st = FLMSPLAUHostRender(gHost, rate, abl, (UInt32)n, &ts);
        if (st == kAudioUnitErr_FormatNotSupported) atomic_fetch_add(&gRateSkips, 1);
        if (st != noErr) break;
        gSampleTime += n;
        const float *l = abl->mBuffers[0].mData, *r = abl->mBuffers[1].mData;  // a unit may answer with its own memory
        float peak = l && r ? FLMSPLPeak(l, r, n) * atomic_load(&gGain) : 0;
        if (peak > 0 && isfinite(peak) && !atomic_load(&gMute)) {  // silence adds nothing and leaves the strip idle; a NaN never enters FL's mixer
            ((void (*)(void *))(*(void ***)lock)[gEnter / 8])(lock);
            FLMSPLMixAdd(out + 2 * done, l, r, n, atomic_load(&gGain));
            ((void (*)(void *))(*(void ***)lock)[gLeave / 8])(lock);
            *(int32_t *)(track + gInput) = 2;
            float seen = atomic_load(&gPeak);
            while (peak > seen && !atomic_compare_exchange_weak(&gPeak, &seen, peak)) {}
        }
        atomic_fetch_add(&gRenders, 1);
        atomic_fetch_add(&gFrames, n);
        done += n;
    }
    atomic_store(&gStrip, strip);
}

// After FL's pass: the master's output of this chunk (strip 0's buffer: FL itself reads it there after the chunk mixer,
// then moves the pointer on) goes to the Listener's input. The Listener's own output is thrown away.
static void feedListener(void) {
    int frames = *gChunk;
    if (!gListener || frames <= 0 || *gRendering || !FLMSPLAUHostReady(gListener)) return;  // an export feeds nothing
    const float *master = *(float **)(gTracks + gBuffer);
    if (!master) return;
    double rate = *gRate;
    for (int done = 0; done < frames;) {
        int n = MIN(frames - done, kMaxFrames);
        FLMSPLSplit(master + 2 * done, gInLeft, gInRight, n);
        struct { AudioBufferList list; AudioBuffer second; } b;
        b.list.mNumberBuffers = 2;
        b.list.mBuffers[0] = (AudioBuffer){1, (UInt32)n * sizeof(float), gLeft};  // inject() is done with them
        b.list.mBuffers[1] = (AudioBuffer){1, (UInt32)n * sizeof(float), gRight};
        AudioTimeStamp ts = {.mSampleTime = gListenTime, .mFlags = kAudioTimeStampSampleTimeValid};
        if (FLMSPLAUHostProcess(gListener, rate, gInLeft, gInRight, &b.list, (UInt32)n, &ts) != noErr) break;
        gListenTime += n;
        float peak = FLMSPLPeak(gInLeft, gInRight, n), seen = atomic_load(&gHeardPeak);
        while (peak > seen && !atomic_compare_exchange_weak(&gHeardPeak, &seen, peak)) {}
        atomic_fetch_add(&gHeardFrames, n);
        done += n;
    }
}

// The mod's own time in a chunk (Splice Sounds' render and add, the Listener's tap), FL's pass left out.
static void passHook(void) {
    uint64_t t0 = mach_absolute_time();
    inject();
    uint64_t t1 = mach_absolute_time();
    gOrigPass();
    uint64_t t2 = mach_absolute_time();
    feedListener();
    uint64_t took = (t1 - t0) + (mach_absolute_time() - t2), longest = atomic_load(&gLongest);
    while (took > longest && !atomic_compare_exchange_weak(&gLongest, &longest, took)) {}
}

void FLMSPLAudioInstall(FLMSPLAUHost *host) {
    FLMHooksOnEngineLoaded(^{
        NSDictionary<NSString *, NSNumber *> *f = FLMAnchorFields(@[@"mixer_track_stride", @"channel_target_mixer", @"splice_strip_buffer",
                                                                    @"splice_strip_lock", @"splice_strip_input", @"engine_lock_enter", @"engine_lock_leave"]);
        gTracks = FLMAnchor(@"mixer_tracks");
        gPreview = FLMAnchor(@"splice_preview_channel");
        gChunk = FLMAnchor(@"mix_block_size");
        gPlaying = FLMAnchor(@"transport_playing");
        gPpq = FLMAnchor(@"ppq");
        gRate = FLMAnchor(@"splice_sample_rate");
        gBpm = FLMAnchor(@"splice_tempo_bpm");
        gRendering = FLMAnchor(@"splice_rendering");
        gPosition = FLMAnchor(@"splice_mix_position");
        if (!f || !gTracks || !gPreview || !gChunk || !gPlaying || !gPpq || !gRate || !gBpm || !gRendering || !gPosition) {
            FLMLog(@"Splice: FL's mixer can't be reached (anchors): Splice's previews are silent");
            return;
        }
        gStride = f[@"mixer_track_stride"].integerValue;
        gTarget = f[@"channel_target_mixer"].integerValue;
        gBuffer = f[@"splice_strip_buffer"].integerValue;
        gLock = f[@"splice_strip_lock"].integerValue;
        gInput = f[@"splice_strip_input"].integerValue;
        gEnter = f[@"engine_lock_enter"].integerValue;
        gLeave = f[@"engine_lock_leave"].integerValue;
        gHost = host;  // before the hook is in: the hook reads it
        // The hook is 16 bytes written in place. Every driver mixes inside FL's engine lock: held here, no mixer is in
        // the function while it is written (the engine already running: the mod started late).
        void **engine = FLMAnchor(@"engine_lock");
        void *lock = engine ? *engine : NULL;
        if (lock) ((void (*)(void *))(*(void ***)lock)[gEnter / 8])(lock);
        gHooked = FLMInlineHookAnchor(@"splice_mixer_pass", (void *)passHook, (void **)&gOrigPass);
        if (lock) ((void (*)(void *))(*(void ***)lock)[gLeave / 8])(lock);
        if (!gHooked) FLMLog(@"Splice: FL's mixer could not be hooked: Splice's previews are silent");
    });
}

BOOL FLMSPLAudioHooked(void) { return gHooked; }
void FLMSPLAudioSetListener(FLMSPLAUHost *listener) { gListener = listener; }
void FLMSPLAudioMutePreviews(BOOL mute) { atomic_store(&gMute, mute); }
int64_t FLMSPLAudioStarts(void) { return atomic_load(&gStarts); }
FLMSPLRunLength FLMSPLAudioRun(void) { return (FLMSPLRunLength){atomic_load(&gRunBeats), atomic_load(&gRunBefore)}; }
void FLMSPLAudioSetGain(double gain) { atomic_store(&gGain, (float)fmin(fmax(gain, 0), 1)); }
double FLMSPLAudioRate(void) { return gRate ? *gRate : 0; }

FLMSPLTransport FLMSPLAudioTransport(void) {
    return (FLMSPLTransport){atomic_load(&gTempo), atomic_load(&gBeat), atomic_load(&gIsPlaying)};
}

NSDictionary *FLMSPLAudioStats(void) {
    static mach_timebase_info_data_t base;
    if (!base.denom) mach_timebase_info(&base);
    return @{@"hooked": @(gHooked), @"chunks": @(atomic_load(&gChunks)), @"renders": @(atomic_load(&gRenders)),
             @"frames": @(atomic_load(&gFrames)), @"strip": @(atomic_load(&gStrip)), @"peak": @(atomic_exchange(&gPeak, 0.0f)),
             @"max_us": @(atomic_exchange(&gLongest, 0) * base.numer / base.denom / 1000), @"rate_skips": @(atomic_load(&gRateSkips)),
             @"rate": @(FLMSPLAudioRate()), @"starts": @(atomic_load(&gStarts)), @"heard_frames": @(atomic_load(&gHeardFrames)),
             @"heard_peak": @(atomic_exchange(&gHeardPeak, 0.0f)), @"muted": @(atomic_load(&gMute))};
}
