// Splice's mark on the SPLICE tab (tab_logo.h); anchors/<build>.json names every FL function and field it uses.
#import "tab_logo.h"
#import <sys/stat.h>
#import "anchors.h"
#import "browser_tab.h"
#import "fl_paint.h"
#import "hooks.h"
#import "inline_hook.h"
#import "log.h"
#import "logo_mask.h"

static NSString *const kPluginLogo =
    @"/Library/Audio/Plug-Ins/Components/Splice Sounds.component/Contents/dist/assets/images/SpliceLogo-lockup.png";
// kBlank: FL draws the character (icon + 0xf400) & 0xffff: U+0020, which FL's glyph font maps to no outline.
enum { kBlank = 0x10020 - 0xf400, kCart = 0xf131 - 0xf400, kSide = 128 };

typedef void (*DrawItemFn)(void *tabs, void *selector, int32_t index, FLMPaintRect item, float anim);
typedef void *(*ItemStateFn)(void *list, int32_t index);
typedef void *(*WrapFn)(void *cls, int64_t alloc, void *bits, int32_t w, int32_t h, int32_t stride, int32_t bpp);
typedef void (*DrawToFn)(void *src, void *dst, int32_t x, int32_t y, FLMPaintRect part, int32_t alpha);
typedef void (*TextFn)(void *dib, void *font, const void *text, int32_t *rect, uint32_t flags, uint32_t color, int32_t alpha);

#define AT(obj, off, type) (*(type *)((uint8_t *)(obj) + (off)))

static struct {
    ItemStateFn itemState;
    WrapFn wrap;
    DrawToFn drawTo;
    TextFn text;
    void *dibClass, **metrics;
    // FL's field offsets, in the order of ready()'s names: it fills them as one array starting at `list`.
    NSInteger list, selector, hover, textColor, mode, style, selected, count, font, color, name, icon, bpp, scale, corner;
} F;
static int gReady;  // 0: not looked up, 1: every anchor there, -1: one missing (logged once)
static BOOL gOn, gHooked;
static DrawItemFn origDrawItem;
static NSString *gPath;
static NSData *gFile, *gMaskFile;  // the file's bytes; the bytes the mask was made from
static off_t gFileSize;
static struct timespec gFileTime;
static CFAbsoluteTime gChecked;
static NSData *gMask;
static int gMaskW, gMaskH;
static uint32_t gPixels[kSide * kSide], gTint;
static int gTintW, gTintH;
static void *gDib;                 // FL's TDIB over gPixels
static int gDrawn;
static FLMPaintRect gLast;

static BOOL ready(void) {
    if (gReady) return gReady > 0;
    F.itemState = FLMAnchor(@"splice_tabs_item_state");
    F.wrap = FLMAnchor(@"splice_dib_wrap");
    F.drawTo = FLMAnchor(@"splice_dib_draw_to");
    F.text = FLMAnchor(@"dib_text");
    F.dibClass = FLMAnchor(@"splice_dib_class");
    F.metrics = FLMAnchor(@"splice_ui_metrics");
    NSArray *names = @[@"splice_ttabs_list", @"splice_ttabs_selector", @"splice_ttabs_hover", @"splice_ttabs_text_color",
                       @"splice_ttabs_icon_mode", @"splice_ttabs_style", @"splice_selector_selected", @"splice_selector_count",
                       @"splice_selector_font", @"splice_state_color", @"splice_state_name", @"splice_state_icon",
                       @"splice_dib_bpp", @"metrics_scale", @"metrics_corner"];
    NSDictionary<NSString *, NSNumber *> *f = FLMAnchorFields(names);
    NSInteger *fields = &F.list;
    for (NSUInteger i = 0; f && i < names.count; i++) fields[i] = f[names[i]].integerValue;
    // splice_tabs_layout is resolved for its signature check only: it covers the constants of FL's tab layout, and the
    // port of that layout in logo_mask.m is this FL's only while they are unchanged.
    gReady = f && F.itemState && F.wrap && F.drawTo && F.text && F.dibClass && F.metrics && FLMAnchor(@"splice_tabs_layout") ? 1 : -1;
    if (gReady < 0) FLMLog(@"Splice: an anchor of FL's tab strip is missing: the tab keeps FL's icon");
    return gReady > 0;
}

// The mark's file, read again when it changed on disk; looked at no more than every 2 s, and only when the tab is
// painted.
static NSData *logoFile(void) {
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    if (gChecked && now - gChecked < 2) return gFile;
    gChecked = now;
    NSString *path = gPath ?: kPluginLogo;
    struct stat st;
    if (stat(path.fileSystemRepresentation, &st) || !S_ISREG(st.st_mode) || st.st_size > 1 << 20) {
        if (gFile) FLMLog(@"Splice: the plug-in's mark is gone: the tab shows FL's icon");
        return gFile = nil;
    }
    if (gFile && st.st_size == gFileSize && st.st_mtimespec.tv_sec == gFileTime.tv_sec && st.st_mtimespec.tv_nsec == gFileTime.tv_nsec)
        return gFile;
    gFile = [NSData dataWithContentsOfFile:path];
    gFileSize = st.st_size;
    gFileTime = st.st_mtimespec;
    FLMLog(@"Splice: the plug-in's mark read (%lu bytes)", (unsigned long)gFile.length);
    return gFile;
}

// The mask at `height` FL pixels, made once per file and size (a file that gives none is tried once).
static const uint8_t *maskFor(int height, int *width) {
    NSData *file = logoFile();
    if (file != gMaskFile || height != gMaskH) {
        gMask = FLMSPLLogoMask(file, height, &gMaskW);
        gMaskFile = file;
        gMaskH = height;
        gTintW = 0;
        if (file && !gMask) FLMLog(@"Splice: the plug-in's mark can't be used as an icon: the tab shows FL's icon");
    }
    *width = gMaskW;
    return gMask.bytes;
}

static void drawItemHook(void *tabs, void *selector, int32_t index, FLMPaintRect item, float anim) {
    void *state = !FLMQuitting() && ready() ? F.itemState(AT(tabs, F.list, void *), index) : NULL, *dib = NULL;
    BOOL ours = state && state == FLMSPLTabState();
    void *m = ours && gOn ? *F.metrics : NULL;
    float scale = m ? AT(m, F.scale, float) : 0;
    int w = 0, h = m ? FLMSPLLogoHeight(scale) : 0;
    const uint8_t *mask = m && (dib = FLMPaintDIB(selector)) && AT(dib, F.bpp, int32_t) == 32 ? maskFor(h, &w) : NULL;
    // FL's TDIB over the mod's pixels, made once with FL's own constructor for memory it didn't allocate; one for the
    // run.
    if (mask && w <= kSide && h <= kSide && !gDib) gDib = F.wrap(F.dibClass, 1, gPixels, kSide, kSide, kSide * 4, 32);
    if (!mask || w > kSide || h > kSide || !gDib) return origDrawItem(tabs, selector, index, item, anim);  // FL's glyph

    // A blank left behind by a draw that never put FL's glyph back: the cart.
    int32_t *icon = &AT(state, F.icon, int32_t), glyph = *icon == kBlank ? kCart : *icon;
    *icon = kBlank;  // FL lays the tab out with an icon and draws none
    origDrawItem(tabs, selector, index, item, anim);
    *icon = glyph;   // FL's glyph for everything else FL does with the tab

    int corner = AT(m, F.corner, int32_t), style = AT(tabs, F.style, uint8_t), mode = AT(tabs, F.mode, uint8_t);
    FLMSPLRect inner = FLMSPLTabInner((FLMSPLRect){item.l, item.t, item.r, item.b}, scale, corner, style);
    FLMSPLTabIcon kind = FLMSPLTabIconKind(inner, scale, style, mode);
    if (kind == FLMSPLTabIconNone) return;  // text only: FL draws no icon
    void *sel = AT(tabs, F.selector, void *);
    BOOL lit = (AT(sel, F.selected, int32_t) == index || AT(tabs, F.hover, int32_t) == index) && AT(sel, F.count, uint32_t) > 1;
    uint32_t color = lit ? AT(state, F.color, uint32_t) : AT(tabs, F.textColor, uint32_t);
    int textWidth = 0;
    if (kind == FLMSPLTabIconWithText) {  // FL's tab draw's measuring call and arguments: nothing is drawn
        int32_t r[4] = {inner.l, inner.t, inner.r, inner.b};
        F.text(dib, AT(sel, F.font, void *), AT(state, F.name, const void *), r, 0x188018, color, 0x100);
        textWidth = r[2] - r[0];
    }
    if (color != gTint || w != gTintW || h != gTintH) {
        FLMSPLLogoTint(mask, w, h, color, gPixels, kSide);
        gTint = color, gTintW = w, gTintH = h;
    }
    int x, y;
    FLMSPLLogoOrigin(inner, scale, corner, kind, textWidth, w, h, &x, &y);
    F.drawTo(gDib, dib, x, y, (FLMPaintRect){0, 0, w, h}, 0x100);  // FL's premultiplied source-over, under FL's clip
    gDrawn++;
    gLast = (FLMPaintRect){x, y, x + w, y + h};
}

void FLMSPLTabLogoInstall(void) {
    FLMHooksOnEngineLoaded(^{
        gHooked = FLMInlineHookAnchor(@"splice_tabs_draw_item", (void *)drawItemHook, (void **)&origDrawItem);
        if (!gHooked) FLMLog(@"Splice: FL's tab draw could not be hooked: the tab keeps FL's icon");
    });
}

static void repaint(void) {
    gChecked = 0;  // the file is looked at again at the next paint
    void *selector = FLMSPLTabSelector();  // read now: FL's control, never one kept from an earlier paint
    if (selector && !FLMQuitting()) FLMPaintInvalidateAll(selector);
}

void FLMSPLTabLogoSetOn(BOOL on) {
    gOn = on;
    repaint();
}

void FLMSPLTabLogoSetPath(NSString *path) {
    gPath = [path copy];
    repaint();
}

NSDictionary *FLMSPLTabLogoInfo(void) {
    return @{@"on": @(gOn), @"hooked": @(gHooked), @"ready": @(gReady), @"file": @(gFile.length), @"mask": @[@(gMask ? gMaskW : 0), @(gMask ? gMaskH : 0)],
             @"drawn": @(gDrawn), @"last": @[@(gLast.l), @(gLast.t), @(gLast.r), @(gLast.b)], @"tint": [NSString stringWithFormat:@"%08X", gTint]};
}
