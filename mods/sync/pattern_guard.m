// One instrument per sync pattern (pattern_guard.h).
#import "pattern_guard.h"
#import <pthread.h>
#import "anchors.h"
#import "fl_mixer.h"
#import "fl_playlist.h"
#import "hooks.h"
#import "inline_hook.h"
#import "log.h"
#import "menu.h"
#import "pattern_sync.h"
#import "settings.h"

NSString *const FLMSyncGuardText = @"This pattern is in sync mode, so it can't take another instrument. Turn sync mode off or add a new pattern.";

BOOL FLMSyncGuardRefuses(BOOL flagOn, int instrument, int incomingChannel, int incomingType) {
    return flagOn && instrument >= 0 && incomingChannel != instrument && incomingType != 5;
}

typedef void (*StepSetFn)(void *steps, int32_t step, uint32_t on, int32_t refresh, uint32_t velocity);
typedef uint32_t (*PaintAddFn)(void *panel, int32_t mode);
static StepSetFn gStepSet;
static PaintAddFn gPaintAdd;
static uint64_t gRefusals;
static CFAbsoluteTime gLastNotice;

static int currentPattern(void) {
    int *current = FLMAnchor(@"sync_pattern_current");
    return current ? *current : 0;
}

// The current pattern refuses `channel`: the notice (at most once a second), YES.
static BOOL refuses(int channel) {
    NSDictionary *s = FLMSettings.shared.all;
    int pattern = currentPattern();
    if (![s[@"ableton_mode"] boolValue] || ![s[@"sync.pattern_guard"] boolValue] || !FLMPatternSync(pattern)) return NO;
    NSSet *notes = [NSSet set];
    for (NSDictionary *p in FLMPatternList() ?: @[])
        if ([p[@"i"] intValue] == pattern) notes = [NSSet setWithArray:p[@"channels"]];
    NSMutableDictionary *types = [NSMutableDictionary dictionary];
    for (NSNumber *c in notes) types[c] = @(FLMChannelType(c.intValue));
    int instrument = FLMPatternInstrumentOf(notes, types, FLMPatternLink(pattern));
    if (!FLMSyncGuardRefuses(YES, instrument, channel, FLMChannelType(channel))) return NO;
    gRefusals++;
    if (CFAbsoluteTimeGetCurrent() - gLastNotice > 1) {
        gLastNotice = CFAbsoluteTimeGetCurrent();
        FLMHint(FLMSyncGuardText);
        FLMLog(@"sync guard: channel %d refused in pattern %d (its instrument: %d)", channel, pattern, instrument);
    }
    return YES;
}

// FL's step setter (every step path: the rack, controllers, the script): a step switched on for another channel.
static void stepSetHook(void *steps, int32_t step, uint32_t on, int32_t refresh, uint32_t velocity) {
    NSInteger link = FLMAnchorField(@"sync_steps_channel"), index = FLMAnchorField(@"sync_channel_index");
    // the steps' channel: a pointer to its record
    uint8_t *chan = steps && link >= 0 && pthread_main_np() ? *(uint8_t **)((uint8_t *)steps + link) : NULL;
    if (on && chan && index >= 0 && refuses(*(int32_t *)(chan + index))) return;
    gStepSet(steps, step, on, refresh, velocity);
}

// FL's paint tool's add (the Piano roll's and the Playlist's): a Piano roll note of another channel. The panel's form
// is in Piano roll mode when its mode is 1; the new record's channel is the u16 at +6 (as a clip's source).
static uint32_t paintAddHook(void *panel, int32_t mode) {
    NSDictionary *f = pthread_main_np() ? FLMAnchorFields(@[@"sync_paint_form", @"sync_paint_record", @"form_mode"]) : nil;
    uint8_t *form = panel && f ? *(uint8_t **)((uint8_t *)panel + [f[@"sync_paint_form"] integerValue]) : NULL;
    uint8_t *record = panel && f ? *(uint8_t **)((uint8_t *)panel + [f[@"sync_paint_record"] integerValue]) : NULL;
    if (form && record && *(int32_t *)(form + [f[@"form_mode"] integerValue]) == 1 && refuses(*(uint16_t *)(record + 6))) return 0xFFFFFFFF;
    return gPaintAdd(panel, mode);
}

void FLMPatternGuardStart(void) {
    FLMHooksOnEngineLoaded(^{
        if (!FLMInlineHookAnchor(@"sync_step_set", (void *)stepSetHook, (void **)&gStepSet))
            FLMLog(@"sync guard: FL's step setter not hooked");
        if (!FLMInlineHookAnchor(@"sync_paint_add", (void *)paintAddHook, (void **)&gPaintAdd))
            FLMLog(@"sync guard: FL's paint tool not hooked");
    });
}

uint64_t FLMPatternGuardRefusals(void) { return gRefusals; }
