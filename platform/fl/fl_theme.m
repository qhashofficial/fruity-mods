// FL's theme colors read from FL, and FL's theming of base colors for the mod's own surfaces (fl_theme.h).
#import "fl_theme.h"
#import "anchors.h"
#import "dev.h"
#import "widgets.h"

NSString *const FLMThemeChanged = @"FLMThemeChanged";

// FL keeps its theme colors as 0x00BBGGRR (as Windows does), except Selected, which it draws as 0x00RRGGBB (the "Dark"
// theme's Selected, 11068490, is its selection outline's #A8E44A; its Highlight, Option, Mute and meter colors are the
// orange, red, green and green-to-orange FL's knobs, LEDs and meters show).
static uint32_t rgbOf(uint32_t bgr) { return (bgr & 0xFF) << 16 | (bgr & 0xFF00) | (bgr >> 16 & 0xFF); }

static BOOL readRaw(uint32_t out[16]) {  // highlight, option, mute, meters 0…5, selected, hue, saturation, contrast, lightness, text, off
    uint32_t *highlight = FLMAnchor(@"theme_highlight"), *option = FLMAnchor(@"theme_option"), *mute = FLMAnchor(@"theme_mute"),
             *meters = FLMAnchor(@"theme_meters"), *selected = FLMAnchor(@"theme_selected"), *hsl = FLMAnchor(@"theme_hsl"),
             *text = FLMAnchor(@"theme_text");
    if (!highlight || !option || !mute || !meters || !selected) return NO;
    out[0] = *highlight, out[1] = *option, out[2] = *mute, out[9] = *selected;
    for (int i = 0; i < 6; i++) out[3 + i] = meters[i];
    for (int i = 0; i < 4; i++) out[10 + i] = hsl ? hsl[i] : 0;
    out[14] = text ? *text : 0;
    uint8_t *off = FLMAnchor(@"theme_off");
    out[15] = off ? *off : 0;
    return YES;
}

// ---- FL's theming of base colors, for the mod's own surfaces ----

static uint32_t swapRB(uint32_t c) { return (c & 0xFF) << 16 | (c & 0xFF00) | (c >> 16 & 0xFF); }

// FL's integer line table (ported): the value at i of the line from (i0, v0) to (i1, v1).
static int lineAt(int i, int i0, int v0, int i1, int v1) {
    int step = ((v1 - v0 + 1) << 16) / (i1 - i0);
    return ((v0 << 16) + (i - i0) * step) >> 16;
}

static int lightnessStep(int v, int l) {
    return l < 0 ? lineAt(v, 0, 0, 255, l + 255) : l > 0 ? lineAt(v, 0, MIN(l, 255), 255, 255) : v;
}

static int contrastStep(int v, int c) {
    if (c < 0) return lineAt(v, 0, -c, 255, c + 255);
    if (c > 0) return v < c ? 0 : v > 255 - c ? 255 : lineAt(v, c, 0, 255 - c, 255);
    return v;
}

// The port, for when FL's function isn't there: lightness then contrast per channel (hue and saturation left out); with
// the theme's values unreadable, the Dark theme's (Lightness -153, Contrast -8).
static uint32_t portedTheme(uint32_t rgb, BOOL line) {
    int32_t *hsl = FLMAnchor(@"theme_hsl");
    int l = hsl ? hsl[3] : -153, c = hsl ? hsl[2] : -8;
    if (!line && c < 0) c *= 2;  // as FL's ThemeColor: a negative contrast counts twice on surfaces
    uint32_t out = 0;
    for (int shift = 0; shift <= 16; shift += 8)
        out |= (uint32_t)MAX(0, MIN(255, contrastStep(lightnessStep((int)(rgb >> shift & 0xFF), l), c))) << shift;
    return out;
}

uint32_t FLMThemeSurface(uint32_t rgb) {
    uint32_t (*theme)(uint32_t, int32_t) = FLMAnchor(@"theme_color");
    return theme ? swapRB(theme(swapRB(rgb), 0xF)) : portedTheme(rgb, NO);
}

uint32_t FLMThemeLine(uint32_t rgb) {
    uint32_t (*theme)(uint32_t, int32_t) = FLMAnchor(@"theme_color");
    uint32_t (*contrast)(uint32_t, int32_t) = FLMAnchor(@"theme_contrast");
    int32_t *hsl = FLMAnchor(@"theme_hsl");
    uint8_t *off = FLMAnchor(@"theme_off");
    if (!theme || !contrast || !hsl || !off) return portedTheme(rgb, YES);
    if (*off) return rgb;  // theming off (FL's default look without a theme): FL's colors as they are
    uint32_t bgr = theme(swapRB(rgb), 0xE);
    return swapRB(hsl[2] ? contrast(bgr, hsl[2]) : bgr);
}

uint32_t FLMThemeText(void) {
    uint32_t *text = FLMAnchor(@"theme_text");
    return text ? *text & 0xFFFFFF : 0xC9CFD3;
}

uint32_t FLMThemeSelectedColor(void) {
    uint32_t *selected = FLMAnchor(@"theme_selected");
    return selected ? *selected & 0xFFFFFF : 0xA8E44A;
}

void FLMThemeRefresh(void) {
    static uint32_t last[16];
    static BOOL have;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ FLMDevRegister(@"theme", ^(NSDictionary *a, FLMReply reply) { reply(FLMThemeRaw(), nil); }); });
    uint32_t now[16];
    if (!readRaw(now) || (have && !memcmp(now, last, sizeof now))) return;
    memcpy(last, now, sizeof now);
    have = YES;
    FLMPalette p = {.knob = rgbOf(now[0]), .led = rgbOf(now[2]), .selected = now[9] & 0xFFFFFF};
    for (int i = 0; i < 6; i++) p.meter[i] = rgbOf(now[3 + i]);
    FLMPaletteSet(p);
    [NSNotificationCenter.defaultCenter postNotificationName:FLMThemeChanged object:nil];
}

NSDictionary *FLMThemeRaw(void) {  // FL's values as stored
    uint32_t r[16];
    if (!readRaw(r)) return @{};
    NSMutableArray *meters = [NSMutableArray array];
    for (int i = 0; i < 6; i++) [meters addObject:[NSString stringWithFormat:@"%08X", r[3 + i]]];
    return @{@"highlight": [NSString stringWithFormat:@"%08X", r[0]], @"option": [NSString stringWithFormat:@"%08X", r[1]],
             @"mute": [NSString stringWithFormat:@"%08X", r[2]], @"selected": [NSString stringWithFormat:@"%08X", r[9]], @"meters": meters};
}
