// Dev measurements on a VST3 slot's plug-in (ara_dev.h): ara_time, ara_probe and ara_null, each through a copy of the
// plug-in's vtable with one method replaced, replied once the measurement ends.
#import "ara_dev.h"
#import "ara_fl.h"
#import "ara_vst3.h"
#import "anchors.h"
#import "dev.h"
#import "fl_native.h"

#import <mach/mach_time.h>
#import <stdatomic.h>

// Dev measurement: the plug-in's process() time per block, sampled for `ms` through a copy of its IAudioProcessor
// vtable with slot 9 timed. On the audio thread only mach_absolute_time and plain stores, no locks or allocation.
enum { kTimedMax = 16384 };
static void **gTimedOriginal;
static _Atomic uint32_t gTimedCount;
static uint32_t gTimed[kTimedMax];
static _Atomic int32_t gTimedSamples;

static int32_t timedProcess(void *self, void *data) {
    uint64_t t0 = mach_absolute_time();
    int32_t r = ((int32_t (*)(void *, void *))gTimedOriginal[9])(self, data);
    uint64_t t = mach_absolute_time() - t0;
    uint32_t n = atomic_fetch_add_explicit(&gTimedCount, 1, memory_order_relaxed);
    if (n < kTimedMax) gTimed[n] = (uint32_t)MIN(t, UINT32_MAX);
    atomic_store_explicit(&gTimedSamples, *(int32_t *)((uint8_t *)data + 8), memory_order_relaxed);  // ProcessData.numSamples
    return r;
}

// Dev probe: what FL calls on a slot's plug-in for `ms` (setActive, setProcessing with their values and times, and the
// longest pause between process calls), to see what FL's slot on/off does. Copies of the two vtables; no locks.
typedef struct { uint64_t t; uint32_t processed; uint8_t kind, value; } ProbeEvent;  // kind 1 setActive, 2 setProcessing
static ProbeEvent gProbe[64];
static _Atomic uint32_t gProbeN, gProbeProcessed;
static _Atomic uint64_t gProbeLast, gProbeGap, gProbeGapAt;
static void **gProbeComp, **gProbeProc;
static void probeNote(uint8_t kind, uint8_t value) {
    uint32_t k = atomic_fetch_add(&gProbeN, 1);
    if (k < 64) gProbe[k] = (ProbeEvent){mach_absolute_time(), atomic_load(&gProbeProcessed), kind, value};
}
static int32_t probeSetActive(void *self, uint8_t on) {
    probeNote(1, on);
    return ((int32_t (*)(void *, uint8_t))gProbeComp[11])(self, on);
}
static int32_t probeSetProcessing(void *self, uint8_t on) {
    probeNote(2, on);
    return ((int32_t (*)(void *, uint8_t))gProbeProc[8])(self, on);
}
static int32_t probeProcess(void *self, void *data) {
    uint64_t now = mach_absolute_time(), last = atomic_exchange(&gProbeLast, now);
    if (last && now - last > atomic_load(&gProbeGap)) {
        atomic_store(&gProbeGap, now - last);
        atomic_store(&gProbeGapAt, last);
    }
    atomic_fetch_add(&gProbeProcessed, 1);
    return ((int32_t (*)(void *, void *))gProbeProc[9])(self, data);
}

static void probeSlot(NSDictionary *a, FLMReply reply) {
    FLMARASlot chain;
    NSString *why = nil;
    NSInteger off = FLMAnchorField(@"ara_vst3_processor");
    if (gProbeProc || !FLMARASlotAt([a[@"mixer"] intValue], [a[@"slot"] intValue], &chain, &why) || off < 0 || !chain.component ||
        chain.format != FLMARAFormatVST3) {
        reply(nil, gProbeProc ? @"a probe runs" : why ?: chain.format != FLMARAFormatVST3 ? @"a VST3 plug-in's slot only" : @"anchors missing");
        return;
    }
    void *processor = *(void **)(chain.hosted + off), *component = chain.component;
    void **procCopy = FLMVst3VtableCopy(processor), **compCopy = FLMVst3VtableCopy(component);  // never freed (dev)
    if (!processor || !procCopy || !compCopy) {
        reply(nil, @"the vtables can't be copied");
        return;
    }
    gProbeProc = *(void ***)processor;
    gProbeComp = *(void ***)component;
    atomic_store(&gProbeN, 0);
    atomic_store(&gProbeProcessed, 0);
    atomic_store(&gProbeLast, 0);
    atomic_store(&gProbeGap, 0);
    procCopy[8] = (void *)probeSetProcessing;
    procCopy[9] = (void *)probeProcess;
    compCopy[11] = (void *)probeSetActive;
    uint64_t t0 = mach_absolute_time();
    *(void ***)processor = procCopy;
    *(void ***)component = compCopy;
    double ms = MAX(100, MIN([a[@"ms"] doubleValue] ?: 3000, 60000));
    __block double offAt = -1, onAt = -1;
    if ([a[@"toggle"] boolValue]) {  // FL's own slot switch, off at 500 ms and on at 1500 ms
        int mixer = [a[@"mixer"] intValue], slot = [a[@"slot"] intValue];
        void (^flip)(BOOL, double *) = ^(BOOL on, double *at) {
            FLMNativeSlotEnable(mixer, slot, on);
            mach_timebase_info_data_t tb;
            mach_timebase_info(&tb);
            *at = (double)(mach_absolute_time() - t0) * tb.numer / tb.denom / 1e6;
        };
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 500 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ flip(NO, &offAt); });
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 1500 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ flip(YES, &onAt); });
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(ms * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
        *(void ***)processor = gProbeProc;
        *(void ***)component = gProbeComp;
        usleep(50000);
        gProbeProc = gProbeComp = NULL;
        mach_timebase_info_data_t tb;
        mach_timebase_info(&tb);
        double (^msOf)(uint64_t) = ^double(uint64_t t) { return t ? (double)(t - t0) * tb.numer / tb.denom / 1e6 : -1; };
        NSMutableArray *events = [NSMutableArray array];
        for (uint32_t k = 0; k < MIN(atomic_load(&gProbeN), 64u); k++)
            [events addObject:@{@"ms": @(msOf(gProbe[k].t)), @"call": gProbe[k].kind == 1 ? @"setActive" : @"setProcessing",
                                @"value": @(gProbe[k].value), @"processed_before": @(gProbe[k].processed)}];
        reply(@{@"events": events, @"process_calls": @(atomic_load(&gProbeProcessed)), @"off_replied_ms": @(offAt), @"on_replied_ms": @(onAt),
                @"longest_pause_ms": @((double)atomic_load(&gProbeGap) * tb.numer / tb.denom / 1e6),
                @"pause_from_ms": @(msOf(atomic_load(&gProbeGapAt)))}, nil);
    });
}

static void timeProcess(NSDictionary *a, FLMReply reply) {
    FLMARASlot chain;
    NSString *why = nil;
    NSInteger off = FLMAnchorField(@"ara_vst3_processor");
    if (gTimedOriginal || !FLMARASlotAt([a[@"mixer"] intValue], [a[@"slot"] intValue], &chain, &why) || off < 0 ||
        chain.format != FLMARAFormatVST3) {
        reply(nil, gTimedOriginal ? @"a measurement runs" : why ?: chain.format != FLMARAFormatVST3 ? @"a VST3 plug-in's slot only" : @"anchors missing");
        return;
    }
    void *processor = *(void **)(chain.hosted + off);
    void **copy = FLMVst3VtableCopy(processor);  // the copy is never freed (a few KB per measurement)
    if (!processor || !copy) {
        reply(nil, @"the processor's vtable can't be copied");
        return;
    }
    gTimedOriginal = *(void ***)processor;
    copy[9] = (void *)timedProcess;
    atomic_store(&gTimedCount, 0);
    *(void ***)processor = copy;  // one aligned store: the audio thread sees either table
    double ms = MAX(100, MIN([a[@"ms"] doubleValue] ?: 10000, 120000));
    double rate = [FLMARAHostedState(chain.hosted)[@"fl_rate"] doubleValue];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(ms * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
        *(void ***)processor = gTimedOriginal;
        usleep(50000);  // a block in flight through the copy ends
        gTimedOriginal = NULL;
        uint32_t n = MIN(atomic_load(&gTimedCount), (uint32_t)kTimedMax);
        mach_timebase_info_data_t tb;
        mach_timebase_info(&tb);
        NSMutableArray<NSNumber *> *us = [NSMutableArray arrayWithCapacity:n];
        for (uint32_t i = 0; i < n; i++) [us addObject:@((double)gTimed[i] * tb.numer / tb.denom / 1000.0)];
        [us sortUsingSelector:@selector(compare:)];
        double sum = 0;
        for (NSNumber *v in us) sum += v.doubleValue;
        int32_t samples = atomic_load(&gTimedSamples);
        double budget = rate > 0 ? samples / rate * 1e6 : 0;
        reply(@{@"blocks": @(n), @"block_samples": @(samples), @"budget_us": @(budget), @"mean_us": @(n ? sum / n : 0),
                @"p50_us": n ? us[n / 2] : @0, @"p99_us": n ? us[MIN(n - 1, n * 99 / 100)] : @0, @"max_us": n ? us.lastObject : @0,
                @"over_half_budget": @([[us indexesOfObjectsPassingTest:^BOOL(NSNumber *v, NSUInteger i, BOOL *stop) {
                    return budget > 0 && v.doubleValue > budget / 2;
                }] count])}, nil);
    });
}

// Dev null test: for `ms`, every block FL hands the plug-in is kept twice, as it came in (FL's own playback of the
// strip: the clips through their channel) and as the plug-in put it out (its ARA rendering of the same clips), then
// compared on the main thread. The audio thread only copies into buffers allocated before (no locks, no allocation).
enum { kNullMax = 44100 * 20 };
static float *gNullIn[2], *gNullOut[2];
static _Atomic int64_t gNullFrames;
static int32_t gNullChannels;

static int32_t nullProcess(void *self, void *data) {
    // VST3's ProcessData: symbolicSampleSize +4, numSamples +8, numInputs +12, numOutputs +16, inputs +24, outputs
    // +32; an AudioBusBuffers: numChannels +0, channelBuffers32 +16.
    uint8_t *d = data;
    int32_t n = *(int32_t *)(d + 8), sampleSize = *(int32_t *)(d + 4);
    int32_t numIn = *(int32_t *)(d + 12), numOut = *(int32_t *)(d + 16);
    uint8_t *in = *(uint8_t **)(d + 24), *out = *(uint8_t **)(d + 32);
    int64_t at = atomic_load_explicit(&gNullFrames, memory_order_relaxed);
    BOOL take = sampleSize == 0 && numIn > 0 && numOut > 0 && in && out && n > 0 && at + n <= kNullMax;
    float **inBufs = take ? *(float ***)(in + 16) : NULL;
    int32_t channels = take ? MIN(2, *(int32_t *)in) : 0;
    for (int c = 0; c < channels; c++) memcpy(gNullIn[c] + at, inBufs[c], (size_t)n * sizeof(float));
    int32_t r = ((int32_t (*)(void *, void *))gTimedOriginal[9])(self, data);
    if (take) {
        float **outBufs = *(float ***)(out + 16);
        for (int c = 0; c < MIN(channels, *(int32_t *)out); c++) memcpy(gNullOut[c] + at, outBufs[c], (size_t)n * sizeof(float));
        gNullChannels = channels;
        atomic_store_explicit(&gNullFrames, at + n, memory_order_relaxed);
    }
    return r;
}

static double dbfs(double v) { return v > 0 && isfinite(v) ? 20 * log10(v) : v > 0 ? 999 : -999; }  // JSON has no infinities: -999 is silence

static void nullTest(NSDictionary *a, FLMReply reply) {
    FLMARASlot chain;
    NSString *why = nil;
    NSInteger off = FLMAnchorField(@"ara_vst3_processor");
    if (gTimedOriginal || !FLMARASlotAt([a[@"mixer"] intValue], [a[@"slot"] intValue], &chain, &why) || off < 0 ||
        chain.format != FLMARAFormatVST3) {
        reply(nil, gTimedOriginal ? @"a measurement runs" : why ?: chain.format != FLMARAFormatVST3 ? @"a VST3 plug-in's slot only" : @"anchors missing");
        return;
    }
    for (int c = 0; c < 2; c++) {
        if (!gNullIn[c]) gNullIn[c] = calloc(kNullMax, sizeof(float));
        if (!gNullOut[c]) gNullOut[c] = calloc(kNullMax, sizeof(float));
    }
    void *processor = *(void **)(chain.hosted + off);
    void **copy = FLMVst3VtableCopy(processor);  // never freed (a few KB per run)
    if (!processor || !copy) {
        reply(nil, @"the processor's vtable can't be copied");
        return;
    }
    gTimedOriginal = *(void ***)processor;
    copy[9] = (void *)nullProcess;
    atomic_store(&gNullFrames, 0);
    *(void ***)processor = copy;
    double ms = MAX(100, MIN([a[@"ms"] doubleValue] ?: 5000, 19000));
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(ms * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
        *(void ***)processor = gTimedOriginal;
        usleep(50000);
        gTimedOriginal = NULL;
        int64_t frames = atomic_load(&gNullFrames);
        double peakIn = 0, peakOut = 0, peakDiff = 0, dot = 0, energyIn = 0;
        int64_t nonzero = 0, worstAt = -1;
        for (int c = 0; c < gNullChannels; c++)
            for (int64_t i = 0; i < frames; i++) {
                double x = gNullIn[c][i], y = gNullOut[c][i], e = fabs(y - x);
                if (isnan(y) || isinf(y)) e = INFINITY;
                peakIn = MAX(peakIn, fabs(x));
                peakOut = MAX(peakOut, fabs(y));
                if (e > peakDiff) {
                    peakDiff = e;
                    worstAt = i;
                }
                dot += x * y;
                energyIn += x * x;
                nonzero += x != 0;
            }
        NSString *dump = a[@"dump"];  // dev: the captured blocks as raw 32-bit floats, one file per side and channel
        for (int c = 0; dump && c < gNullChannels; c++) {
            [[NSData dataWithBytes:gNullIn[c] length:(NSUInteger)frames * sizeof(float)] writeToFile:[NSString stringWithFormat:@"%@-in-%d.f32", dump, c] atomically:NO];
            [[NSData dataWithBytes:gNullOut[c] length:(NSUInteger)frames * sizeof(float)] writeToFile:[NSString stringWithFormat:@"%@-out-%d.f32", dump, c] atomically:NO];
        }
        // Where each side first rises above -60 dBFS: the onset offset in samples.
        int64_t onsetIn = -1, onsetOut = -1;
        for (int64_t i = 0; i < frames && (onsetIn < 0 || onsetOut < 0); i++) {
            if (onsetIn < 0 && fabs(gNullIn[0][i]) > 0.001) onsetIn = i;
            if (onsetOut < 0 && fabs(gNullOut[0][i]) > 0.001) onsetOut = i;
        }
        // The best whole-sample shift of the output against the input (±64), on the loudest 2 s.
        int best = 0;
        double bestErr = INFINITY;
        for (int shift = -64; shift <= 64; shift++) {
            double err = 0;
            for (int64_t i = 64; i < MIN(frames - 64, (int64_t)88200); i++) err += fabs(gNullOut[0][i + shift] - gNullIn[0][i]);
            if (err < bestErr) {
                bestErr = err;
                best = shift;
            }
        }
        reply(@{@"frames": @(frames), @"channels": @(gNullChannels), @"peak_in_dbfs": @(dbfs(peakIn)), @"peak_out_dbfs": @(dbfs(peakOut)),
                @"peak_diff_dbfs": @(dbfs(peakDiff)), @"worst_frame": @(worstAt), @"gain_fit": @(energyIn > 0 ? dot / energyIn : 0),
                @"input_samples_nonzero": @(nonzero), @"best_shift": @(best), @"onset_in": @(onsetIn), @"onset_out": @(onsetOut)}, nil);
    });
}

void FLMARADevMeasureRegister(void) {
    FLMDevRegister(@"ara_null", ^(NSDictionary *a, FLMReply reply) { nullTest(a, reply); });  // {"mixer", "slot", "ms"}
    FLMDevRegister(@"ara_time", ^(NSDictionary *a, FLMReply reply) { timeProcess(a, reply); });  // {"mixer", "slot", "ms"}
    FLMDevRegister(@"ara_probe", ^(NSDictionary *a, FLMReply reply) { probeSlot(a, reply); });  // {"mixer", "slot", "ms"}
}
