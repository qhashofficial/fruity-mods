// Pure tests of the Splice mod's decisions (splice_logic): no FL, no audio, no window. Built with splice_logic.m alone
// and run from the repo root by tests/native/run.sh. Prints PASS/FAIL lines; exit status = number of failures.
#import <Foundation/Foundation.h>
#import "splice_logic.h"

static int failures;

static void check(BOOL ok, NSString *what) {
    printf("%s %s\n", ok ? "PASS" : "FAIL", what.UTF8String);
    if (!ok) failures++;
}

static void test_open(void) {
    check(FLMSPLOpenDecision(NO, YES, NO) == FLMSPLOpenShow, @"splice open: tab not shown: show it");
    check(FLMSPLOpenDecision(NO, YES, YES) == FLMSPLOpenShow, @"splice open: tab not shown, keyboard inside (stale): show it");
    check(FLMSPLOpenDecision(YES, NO, NO) == FLMSPLOpenShow && FLMSPLOpenDecision(YES, NO, YES) == FLMSPLOpenShow,
          @"splice open: SPLICE is the Browser's tab but the Browser is hidden: show it");
    check(FLMSPLOpenDecision(YES, YES, NO) == FLMSPLOpenFocus, @"splice open: tab shown, keyboard elsewhere: focus Splice");
    check(FLMSPLOpenDecision(YES, YES, YES) == FLMSPLOpenBack, @"splice open: tab shown, keyboard inside: back");
}

static void test_status(void) {
    check([FLMSPLStatusText(FLMSPLReady, 0) isEqual:@""], @"splice status: Ready says nothing");
    check([FLMSPLStatusText(FLMSPLIdle, 0) isEqual:@""], @"splice status: Idle says nothing");
    check([FLMSPLStatusText(FLMSPLUnloaded, 0) isEqual:@""], @"splice status: Unloaded says nothing (it loads when shown)");
    check([FLMSPLStatusText(FLMSPLLoading, 0) isEqual:@"Loading Splice Sounds…"], @"splice status: Loading");
    check([FLMSPLStatusText(FLMSPLMissing, 0) isEqual:@"Splice Sounds isn't installed."], @"splice status: Missing");
    check([FLMSPLStatusText(FLMSPLFailed, -10875) isEqual:@"Splice Sounds could not be loaded (-10875)."],
          @"splice status: Failed names the status");
    check([FLMSPLStatusText(FLMSPLGuarded, 0) isEqual:@"Splice Sounds did not finish loading last time."], @"splice status: Guarded");
    check([FLMSPLStatusAction(FLMSPLMissing, YES) isEqual:@"Open Splice"], @"splice action: Missing with Splice's app: Open Splice");
    check([FLMSPLStatusAction(FLMSPLMissing, NO) isEqual:@"Open splice.com"], @"splice action: Missing without Splice's app: splice.com");
    check([FLMSPLStatusAction(FLMSPLFailed, YES) isEqual:@"Try again"], @"splice action: Failed: Try again");
    check([FLMSPLStatusAction(FLMSPLGuarded, NO) isEqual:@"Load"], @"splice action: Guarded: Load");
    BOOL none = YES;
    for (NSNumber *s in @[@(FLMSPLIdle), @(FLMSPLLoading), @(FLMSPLReady), @(FLMSPLUnloaded)])
        none = none && FLMSPLStatusAction(s.intValue, YES) == nil;
    check(none, @"splice action: Idle, Loading, Ready, Unloaded have none");
}

static void test_beat(void) {
    check(FLMSPLTicksOffset(0, 300, 340, 40, 96, YES, YES) == 0, @"splice position: running on: no offset");
    check(FLMSPLTicksOffset(0, 760, 32, 40, 96, YES, YES) == 768, @"splice position: FL loops 8 beats: the 8 beats are added");
    check(FLMSPLTicksOffset(0, 760, 30, 40, 96, YES, YES) == 768 && FLMSPLTicksOffset(0, 760, 35, 40, 96, YES, YES) == 768,
          @"splice position: a timer a few ticks early or late still adds whole beats");
    check(FLMSPLTicksOffset(768, 760, 32, 40, 96, YES, YES) == 1536, @"splice position: a second loop adds to the first");
    check(FLMSPLTicksOffset(0, 330, 34, 40, 96, YES, YES) == 384, @"splice position: a loop of 3.5 beats adds 4: the beat stays FL's");
    check(FLMSPLTicksOffset(0, 330, 34, 39, 96, YES, YES) == 384 && FLMSPLTicksOffset(0, 330, 34, 41, 96, YES, YES) == 384,
          @"splice position: a loop of 3.5 beats measured a tick short or long still adds 4: the position never falls back");
    check(FLMSPLTicksOffset(0, 400, 2, 10, 96, YES, YES) == 480, @"splice position: a loop of 4.25 beats adds 5, not 4");
    check(FLMSPLTicksOffset(0, 500, 498, 0, 96, YES, YES) == 0, @"splice position: a step back of two ticks adds no beat");
    check(FLMSPLTicksOffset(768, 760, 32, 40, 96, NO, YES) == 0, @"splice position: stopped: FL's own position again");
    check(FLMSPLTicksOffset(768, 760, 32, 40, 96, YES, NO) == 0, @"splice position: just started: FL's own position");
    check(FLMSPLTicksOffset(0, 760, 10, -5, 96, YES, YES) == 768, @"splice position: no negative run");
    check(FLMSPLTicksOffset(0, 760, 10, 40, 0, YES, YES) == 790, @"splice position: no ppq: the length as measured");
}

static void test_mix(void) {
    float dst[4] = {1, 1, 1, 1}, l[2] = {0.5f, -0.25f}, r[2] = {0.25f, -1};
    check(FLMSPLPeak(l, r, 2) == 1, @"splice mix: the peak is the largest sample of both channels, sign aside");
    FLMSPLMixAdd(dst, l, r, 2, 0.5f);
    check(dst[0] == 1.25f && dst[1] == 1.125f && dst[2] == 0.875f && dst[3] == 0.5f, @"splice mix: left and right added interleaved at the gain");
    float none[2] = {0, 0};
    check(FLMSPLPeak(none, none, 2) == 0, @"splice mix: silence has no peak");
    float bad[3] = {0.1f, NAN, 0.2f}, loud[3] = {0.1f, INFINITY, 0.2f}, fine[3] = {0.1f, 0.1f, 0.2f};
    check(isinf(FLMSPLPeak(bad, fine, 3)) && isinf(FLMSPLPeak(fine, bad, 3)) && isinf(FLMSPLPeak(loud, fine, 3)),
          @"splice mix: a NaN or infinite sample makes the peak infinite (the block is never added to FL's mixer)");
}

static void test_run(void) {
    // 140 bpm, PPQ 96, 44.1 kHz: FL runs 0.0050794 ticks a frame.
    FLMSPLRun run = {0};
    check(FLMSPLRunBeat(&run, 50, 128, 96, 140, 44100, NO) == 50.0 / 96, @"splice run: stopped: FL's own position");
    check(FLMSPLRunBeat(&run, 96, 128, 96, 140, 44100, YES) == 1, @"splice run: playing: FL's position in beats");
    check(FLMSPLRunBeat(&run, 383.2, 177, 96, 140, 44100, YES) == 383.2 / 96, @"splice run: it goes on with FL");
    double wrapped = FLMSPLRunBeat(&run, 0.1, 128, 96, 140, 44100, YES);  // FL looped four beats
    check(fabs(wrapped - (0.1 + 384) / 96) < 1e-9, @"splice run: FL loops: the position goes on, four whole beats added");
    check(fabs(FLMSPLRunBeat(&run, 0.8, 128, 96, 140, 44100, YES) - (0.8 + 384) / 96) < 1e-9, @"splice run: and keeps them");
    check(FLMSPLRunBeat(&run, 20, 128, 96, 140, 44100, NO) == 20.0 / 96, @"splice run: stopped again: FL's own position");
    check(FLMSPLRunBeat(&run, 20, 128, 96, 140, 44100, YES) == 20.0 / 96, @"splice run: a new start begins at FL's position");
    check(FLMSPLRunBeat(&run, 20, 128, 0, 140, 44100, YES) == 0 && FLMSPLRunBeat(&run, 20, 128, 96, 140, 0, YES) == 20.0 / 96,
          @"splice run: no PPQ: 0; no rate: still FL's position");
}

static void test_glyph(void) {
    check(FLMSPLIconGlyph(@"cart") == 0xf131, @"splice icon: cart");
    check(FLMSPLIconGlyph(@"box") == 0xf118, @"splice icon: box");
    check(FLMSPLIconGlyph(@"wave") == 0xf121, @"splice icon: wave");
    check(FLMSPLIconGlyph(@"x") == 0xf131 && FLMSPLIconGlyph(nil) == 0xf131, @"splice icon: unknown: cart");
    check(FLMSPLIconGlyph(@"logo") == 0xf131, @"splice icon: logo: the cart is FL's glyph under the mark");
    check(FLMSPLIconIsLogo(@"logo") && !FLMSPLIconIsLogo(@"cart") && !FLMSPLIconIsLogo(nil), @"splice icon: only logo is the mark");
}

static void test_unload(void) {
    check(!FLMSPLShouldUnload(1000, @"never"), @"splice unload: never: never");
    check(!FLMSPLShouldUnload(4.9, @"5") && FLMSPLShouldUnload(5, @"5"), @"splice unload: 5: at 5 minutes hidden");
    check(!FLMSPLShouldUnload(29.9, @"30") && FLMSPLShouldUnload(30, @"30"), @"splice unload: 30: at 30 minutes hidden");
    check(!FLMSPLShouldUnload(0, @"5") && !FLMSPLShouldUnload(-1, @"5"), @"splice unload: shown (no hidden time): no");
    check(!FLMSPLShouldUnload(60, nil) && !FLMSPLShouldUnload(60, @"x"), @"splice unload: unknown setting: never");
}

// The plug-in's chain sized to the area: its view and its page take the area; JUCE's view between them is never made
// narrower (its resize makes JUCE put the page back to the editor's size, which WebKit lays out first).
static void test_chain(void) {
    NSSize area = NSMakeSize(660, 743);
    check(NSEqualRects(FLMSPLChainFrame(NSMakeRect(5, 5, 1080, 720), area, NO), NSMakeRect(0, 0, 660, 743)),
          @"splice chain: the plug-in's view and its page take the area at the top left");
    check(NSEqualRects(FLMSPLChainFrame(NSMakeRect(0, 0, 1080, 720), area, YES), NSMakeRect(0, 0, 1080, 743)),
          @"splice chain: a view between keeps a width above the area's and takes the area's height");
    check(NSEqualRects(FLMSPLChainFrame(NSMakeRect(0, 0, 420, 720), area, YES), NSMakeRect(0, 0, 660, 743)),
          @"splice chain: a view between narrower than the area grows to it");
    NSRect juce = FLMSPLChainFrame(NSMakeRect(0, 0, 420, 720), area, YES);
    BOOL untouched = YES;
    for (CGFloat w = 650; w >= 250; w -= 25) untouched &= NSEqualRects(FLMSPLChainFrame(juce, NSMakeSize(w, 743), YES), juce);
    check(untouched, @"splice chain: the Browser narrowing never resizes the view between");
}

static void test_split(void) {
    float in[6] = {1, -1, 2, -2, 3, -3}, l[3] = {0}, r[3] = {0};
    FLMSPLSplit(in, l, r, 3);
    check(l[0] == 1 && l[2] == 3 && r[0] == -1 && r[2] == -3, @"splice split: interleaved stereo into two channels");
}

// FLMSPLListenStep with FL's starts seen at every step, as the audio thread's counter sees them.
// The hook as the step sees it: FL's starts, and each run's beats played forward (`beat`: the running position).
static struct { BOOL playing; double last; FLMSPLRunLength run; } hook;
static void reset(FLMSPLListen *s) {
    *s = (FLMSPLListen){0};
    hook = (typeof(hook)){0};
}
static BOOL step(FLMSPLListen *s, FLMSPLListenMode mode, BOOL asked, BOOL tab, BOOL playing, double beat, double now, BOOL *mute) {
    BOOL started = playing && !hook.playing;
    if (started) hook.run = (FLMSPLRunLength){0, hook.run.beats};
    else if (playing) hook.run.beats += MAX(beat - hook.last, 0);
    hook.last = beat;
    hook.playing = playing;
    return FLMSPLListenStep(s, mode, asked, tab, playing, started, hook.run, now, mute);
}

static void test_listen(void) {
    BOOL mute = YES;
    FLMSPLListen s;
    reset(&s);
    check(FLMSPLListenModeOf(@"off") == FLMSPLListenOff && FLMSPLListenModeOf(@"tab") == FLMSPLListenTab &&
          FLMSPLListenModeOf(@"ask") == FLMSPLListenAsk && FLMSPLListenModeOf(nil) == FLMSPLListenAsk,
          @"splice listen: the setting's modes; unknown: ask");
    check(!step(&s, FLMSPLListenOff, YES, YES, YES, 0, 0, &mute) && !mute, @"splice listen: off: never, also when asked");
    reset(&s);
    check(!step(&s, FLMSPLListenAsk, NO, YES, YES, 0, 0, &mute), @"splice listen: ask: not hosted until asked, tab shown and FL playing or not");
    check(!step(&s, FLMSPLListenAsk, NO, YES, NO, 0, 1, &mute), @"splice listen: ask: FL stopping changes nothing");
    check(step(&s, FLMSPLListenAsk, YES, NO, NO, 0, 10, &mute) && mute, @"splice listen: ask: asked: hosted, previews out until the capture");
    check(step(&s, FLMSPLListenAsk, NO, NO, NO, 0, 69.5, &mute), @"splice listen: ask: still hosted just under the hold");
    check(step(&s, FLMSPLListenAsk, NO, NO, YES, 100, 69.9, &mute) && mute, @"splice listen: ask: FL starts: the capture's run, previews stay out");
    check(step(&s, FLMSPLListenAsk, NO, NO, YES, 102, 71, &mute) && mute, @"splice listen: ask: playing keeps it");
    check(step(&s, FLMSPLListenAsk, NO, NO, NO, 7, 72, &mute) && mute, @"splice listen: ask: stopped under a bar: stays for another try, previews still out");
    check(step(&s, FLMSPLListenAsk, NO, NO, YES, 200, 80, &mute) && mute, @"splice listen: ask: the next start is a capture's run again");
    check(step(&s, FLMSPLListenAsk, NO, NO, YES, 220, 90, &mute), @"splice listen: ask: 20 beats in: hosted");
    check(!step(&s, FLMSPLListenAsk, NO, NO, NO, 7, 91, &mute) && !mute, @"splice listen: ask: stopped after a bar or more: let go");
    check(!step(&s, FLMSPLListenAsk, NO, NO, YES, 300, 95, &mute) && !mute, @"splice listen: ask: the next start is not listened to");

    reset(&s);
    step(&s, FLMSPLListenAsk, YES, NO, NO, 0, 0, &mute);
    step(&s, FLMSPLListenAsk, NO, NO, YES, 10, 1, &mute);
    check(step(&s, FLMSPLListenAsk, NO, NO, YES, 44, 20, &mute) && mute, @"splice listen: ask: 34 beats in: still the capture's run");
    check(!step(&s, FLMSPLListenAsk, NO, NO, YES, 44.5, 20.5, &mute) && !mute,
          @"splice listen: ask: past 8 bars while FL plays on: let go, previews back");

    reset(&s);
    step(&s, FLMSPLListenAsk, YES, NO, NO, 0, 0, &mute);
    step(&s, FLMSPLListenAsk, NO, NO, YES, 0, 1, &mute);
    step(&s, FLMSPLListenAsk, NO, NO, YES, 30, 13, &mute);
    step(&s, FLMSPLListenAsk, NO, NO, YES, 2, 14, &mute);  // FL jumped back
    check(step(&s, FLMSPLListenAsk, NO, NO, YES, 6, 15, &mute) && mute, @"splice listen: ask: a jump back of FL's: 34 beats played, still the run");
    check(!step(&s, FLMSPLListenAsk, NO, NO, YES, 7, 16, &mute) && !mute,
          @"splice listen: ask: a jump back of FL's: past 34 beats played, let go");

    reset(&s);
    step(&s, FLMSPLListenAsk, YES, NO, NO, 0, 0, &mute);
    check(step(&s, FLMSPLListenAsk, NO, NO, NO, 0, 59.5, &mute) && !step(&s, FLMSPLListenAsk, NO, NO, NO, 0, 60, &mute),
          @"splice listen: ask: nothing played for the hold: let go");

    reset(&s);
    step(&s, FLMSPLListenAsk, YES, NO, NO, 0, 0, &mute);
    check(!step(&s, FLMSPLListenAsk, YES, NO, NO, 0, 5, &mute), @"splice listen: ask: asked again: let go");

    reset(&s);
    step(&s, FLMSPLListenAsk, NO, NO, YES, 0, 0, &mute);  // FL already plays
    check(step(&s, FLMSPLListenAsk, YES, NO, YES, 50, 10, &mute) && !mute, @"splice listen: ask: asked while FL plays: hosted, that run is no capture");
    check(step(&s, FLMSPLListenAsk, NO, NO, YES, 120, 40, &mute) && !mute, @"splice listen: ask: that run going on doesn't end it or mute");
    check(step(&s, FLMSPLListenAsk, NO, NO, NO, 3, 41, &mute), @"splice listen: ask: its stop doesn't end it");
    check(step(&s, FLMSPLListenAsk, NO, NO, YES, 500, 42, &mute) && mute, @"splice listen: ask: the start after it is the capture's run");
    reset(&s);
    step(&s, FLMSPLListenAsk, NO, NO, YES, 0, 0, &mute);
    step(&s, FLMSPLListenAsk, YES, NO, YES, 50, 10, &mute);
    check(!step(&s, FLMSPLListenAsk, NO, NO, YES, 400, 70, &mute), @"splice listen: ask: a run that never restarts: let go after the hold");

    reset(&s);
    check(!step(&s, FLMSPLListenTab, NO, NO, NO, 0, 0, &mute), @"splice listen: tab: hidden: not hosted");
    check(step(&s, FLMSPLListenTab, NO, YES, NO, 0, 1, &mute) && !mute, @"splice listen: tab: shown: hosted");
    check(step(&s, FLMSPLListenTab, NO, YES, YES, 10, 500, &mute) && !mute, @"splice listen: tab: shown for long, FL playing: hosted, previews play");
    check(step(&s, FLMSPLListenTab, NO, YES, YES, 300, 600, &mute), @"splice listen: tab: 8 bars don't end it");
    check(step(&s, FLMSPLListenTab, NO, NO, YES, 310, 601, &mute), @"splice listen: tab: hidden while a run plays: kept");
    check(step(&s, FLMSPLListenTab, NO, NO, NO, 3, 602, &mute) && step(&s, FLMSPLListenTab, NO, NO, NO, 3, 660.5, &mute),
          @"splice listen: tab: hidden and stopped: kept for the hold");
    check(!step(&s, FLMSPLListenTab, NO, NO, NO, 3, 661, &mute), @"splice listen: tab: then let go");
    check(step(&s, FLMSPLListenTab, YES, NO, NO, 3, 700, &mute), @"splice listen: tab: asked: hosted (the command shows the tab)");
    check(!step(&s, FLMSPLListenOff, NO, YES, NO, 3, 701, &mute), @"splice listen: the setting turned off: let go at once");
    // A request made while the previous capture's run still plays: hosted, that run isn't captured, the next start is.
    reset(&s);
    step(&s, FLMSPLListenAsk, YES, NO, NO, 0, 0, &mute);
    step(&s, FLMSPLListenAsk, NO, NO, YES, 0, 1, &mute);
    check(!step(&s, FLMSPLListenAsk, NO, NO, YES, 35, 15, &mute), @"splice listen: ask: 35 beats into the run: let go");
    check(step(&s, FLMSPLListenAsk, YES, NO, YES, 36, 16, &mute) && !mute, @"splice listen: ask: asked again while that run plays: hosted, not muted");
    check(step(&s, FLMSPLListenAsk, NO, NO, YES, 50, 22, &mute) && !mute, @"splice listen: ask: that run doesn't count");
    step(&s, FLMSPLListenAsk, NO, NO, NO, 3, 23, &mute);
    check(step(&s, FLMSPLListenAsk, NO, NO, YES, 3, 24, &mute) && mute, @"splice listen: ask: the next start is the capture's run");
    // Cancelled and asked again inside one run: that run is no capture.
    reset(&s);
    step(&s, FLMSPLListenAsk, YES, NO, NO, 0, 0, &mute);
    step(&s, FLMSPLListenAsk, NO, NO, YES, 0, 1, &mute);
    step(&s, FLMSPLListenAsk, YES, NO, YES, 4, 3, &mute);
    check(step(&s, FLMSPLListenAsk, YES, NO, YES, 6, 4, &mute) && !mute, @"splice listen: ask: cancelled and asked in one run: hosted, not muted");
    check(step(&s, FLMSPLListenAsk, NO, NO, NO, 2, 8, &mute), @"splice listen: ask: that run's stop after a bar doesn't end the new request");
    // FL stopped and started again between two steps (the audio thread's count): the capture of a bar or more is over.
    reset(&s);
    step(&s, FLMSPLListenAsk, YES, NO, NO, 0, 0, &mute);
    step(&s, FLMSPLListenAsk, NO, NO, YES, 0, 1, &mute);
    step(&s, FLMSPLListenAsk, NO, NO, YES, 8, 4, &mute);
    check(!FLMSPLListenStep(&s, FLMSPLListenAsk, NO, NO, YES, YES, (FLMSPLRunLength){0.5, 8.5}, 4.5, &mute) && !mute,
          @"splice listen: ask: a stop and a start between two steps after a bar: let go");
    reset(&s);
    step(&s, FLMSPLListenAsk, YES, NO, NO, 0, 0, &mute);
    step(&s, FLMSPLListenAsk, NO, NO, YES, 0, 1, &mute);
    step(&s, FLMSPLListenAsk, NO, NO, YES, 2, 2, &mute);
    check(FLMSPLListenStep(&s, FLMSPLListenAsk, NO, NO, YES, YES, (FLMSPLRunLength){0.5, 2.5}, 2.5, &mute) && mute,
          @"splice listen: ask: a stop and a start between two steps under a bar: the new run is the capture's");
    // FL's transport no longer moves (its device went away mid-run): the request runs out.
    reset(&s);
    step(&s, FLMSPLListenAsk, YES, NO, NO, 0, 0, &mute);
    step(&s, FLMSPLListenAsk, NO, NO, YES, 0, 1, &mute);
    step(&s, FLMSPLListenAsk, NO, NO, YES, 5, 3, &mute);
    check(step(&s, FLMSPLListenAsk, NO, NO, YES, 5, 62.5, &mute), @"splice listen: ask: the position stuck: kept for the hold");
    check(!step(&s, FLMSPLListenAsk, NO, NO, YES, 5, 63.5, &mute) && !mute, @"splice listen: ask: the position stuck past the hold: let go");
    // A request taken in the same step as a start seen late (Splice Sounds became Ready while FL played): not the
    // capture's.
    reset(&s);
    check(FLMSPLListenStep(&s, FLMSPLListenAsk, YES, NO, YES, YES, (FLMSPLRunLength){40, 0}, 0, &mute) && !mute,
          @"splice listen: ask: asked in the step that sees a start: hosted, that run is no capture");
    check(FLMSPLListenStep(&s, FLMSPLListenAsk, NO, NO, NO, NO, (FLMSPLRunLength){48, 0}, 3, &mute),
          @"splice listen: ask: that run's stop doesn't end the request");
    // The run's length is the hook's, so a capture of 1.25 bars ends the request however the steps fall.
    reset(&s);
    FLMSPLListenStep(&s, FLMSPLListenAsk, YES, NO, NO, NO, (FLMSPLRunLength){0, 0}, 0, &mute);
    FLMSPLListenStep(&s, FLMSPLListenAsk, NO, NO, YES, YES, (FLMSPLRunLength){0.9, 0}, 1, &mute);
    FLMSPLListenStep(&s, FLMSPLListenAsk, NO, NO, YES, NO, (FLMSPLRunLength){3.2, 0}, 2, &mute);
    check(!FLMSPLListenStep(&s, FLMSPLListenAsk, NO, NO, NO, NO, (FLMSPLRunLength){5, 0}, 2.4, &mute) && !mute,
          @"splice listen: ask: stopped after 1.25 bars (the steps saw 3.2 beats): let go, previews back");
}

int main(void) {
    @autoreleasepool {
        test_open();
        test_status();
        test_beat();
        test_mix();
        test_run();
        test_glyph();
        test_unload();
        test_chain();
        test_split();
        test_listen();
    }
    return failures;
}
