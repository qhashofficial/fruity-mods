// The Splice mod's Audio Unit host (au_host) against Apple's DLS synth, outside FL: load, view, render with the host
// callbacks, sample rate, unload; a component that doesn't exist. No audio device is opened and no window shown. Run
// from the repo root by tests/native/run.sh. Prints PASS/FAIL lines; exit status = number of failures.
#import <Cocoa/Cocoa.h>
#import "au_host.h"

static int failures;

static void check(BOOL ok, NSString *what) {
    printf("%s %s\n", ok ? "PASS" : "FAIL", what.UTF8String);
    if (!ok) failures++;
}

static OSType fourcc(const char *s) { return (OSType)((s[0] << 24) | (s[1] << 16) | (s[2] << 8) | s[3]); }

// 100 renders of 512 frames: every status, and the largest sample.
static BOOL renders(FLMSPLAUHost *host, int count, float *peak) {
    float l[512], r[512];
    AudioBufferList *abl = calloc(1, sizeof(AudioBufferList) + sizeof(AudioBuffer));
    AudioTimeStamp ts = {.mSampleTime = 0, .mFlags = kAudioTimeStampSampleTimeValid};
    BOOL ok = YES;
    *peak = 0;
    for (int i = 0; i < count; i++) {
        abl->mNumberBuffers = 2;
        abl->mBuffers[0] = (AudioBuffer){1, sizeof l, l};
        abl->mBuffers[1] = (AudioBuffer){1, sizeof r, r};
        ok = ok && [host render:abl frames:512 time:&ts] == noErr;
        for (int k = 0; k < 512; k++) *peak = fmaxf(*peak, fmaxf(fabsf(((float *)abl->mBuffers[0].mData)[k]), fabsf(((float *)abl->mBuffers[1].mData)[k])));
        ts.mSampleTime += 512;
    }
    free(abl);
    return ok;
}

// One render of 512 frames: its status.
static OSStatus renderOne(FLMSPLAUHost *host) {
    float l[512], r[512];
    AudioBufferList *abl = calloc(1, sizeof(AudioBufferList) + sizeof(AudioBuffer));
    abl->mNumberBuffers = 2;
    abl->mBuffers[0] = (AudioBuffer){1, sizeof l, l};
    abl->mBuffers[1] = (AudioBuffer){1, sizeof r, r};
    AudioTimeStamp ts = {.mFlags = kAudioTimeStampSampleTimeValid};
    OSStatus st = [host render:abl frames:512 time:&ts];
    free(abl);
    return st;
}

// An effect (Apple's low-pass filter) gets the caller's audio on its input: a constant in comes out as that constant.
static void test_effect(void) {
    FLMSPLAUHost *fx = [[FLMSPLAUHost alloc] initWithType:fourcc("aufx") subtype:fourcc("lpas") manufacturer:fourcc("appl")];
    check(!FLMSPLAUHostReady(fx), @"au_host: an effect not loaded is not ready");
    [fx loadAtSampleRate:48000];
    check(fx.state == FLMSPLReady && FLMSPLAUHostReady(fx),
          [NSString stringWithFormat:@"au_host: Apple's low-pass Ready (state %d, status %d)", fx.state, (int)fx.status]);
    static float inL[777], inR[777], outL[777], outR[777];
    for (int i = 0; i < 777; i++) {
        inL[i] = 0.5f;
        inR[i] = -0.25f;
    }
    struct { AudioBufferList list; AudioBuffer second; } b;
    AudioTimeStamp ts = {.mFlags = kAudioTimeStampSampleTimeValid};
    OSStatus st = noErr;
    const float *l = outL, *r = outR;
    for (int i = 0; i < 40 && !st; i++) {  // uneven lengths, as FL's chunks
        UInt32 n = (UInt32)(i % 2 ? 777 : 197);
        b.list.mNumberBuffers = 2;
        b.list.mBuffers[0] = (AudioBuffer){1, n * sizeof(float), outL};
        b.list.mBuffers[1] = (AudioBuffer){1, n * sizeof(float), outR};
        st = FLMSPLAUHostProcess(fx, 48000, inL, inR, &b.list, n, &ts);
        ts.mSampleTime += n;
        l = b.list.mBuffers[0].mData;
        r = b.list.mBuffers[1].mData;
    }
    check(st == noErr && fabsf(l[100] - 0.5f) < 0.01f && fabsf(r[100] + 0.25f) < 0.01f,
          [NSString stringWithFormat:@"au_host: the effect hears the caller's two channels (status %d, %.3f, %.3f)", (int)st, l[100], r[100]]);
    for (int i = 0; i < 40 && !st; i++) {
        b.list.mNumberBuffers = 2;
        b.list.mBuffers[0] = (AudioBuffer){1, 512 * sizeof(float), outL};
        b.list.mBuffers[1] = (AudioBuffer){1, 512 * sizeof(float), outR};
        st = FLMSPLAUHostRender(fx, 48000, &b.list, 512, &ts);
        ts.mSampleTime += 512;
        l = b.list.mBuffers[0].mData;
    }
    check(st == noErr && fabsf(l[100]) < 0.001f,
          [NSString stringWithFormat:@"au_host: an effect rendered without input hears silence (status %d, %.4f)", (int)st, l[100]]);
    [fx setSampleRate:44100];
    b.list.mNumberBuffers = 2;
    b.list.mBuffers[0] = (AudioBuffer){1, 256 * sizeof(float), outL};
    b.list.mBuffers[1] = (AudioBuffer){1, 256 * sizeof(float), outR};
    check(FLMSPLAUHostProcess(fx, 44100, inL, inR, &b.list, 256, &ts) == noErr, @"au_host: the effect renders after a rate change");
    [fx unload];
    check(!FLMSPLAUHostReady(fx) && FLMSPLAUHostProcess(fx, 44100, inL, inR, &b.list, 256, &ts) == kAudioUnitErr_Uninitialized,
          @"au_host: an unloaded effect is not ready and not rendered");
}

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];

        __block int transportCalls = 0;
        NSMutableArray<NSNumber *> *states = [NSMutableArray array];
        FLMSPLAUHost *host = [[FLMSPLAUHost alloc] initWithType:fourcc("aumu") subtype:fourcc("dls ") manufacturer:fourcc("appl")];
        host.transport = ^FLMSPLTransport(void) {
            transportCalls++;
            return (FLMSPLTransport){.bpm = 140, .beat = 9.5, .playing = YES};
        };
        __weak FLMSPLAUHost *weak = host;
        host.changed = ^{ [states addObject:@(weak.state)]; };
        check(host.state == FLMSPLIdle, @"au_host: a new host is Idle");
        float peak = 1;
        check(renderOne(host) == kAudioUnitErr_Uninitialized, @"au_host: render before load: not initialized");

        [host loadAtSampleRate:48000];
        check(host.state == FLMSPLReady && host.status == noErr, [NSString stringWithFormat:@"au_host: DLS synth Ready (state %d, status %d)",
                                                                                            host.state, (int)host.status]);
        check([states isEqual:(@[@(FLMSPLLoading), @(FLMSPLReady)])], [NSString stringWithFormat:@"au_host: changed for Loading then Ready (%@)",
                                                                                                   [states componentsJoinedByString:@","]]);
        printf("note: DLS synth's Cocoa view: %s\n", host.view ? NSStringFromClass(host.view.class).UTF8String : "none");
        check(renders(host, 100, &peak) && peak == 0, [NSString stringWithFormat:@"au_host: 100 renders of 512 frames: status 0, silence (peak %g)", peak]);
        // FL mixes in chunks of uneven length (a tick, the rest of a buffer): every length up to the slice limit
        // renders.
        {
            static float l[8192], r[8192];
            struct { AudioBufferList list; AudioBuffer second; } b;
            AudioBufferList *abl = &b.list;
            AudioTimeStamp ts = {.mFlags = kAudioTimeStampSampleTimeValid};
            BOOL ok = YES;
            for (NSNumber *n in @[@1, @7, @197, @512, @4096, @8192]) {
                abl->mNumberBuffers = 2;
                abl->mBuffers[0] = (AudioBuffer){1, n.unsignedIntValue * 4, l};
                abl->mBuffers[1] = (AudioBuffer){1, n.unsignedIntValue * 4, r};
                ok = ok && FLMSPLAUHostRender(host, host.sampleRate, abl, n.unsignedIntValue, &ts) == noErr;
                ts.mSampleTime += n.unsignedIntValue;
            }
            check(ok, @"au_host: chunks of 1, 7, 197, 512, 4096 and 8192 frames render through the C entry");
            check(FLMSPLAUHostRender(host, host.sampleRate + 1, abl, 64, &ts) == kAudioUnitErr_FormatNotSupported,
                  @"au_host: a caller at another rate gets no render");
        }

        // The host callbacks as the unit holds them: each answers from the transport block.
        HostCallbackInfo cb = {0};
        UInt32 size = sizeof cb;
        OSStatus got = AudioUnitGetProperty(host.unit, kAudioUnitProperty_HostCallbacks, kAudioUnitScope_Global, 0, &cb, &size);
        check(!got && cb.beatAndTempoProc && cb.musicalTimeLocationProc && cb.transportStateProc && cb.transportStateProc2,
              @"au_host: the unit holds all four host callbacks");
        int before = transportCalls;
        Float64 beat = 0, tempo = 0, sample = -1, downbeat = -1, cycleStart = 0, cycleEnd = 0;
        Float32 num = 0;
        UInt32 den = 0, offset = 0;
        Boolean playing = false, changed = false, cycling = true, recording = true;
        for (int i = 0; i < 100 && cb.beatAndTempoProc; i++) cb.beatAndTempoProc(cb.hostUserData, &beat, &tempo);
        if (cb.musicalTimeLocationProc) cb.musicalTimeLocationProc(cb.hostUserData, &offset, &num, &den, &downbeat);
        if (cb.transportStateProc) cb.transportStateProc(cb.hostUserData, &playing, &changed, &sample, &cycling, &cycleStart, &cycleEnd);
        check(transportCalls - before >= 100 && beat == 9.5 && tempo == 140, [NSString stringWithFormat:@"au_host: beat and tempo from the "
                                                                                                         "transport block (%d calls, beat %g, tempo %g)",
                                                                                                         transportCalls - before, beat, tempo]);
        check(num == 4 && den == 4 && downbeat == 8 && offset == (UInt32)llround(0.5 * 60 / 140 * 48000),
              [NSString stringWithFormat:@"au_host: 4/4, the bar's downbeat 8, %u samples to the next beat", (unsigned)offset]);
        check(playing && !cycling && fabs(sample - 9.5 * 60 / 140 * 48000) < 1,
              [NSString stringWithFormat:@"au_host: transport playing, not cycling, at sample %g", sample]);
        Boolean playing2 = false;
        if (cb.transportStateProc2) cb.transportStateProc2(cb.hostUserData, &playing2, &recording, &changed, &sample, &cycling, &cycleStart, &cycleEnd);
        check(playing2 && !recording, @"au_host: transport v2 playing, not recording");

        [host setSampleRate:44100];
        check(host.state == FLMSPLReady && renders(host, 4, &peak), @"au_host: at 44.1 kHz it still renders");
        [states removeAllObjects];
        [host unload];
        [host unload];
        check(host.state == FLMSPLIdle && !host.view && !host.unit, @"au_host: unload twice: Idle, no view, no unit");
        check([states isEqual:@[@(FLMSPLIdle)]], @"au_host: changed once for the unload");
        check(renderOne(host) == kAudioUnitErr_Uninitialized, @"au_host: render after unload: not initialized");

        [states removeAllObjects];
        FLMSPLAUHost *missing = [[FLMSPLAUHost alloc] initWithType:fourcc("aumu") subtype:fourcc("none") manufacturer:fourcc("none")];
        __weak FLMSPLAUHost *weakMissing = missing;
        missing.changed = ^{ [states addObject:@(weakMissing.state)]; };
        [missing loadAtSampleRate:48000];
        check(missing.state == FLMSPLMissing && !missing.view, @"au_host: a component that isn't there: Missing");
        check([states isEqual:(@[@(FLMSPLLoading), @(FLMSPLMissing)])], @"au_host: changed for Loading then Missing");
        [missing unload];
        check(missing.state == FLMSPLIdle, @"au_host: unloading a missing one: Idle");
        test_effect();
    }
    return failures;
}
