// The Splice mod's pure decisions (splice_logic.h).
#import "splice_logic.h"

FLMSPLOpenAction FLMSPLOpenDecision(BOOL tabCurrent, BOOL browserVisible, BOOL keyboardInside) {
    if (!tabCurrent || !browserVisible) return FLMSPLOpenShow;
    return keyboardInside ? FLMSPLOpenBack : FLMSPLOpenFocus;
}

NSString *FLMSPLStatusText(FLMSPLState state, int status) {
    switch (state) {
        case FLMSPLLoading: return @"Loading Splice Sounds…";
        case FLMSPLMissing: return @"Splice Sounds isn't installed.";
        case FLMSPLFailed: return [NSString stringWithFormat:@"Splice Sounds could not be loaded (%d).", status];
        case FLMSPLGuarded: return @"Splice Sounds did not finish loading last time.";
        case FLMSPLIdle:
        case FLMSPLReady:
        case FLMSPLUnloaded: return @"";  // nothing to say: the plug-in is there, or loads when the tab is shown
    }
    return @"";
}

NSString *FLMSPLStatusAction(FLMSPLState state, BOOL spliceAppInstalled) {
    switch (state) {
        case FLMSPLMissing: return spliceAppInstalled ? @"Open Splice" : @"Open splice.com";
        case FLMSPLFailed: return @"Try again";
        case FLMSPLGuarded: return @"Load";
        default: return nil;
    }
}

double FLMSPLTicksOffset(double offset, double lastTicks, double ticks, double expected, int ppq, BOOL playing, BOOL wasPlaying) {
    if (!playing || !wasPlaying) return 0;
    if (ticks >= lastTicks) return offset;
    double jumped = lastTicks + MAX(expected, 0) - ticks;
    if (ppq <= 0) return offset + jumped;
    double added = round(jumped / ppq) * ppq;  // the nearest whole beat: a timer's error adds none
    // A loop rounded down (3.5 beats): one beat more, so the position never goes back.
    if (added > 0 && ticks + added < lastTicks) added += ppq;
    return offset + added;
}

float FLMSPLPeak(const float *left, const float *right, int frames) {
    float peak = 0;
    for (int i = 0; i < frames; i++) {
        if (!isfinite(left[i]) || !isfinite(right[i])) return INFINITY;  // fmaxf would pass over a NaN
        peak = fmaxf(peak, fmaxf(fabsf(left[i]), fabsf(right[i])));
    }
    return peak;
}

void FLMSPLMixAdd(float *interleaved, const float *left, const float *right, int frames, float gain) {
    for (int i = 0; i < frames; i++) {
        interleaved[2 * i] += left[i] * gain;
        interleaved[2 * i + 1] += right[i] * gain;
    }
}

double FLMSPLRunBeat(FLMSPLRun *run, double ticks, int frames, int ppq, double bpm, double rate, BOOL playing) {
    if (ppq <= 0) return 0;
    run->offset = FLMSPLTicksOffset(run->offset, run->lastTicks, ticks, run->lastRan, ppq, playing, run->wasPlaying);
    run->lastTicks = ticks;
    run->lastRan = playing && rate > 0 ? frames * bpm * ppq / (60 * rate) : 0;
    run->wasPlaying = playing;
    return (ticks + run->offset) / ppq;
}

int FLMSPLIconGlyph(NSString *setting) {
    if ([setting isEqual:@"box"]) return 0xf118;
    if ([setting isEqual:@"wave"]) return 0xf121;
    return 0xf131;  // cart, also for anything unknown
}

BOOL FLMSPLIconIsLogo(NSString *setting) { return [setting isEqual:@"logo"]; }

BOOL FLMSPLShouldUnload(double minutesHidden, NSString *setting) {
    int minutes = [@[@"5", @"30"] containsObject:setting ?: @""] ? setting.intValue : 0;
    return minutes > 0 && minutesHidden >= minutes;
}

NSRect FLMSPLChainFrame(NSRect current, NSSize area, BOOL between) {
    if (between) area.width = MAX(area.width, NSWidth(current));
    return (NSRect){NSZeroPoint, area};
}

void FLMSPLSplit(const float *interleaved, float *left, float *right, int frames) {
    for (int i = 0; i < frames; i++) {
        left[i] = interleaved[2 * i];
        right[i] = interleaved[2 * i + 1];
    }
}

FLMSPLListenMode FLMSPLListenModeOf(NSString *setting) {
    if ([setting isEqual:@"off"]) return FLMSPLListenOff;
    return [setting isEqual:@"tab"] ? FLMSPLListenTab : FLMSPLListenAsk;
}

const double FLMSPLListenHold = 60;  // seconds; one fixed time on purpose, not a setting
// Splice's page ends a capture after 8 bars and refuses one under a bar; the plug-in is told 4/4, so 32 and 4 beats
// (34: two beats' margin for Splice's own count).
static const double kCaptureBeats = 34, kBarBeats = 4;

BOOL FLMSPLListenStep(FLMSPLListen *s, FLMSPLListenMode mode, BOOL asked, BOOL tabShown, BOOL playing, BOOL started, FLMSPLRunLength run,
                      double now, BOOL *mute) {
    BOOL ask = mode == FLMSPLListenAsk;
    if (mode == FLMSPLListenOff) s->on = NO;
    else if (asked) {  // Ask: on, or off when it was on. Tab: on. A run already playing is never the request's capture
        s->on = !ask || !s->on;
        s->busyAt = now;
        s->fresh = NO;
    }
    if (mode == FLMSPLListenTab && tabShown) {
        s->on = YES;
        s->busyAt = now;
    }
    // FL stopped since the last step, or stopped and started again between two steps (then the run that ended is the
    // one before the current): a capture of a bar or more is over.
    BOOL ended = (!playing && s->wasPlaying) || (started && s->wasPlaying);
    if (ask && s->on && s->fresh && ended && (started ? run.before : run.beats) >= kBarBeats) s->on = NO;
    if (started) s->fresh = s->on && !asked;  // Splice starts a capture when the Listener is there, not before it was
    BOOL moved = run.beats != s->lastRan || started;
    s->lastRan = run.beats;
    // A transport that stopped moving (no device) keeps nothing.
    if (s->on && s->fresh && playing && moved) s->busyAt = now;
    // Splice ended its capture at 8 bars.
    if (ask && s->on && s->fresh && playing && run.beats > kCaptureBeats) s->on = NO;
    if (s->on && now - s->busyAt >= FLMSPLListenHold) s->on = NO;
    // Muted from the request on, so FL's first chunk of the run is already clean.
    *mute = ask && s->on && (s->fresh || !playing);
    s->wasPlaying = playing;
    if (!playing) s->fresh = NO;
    return s->on;
}
