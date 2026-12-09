// The ⇄ of sync patterns (pattern_icons.h).
#import "pattern_icons.h"
#import <Cocoa/Cocoa.h>
#import <pthread.h>
#import "anchors.h"
#import "fl_geometry.h"
#import "fl_playlist.h"
#import "fl_theme.h"
#import "hooks.h"
#import "inline_hook.h"
#import "log.h"
#import "pattern_sync.h"
#import "settings.h"

int FLMSyncIconRects(FLMPaintRect b, FLMPaintRect out[14]) {
    int s = MIN(b.r - b.l, b.b - b.t);
    if (s < 7) return 0;
    int th = MAX(1, s / 8), col = MAX(1, s / 10), n = 0;
    int y1 = b.t + s * 3 / 10, y2 = b.t + s * 7 / 10, left = b.l + s / 10, right = b.r - s / 10;
    out[n++] = (FLMPaintRect){left, y1 - th / 2, right - 2 * col, y1 - th / 2 + th};  // upper shaft
    out[n++] = (FLMPaintRect){left + 2 * col, y2 - th / 2, right, y2 - th / 2 + th};  // lower shaft
    for (int k = 0; k < 3; k++) {  // heads: from the base (tallest) to the tip
        int h = th * (5 - 2 * k);
        out[n++] = (FLMPaintRect){right - (3 - k) * col, y1 - h / 2, right - (2 - k) * col, y1 - h / 2 + h};
        out[n++] = (FLMPaintRect){left + (2 - k) * col, y2 - h / 2, left + (3 - k) * col, y2 - h / 2 + h};
    }
    return n;
}

static BOOL shown(void) {
    NSDictionary *s = FLMSettings.shared.all;
    return [s[@"ableton_mode"] boolValue] && [s[@"sync.pattern_icons"] boolValue] && FLMPatternSyncReady();
}

static int currentPattern(void) {
    int *current = FLMAnchor(@"sync_pattern_current");
    return current ? *current : 0;
}

static void drawIcon(void *dib, FLMPaintRect box, BOOL on) {
    FLMPaintRect rects[14];
    uint32_t color = (on ? 0xFF000000u : 0x59000000u) | (FLMThemeText() & 0xFFFFFF);  // off: 35 %
    for (int k = 0, n = FLMSyncIconRects(box, rects); k < n; k++) FLMPaintFill(dib, rects[k], color);
}

// ---- the Channel rack's caption bar ----

typedef struct { void *code, *data; } FLMMethodPointer;  // FPC "procedure of object": code, then data
static FLMMethodPointer gPrevRackPaint;
static uint64_t gRackPaints, gClipPaints;
static int gShownPattern = -1, gShownOn = -1;
static FLMEventHandler gOrigTopDown;

static void *topPanel(void) {
    void **form = FLMAnchor(@"sync_stepseq_form");
    NSInteger off = FLMAnchorField(@"sync_stepseq_top_panel");
    return form && *form && off >= 0 ? *(void **)((uint8_t *)*form + off) : NULL;
}

// A control's rectangle in its form (FL pixels), through its parents.
static BOOL formRect(void *control, void *form, FLMPaintRect *out) {
    NSDictionary *f = FLMAnchorFields(@[@"control_left", @"control_top", @"control_parent", @"control_width", @"control_height"]);
    int x = 0, y = 0, depth = 0;
    void *c = control;
    for (; f && c && c != form && depth < 10; depth++) {
        x += *(int32_t *)((uint8_t *)c + [f[@"control_left"] integerValue]);
        y += *(int32_t *)((uint8_t *)c + [f[@"control_top"] integerValue]);
        c = *(void **)((uint8_t *)c + [f[@"control_parent"] integerValue]);
    }
    if (!f || c != form) return NO;
    int w = *(int32_t *)((uint8_t *)control + [f[@"control_width"] integerValue]);
    int h = *(int32_t *)((uint8_t *)control + [f[@"control_height"] integerValue]);
    *out = (FLMPaintRect){x, y, x + w, y + h};
    return w > 0 && h > 0;
}

// The icon's box in the caption bar's pixels: a 12-point square centred over the mixer-number column (any channel's
// "Target mixer track" wheel) and the bar's middle; NO when there is no column or the box leaves the bar.
static BOOL rackBox(void *bar, FLMPaintRect *box) {
    void **form = FLMAnchor(@"sync_stepseq_form"), **list = FLMAnchor(@"channels_object");
    uint8_t *(*at)(void *, int32_t) = FLMAnchor(@"channel_at");
    NSInteger wheelOff = FLMAnchorField(@"sync_channel_target_wheel"), count = FLMAnchorField(@"channels_count");
    FLMPaintRect b, w;
    if (!form || !*form || !list || !*list || !at || wheelOff < 0 || count < 0 || !formRect(bar, *form, &b)) return NO;
    int n = *(int32_t *)((uint8_t *)*list + count);
    BOOL found = NO;
    for (int c = 0; c < n && !found; c++) {
        uint8_t *chan = at(*list, c);
        found = chan && formRect(*(void **)(chan + wheelOff), *form, &w);
    }
    int side = (int)lround(12 * (FLMPaintScale(bar) ?: 1)), cx = (w.l + w.r) / 2 - b.l, cy = (b.b - b.t) / 2;
    *box = (FLMPaintRect){cx - side / 2, cy - side / 2, cx - side / 2 + side, cy - side / 2 + side};
    return found && box->l >= 0 && box->t >= 0 && box->r <= b.r - b.l && box->b <= b.b - b.t;
}

static void rackPaint(void *data, void *sender) {
    if (gPrevRackPaint.code) ((void (*)(void *, void *))gPrevRackPaint.code)(gPrevRackPaint.data, sender);
    void *dib = shown() ? FLMPaintDIB(sender) : NULL;
    FLMPaintRect box;
    if (!dib || !rackBox(sender, &box)) return;
    gRackPaints++;
    drawIcon(dib, box, FLMPatternSync(currentPattern()));
}

static void topDownHook(void *self, void *sender, int button, int shift, int x, int y) {
    FLMPaintRect box;
    if (button == 0 && shown() && rackBox(sender, &box) && x >= box.l && x < box.r && y >= box.t && y < box.b) {
        int pattern = currentPattern();
        // once FL's handler returned
        dispatch_async(dispatch_get_main_queue(), ^{ FLMSyncPatternToggle(pattern, nil); });
        return;
    }
    ((void (*)(void *, void *, int, int, int, int))gOrigTopDown)(self, sender, button, shift, x, y);
}

// Four times a second: the caption's OnPaint slot ours (FL's pair kept and called first), and the bar painted again
// when FL's current pattern or its switch changed.
static void keepRack(void) {
    if (FLMQuitting()) return;  // FL frees its forms now
    void *bar = topPanel();
    NSInteger slot = FLMAnchorField(@"sync_caption_on_paint");
    if (!bar || slot < 0) return;
    FLMMethodPointer *pair = (FLMMethodPointer *)((uint8_t *)bar + slot);
    if (pair->code != (void *)rackPaint) {
        gPrevRackPaint = *pair;
        pair->code = (void *)rackPaint;
        pair->data = NULL;
        FLMPaintInvalidateAll(bar);
    }
    int p = currentPattern(), on = FLMPatternSync(p);
    if (p != gShownPattern || on != gShownOn) {
        gShownPattern = p;
        gShownOn = on;
        FLMPaintInvalidateAll(bar);
    }
}

// ---- clips ----

// FL's clip caption routine: eight register arguments, two 32-bit ones on the stack (the title's text color, the
// title's right limit) and a float in s0; all are handed on.
typedef void (*CaptionFn)(void *helper, int32_t a1, uint64_t r0, uint64_t r1, uint64_t r2, uint64_t r3, int32_t a6, int32_t a7,
                          int32_t color, int32_t limit, float f);
static CaptionFn gCaption;
static int32_t gCaptionColor, gCaptionLimit;  // dev: the stack arguments of FL's last clip caption, as handed on

// The ⇄'s box on a sync pattern's clip in the Playlist grid's paint (FL's pickers draw clips with the same function),
// at the caption's right end; NULL when there is none (another clip, another paint, a narrow clip). r0 and r1 (FL's x2
// and x3) are the clip's rectangle in the grid's pixels as left|top<<32 and right|bottom<<32; the helper holds a copy
// of the clip's record and the bitmap FL draws into.
static void *_Nullable iconBox(void *helper, uint64_t r0, uint64_t r1, FLMPaintRect *box) {
    NSInteger record = FLMAnchorField(@"sync_caption_record"), target = FLMAnchorField(@"sync_caption_dib");
    if (!helper || !pthread_main_np() || record < 0 || target < 0) return NULL;
    uint16_t source = *(uint16_t *)((uint8_t *)helper + record + 6);  // the clip's source, as in FL's clip list
    if (source < 0x5000 || source > 0x5000 + 999 || !FLMPatternSync(source - 0x5000) || !shown()) return NULL;
    void **form = FLMAnchor(@"playlist_form");
    NSInteger grid = FLMAnchorField(@"form_event_panel");
    void *panel = form && *form && grid >= 0 ? *(void **)((uint8_t *)*form + grid) : NULL, *dib = panel ? FLMPaintDIB(panel) : NULL;
    if (!dib || dib != *(void **)((uint8_t *)helper + target)) return NULL;
    int l = (int32_t)r0, t = (int32_t)(r0 >> 32), r = (int32_t)r1, b = (int32_t)(r1 >> 32);
    CGFloat k = FLMPaintScale(panel) ?: 1;
    int side = MIN(b - t - 2, (int)lround(10 * k)), inset = (int)lround(3 * k);
    if (side < 7 || r - l < 3 * side) return NULL;
    *box = (FLMPaintRect){r - inset - side, t + (b - t - side) / 2, r - inset, t + (b - t - side) / 2 + side};
    return dib;
}

// FL draws a clip's caption: a sync pattern's clip in the Playlist's grid gets the icon at the caption's right end, in
// FL's same paint.
static void captionHook(void *helper, int32_t a1, uint64_t r0, uint64_t r1, uint64_t r2, uint64_t r3, int32_t a6, int32_t a7,
                        int32_t color, int32_t limit, float f) {
    FLMPaintRect box;
    void *dib = iconBox(helper, r0, r1, &box);
    if (dib) limit = MIN(limit, box.l - (box.r - box.l) / 3);  // FL's title ends before the ⇄, cut as FL cuts it
    gCaption(helper, a1, r0, r1, r2, r3, a6, a7, color, limit, f);
    gCaptionColor = color, gCaptionLimit = limit;
    if (!dib) return;
    gClipPaints++;
    drawIcon(dib, box, YES);
}

// A flag changed (pattern_sync.h): the rack's bar and the Playlist's grid draw again, at once.
static void flagsChanged(void) {
    if (FLMQuitting()) return;
    void *bar = topPanel();
    if (bar) FLMPaintInvalidateAll(bar);
    gShownOn = -1;
    FLMPlaylistGeometry *g = FLMPlaylistGeometryRead();
    if (g) FLMPlaylistRepaint(g.grid);
}

void FLMPatternIconsStart(void) {
    [NSNotificationCenter.defaultCenter addObserverForName:FLMPatternFlagsChanged object:nil queue:NSOperationQueue.mainQueue
                                                usingBlock:^(NSNotification *n) { flagsChanged(); }];
    FLMHookMethod(@"TopPanelMouseDown", @"TStepSeqForm", (void *)topDownHook, (void **)&gOrigTopDown);
    FLMHooksOnEngineLoaded(^{
        if (!FLMInlineHookAnchor(@"sync_clip_caption_draw", (void *)captionHook, (void **)&gCaption))
            FLMLog(@"pattern icons: FL's clip caption not hooked: no icons on clips");
        dispatch_async(dispatch_get_main_queue(), ^{
            [NSTimer scheduledTimerWithTimeInterval:0.25 repeats:YES block:^(NSTimer *timer) { keepRack(); }];
        });
    });
}

NSDictionary *FLMPatternIconsState(void) {
    void *bar = topPanel();
    FLMPaintRect box;
    BOOL has = bar && rackBox(bar, &box);
    return @{@"rack": has ? @[@(box.l), @(box.t), @(box.r), @(box.b)] : @[], @"on": @(FLMPatternSync(currentPattern())),
             @"pattern": @(currentPattern()), @"paints": @(gRackPaints), @"clips": @(gClipPaints),
             @"caption_color": @((uint32_t)gCaptionColor), @"caption_limit": @(gCaptionLimit)};
}

BOOL FLMPatternIconsClickDev(void) {
    void *bar = topPanel(), **form = FLMAnchor(@"sync_stepseq_form");
    FLMPaintRect box;
    if (!bar || !form || !*form || !rackBox(bar, &box)) return NO;
    topDownHook(*form, bar, 0, 0, (box.l + box.r) / 2, (box.t + box.b) / 2);
    return YES;
}
