// FL's canvas (fl_paint.h): FL's own drawing functions, its knob and LED stamped into a paint, its header meter and
// paint boxes.
#import "fl_paint.h"
#import "anchors.h"
#import "fl_mixer.h"
#import "fl_theme.h"
#import "fpc.h"
#import "hooks.h"
#import "log.h"
#import "widgets.h"

typedef void (*FillFn)(void *dib, FLMPaintRect r, uint32_t color, int alpha);
typedef void (*FrameFn)(void *dib, FLMPaintRect r, uint32_t color, int alpha, int thickness);
typedef void (*RoundFrameFn)(void *dib, FLMPaintRect r, int radius, int thickness, uint32_t color, int alpha, int a, int b);
typedef void (*DiscFn)(void *dib, uint32_t color, float cx, float cy, float inner, float radius, float alpha);
typedef void (*TextFn)(void *dib, void *font, const void *text, int32_t *rect, uint32_t flags, uint32_t color, int alpha);
typedef void (*PaintToFn)(void *control, void *dib, int x, int y);
typedef void (*SetMetricsFn)(void *control, void *metrics);
typedef void (*InvalidateRectFn)(void *control, FLMPaintRect r);
typedef void (*ControlFn)(void *control);
typedef void (*ControlIntFn)(void *control, int value);
typedef void (*ControlInt2Fn)(void *control, int a, int b);
typedef void (*MeterFn)(float scale, void *dib, FLMPaintRect r, int mixer, int track);
typedef void *(*CreateFn)(void *vmt, int alloc, void *owner);
typedef void (*SetBoundsFn)(void *control, int x, int y, int w, int h);
typedef void (*SetParentFn)(void *control, void *parent);
typedef void (*Wheel528Fn)(void *wheel, int32_t *value, int zero);
typedef void (*DetentFn)(float k, void *wheel, int value);
typedef uint32_t (*LightenFn)(uint32_t color, int delta);
typedef uint8_t *(*ArrangementFn)(void);

// Every anchor this service uses, resolved once.
#define FUNCS(X)                                                                                                            \
    X(FillFn, fill, "dib_fill_rect") X(FrameFn, frame, "dib_frame_rect") X(RoundFrameFn, roundFrame, "dib_round_frame")    \
    X(DiscFn, disc, "dib_disc") X(TextFn, text, "dib_text") X(PaintToFn, paintTo, "control_paint_to")                     \
    X(SetMetricsFn, setMetrics, "control_set_metrics") X(InvalidateRectFn, invalidateRect, "control_invalidate_rect")     \
    X(ControlFn, capture, "control_capture") X(ControlFn, release, "control_release")                                     \
    X(ControlIntFn, applyStyle, "theme_apply_style") X(MeterFn, meter, "header_meter_draw")                                \
    X(ControlFn, stripInvalidate, "header_strip_invalidate") X(CreateFn, wheelCreate, "wheel_create")                     \
    X(ControlIntFn, wheelOptions, "wheel_set_options") X(ControlInt2Fn, wheelColor, "wheel_set_color")                    \
    X(ControlIntFn, wheelStyle, "wheel_set_style") X(ControlIntFn, wheelSetupA, "wheel_setup_a")                          \
    X(ControlIntFn, wheelSetupB, "wheel_setup_b") X(ControlInt2Fn, wheelSetupC, "wheel_setup_c")                          \
    X(DetentFn, detent, "wheel_add_detent") X(LightenFn, lighten, "color_lighten") X(void *, changeGeneric, "wheel_change_generic") \
    X(ArrangementFn, arrangement, "playlist_current_arrangement") X(uint8_t *, wheelVmt, "wheel_vmt")                     \
    X(uint8_t *, boxVmt, "paintbox_vmt") X(float *, sweep, "wheel_sweep") X(float *, detentK, "wheel_detent_k")          \
    X(int32_t *, lookMode, "mixer_look_mode") X(float *, insetK, "header_strip_inset_k") X(double *, insetC, "header_strip_inset_c") \
    X(float *, meterScale, "header_meter_scale") X(uint32_t *, selectedColor, "header_selected_color")                    \
    X(uint8_t *, audioMeters, "setting_pl_audio_meters") X(uint8_t *, instrumentMeters, "setting_pl_instrument_meters")   \
    X(void **, nameFonts, "header_name_fonts") X(uint8_t **, slotMixWheel, "mixer_slot_mix_wheel")           \
    X(uint8_t **, playlistForm, "playlist_form") X(uint8_t **, mainForm, "main_form") X(uint8_t *, mixerTracks, "mixer_tracks") \
    X(ControlIntFn, setTransparent, "control_set_transparent") X(ControlIntFn, setVisible, "control_set_visible")          \
    X(ControlFn, toFront, "control_bring_to_front") X(uint8_t **, menuStyle, "menu_style")
#define FIELDS(X)                                                                                                           \
    X(canvas, "control_canvas") X(dib, "canvas_dib") X(metrics, "canvas_metrics") X(mScale, "metrics_scale")              \
    X(mLine, "metrics_line") X(mCorner, "metrics_corner") X(clip, "dib_clip") X(tag, "control_tag")                       \
    X(onPaint, "control_on_paint") X(mDown, "control_on_mouse_down") X(mMove, "control_on_mouse_move")                    \
    X(mUp, "control_on_mouse_up") X(mLeave, "control_on_mouse_leave") X(mWheel, "control_on_mouse_wheel")                 \
    X(vCreate, "control_vmt_create") X(vSetParent, "control_vmt_set_parent") X(vInvalidate, "control_vmt_invalidate")     \
    X(vSetBounds, "control_set_bounds") X(vRange, "wheel_vmt_set_range") X(vDefault, "wheel_vmt_set_default")             \
    X(vValue, "wheel_vmt_set_value") X(vBase, "wheel_vmt_set_base") X(v528, "wheel_vmt_528") X(styleKey, "wheel_style_key") \
    X(panWheel, "mixer_track_pan_wheel") X(mixerStride, "mixer_track_stride") X(wheelMenu, "main_wheel_menu")             \
    X(width, "control_width") X(height, "control_height") X(left, "control_left")                \
    X(top, "control_top") X(tracksPanel, "form_tracks_panel") X(eventPanel, "form_event_panel") X(strip, "form_header_strip") \
    X(scrollY, "panel_scroll_y") X(recBase, "track_record_base") X(recStride, "playlist_track_stride")                   \
    X(recTop, "track_top") X(recHeight, "track_height") X(selected, "playlist_track_selected")                           \
    X(wGround, "wheel_look_ground") X(wBase, "wheel_look_base") X(wColor0, "wheel_look_color0") X(wColor1, "wheel_look_color1") \
    X(wColor2, "wheel_look_color2") X(wColor3, "wheel_look_color3") X(wColor4, "wheel_look_color4")                      \
    X(wSizeA, "wheel_look_size_a") X(wSizeB, "wheel_look_size_b") X(wSizeC, "wheel_look_size_c") X(w5c4, "wheel_look_5c4") \
    X(wMin, "wheel_min") X(wMax, "wheel_max") X(wStep, "wheel_step") X(w50a, "wheel_setup_50a") X(w516, "wheel_setup_516") \
    X(w57a, "wheel_setup_57a") X(w57b, "wheel_setup_57b") X(w57e, "wheel_setup_57e") X(w57f, "wheel_setup_57f")          \
    X(wSweepFrom, "wheel_sweep_from") X(wSweepTo, "wheel_sweep_to") X(menuFont, "menu_style_font")

static struct {
#define DECL_FN(type, name, anchor) type name;
#define DECL_FIELD(name, anchor) NSInteger name;
    FUNCS(DECL_FN)
    FIELDS(DECL_FIELD)
} F;
static int gState;  // 0: not resolved yet, 1: every anchor there, -1: one is missing (logged once)

static BOOL ready(void) {
    if (gState) return gState > 0;
    if (!FLMEngineBase()) return NO;
    NSMutableArray *missing = [NSMutableArray array];
#define RESOLVE_FN(type, name, anchor)        \
    F.name = (type)FLMAnchor(@anchor);        \
    if (!F.name) [missing addObject:@anchor];
#define RESOLVE_FIELD(name, anchor)           \
    F.name = FLMAnchorField(@anchor);         \
    if (F.name < 0) [missing addObject:@anchor];
    FUNCS(RESOLVE_FN)
    FIELDS(RESOLVE_FIELD)
    gState = missing.count ? -1 : 1;
    if (missing.count) FLMLog(@"paint: FL's canvas unavailable, anchors missing: %@", [missing componentsJoinedByString:@", "]);
    return gState > 0;
}

#define AT(obj, off, type) (*(type *)((uint8_t *)(obj) + (off)))
#define VMT(obj, slot, type) (*(type *)(*(uint8_t **)(obj) + (slot)))

static void *metricsOf(void *control) {
    void *canvas = control ? AT(control, F.canvas, void *) : NULL;
    return canvas ? AT(canvas, F.metrics, void *) : NULL;
}

BOOL FLMPaintReady(void) { return ready(); }

// ---- inside a paint ----

void *FLMPaintDIB(void *control) {
    if (!ready() || !control) return NULL;
    void *canvas = AT(control, F.canvas, void *);
    return canvas ? AT(canvas, F.dib, void *) : NULL;
}

CGFloat FLMPaintScale(void *control) {
    void *m = ready() ? metricsOf(control) : NULL;
    return m ? AT(m, F.mScale, float) : 0;
}

FLMPaintRect FLMPaintClip(void *dib) { return ready() && dib ? AT(dib, F.clip, FLMPaintRect) : (FLMPaintRect){0, 0, 0, 0}; }

// FL's fill and frame take their alpha beside an opaque color, 0x100 for opaque: the color's own alpha byte.
static int alphaOf(uint32_t argb) { return argb >> 24 == 0xFF ? 0x100 : (int)(argb >> 24); }

void FLMPaintFill(void *dib, FLMPaintRect r, uint32_t argb) {
    if (ready() && dib && r.r > r.l && r.b > r.t) F.fill(dib, r, argb | 0xff000000u, alphaOf(argb));
}

void FLMPaintFrame(void *dib, FLMPaintRect r, uint32_t argb, int thickness) {
    if (ready() && dib && r.r > r.l && r.b > r.t) F.frame(dib, r, argb | 0xff000000u, alphaOf(argb), thickness);
}

// FL's disc takes its alpha as a float beside an opaque color.
void FLMPaintDisc(void *dib, float cx, float cy, float inner, float radius, uint32_t argb) {
    if (ready() && dib && radius > 0) F.disc(dib, argb | 0xff000000u, cx, cy, inner, radius, (float)(argb >> 24) / 255.0f);
}

// FL gets constant strings (FLMFpcConstString, kept for good), as its own text calls use; a text that changes all the
// time (a level in dB) adds one small string per value seen.
void FLMPaintText(void *dib, void *font, NSString *text, FLMPaintRect r, uint32_t flags, uint32_t argb) {
    if (!ready() || !dib || !font || !text.length || r.r <= r.l || r.b <= r.t) return;
    int32_t rect[4] = {r.l, r.t, r.r, r.b};
    F.text(dib, font, FLMFpcConstString(text), rect, flags, argb, 0x100);
}

// FL's letters in a line of its font size s: the line is 1.19 s high, the cap top 0.23 s and the baseline 0.865 s below
// its top.
void FLMPaintTextMiddle(void *dib, void *font, NSString *text, FLMPaintRect r, uint32_t flags, uint32_t argb) {
    CGFloat size = FLMPaintFontSize(font);
    if (size > 0) {
        r.t = (int)lround((r.t + r.b) / 2.0 - (0.23 + 0.865) / 2 * size);
        r.b = r.t + (int)ceil(1.19 * size);
    }
    FLMPaintText(dib, font, text, r, flags, argb);
}

void FLMPaintControl(void *dib, void *control, int x, int y) {
    if (ready() && dib && control) F.paintTo(control, dib, x, y);
}

// The mixer slot buttons' font isn't it: FL draws it slanted (empty slots' "Slot N").
void *FLMPaintFont(void) { return ready() ? F.nameFonts[0] : NULL; }

// The item font of FL's menu style (TQuickMenuProp), which FL's popup menus draw with.
void *FLMPaintMenuFont(void) {
    uint8_t *style = ready() ? *F.menuStyle : NULL;
    return style ? AT(style, F.menuFont, void *) : NULL;
}

CGFloat FLMPaintFontSize(void *font) {
    NSInteger off = font ? FLMAnchorField(@"font_size") : -1;
    float size = off >= 0 ? AT(font, off, float) : 0;
    return size > 0 && size < 200 ? size : 0;
}

// ---- FL's knob ----

// FL's live knob each look copies (FL themes, sizes and recolors its own on every theme change and mixer zoom): mixer
// track 1's pan knob; the mixer slot list's first mix knob.
static uint8_t *lookReference(FLMPaintKnobLook look) {
    if (look == FLMKnobSlotMix) return *F.slotMixWheel;
    return AT(F.mixerTracks + F.mixerStride, F.panWheel, uint8_t *);
}

// The fields of FL's knob its theme pass doesn't set the way FL's own knob has them (ground, base, colors 0…4, the size
// floats, wheel_look_5c4): copied from the live knob, the stamp is pixel-equal to it on every theme.
static void copyLook(uint8_t *wheel, uint8_t *ref) {
    NSInteger look[] = {F.wGround, F.wBase, F.wColor0, F.wColor1, F.wColor2, F.wColor3, F.wColor4, F.wSizeA, F.wSizeB, F.wSizeC, F.w5c4};
    for (size_t i = 0; i < sizeof look / sizeof *look; i++) AT(wheel, look[i], uint32_t) = AT(ref, look[i], uint32_t);
}

static uint8_t *gWheels[3];

// A hidden FL wheel, never parented, set up as FL sets up its mixer knobs (FL's knob setup and its mixer layout's steps
// for pan; TFXForm.FormCreate's steps for the slot list's mix knob), then the style key, FL's theme pass and the live
// knob's look.
static uint8_t *makeWheel(FLMPaintKnobLook look) {
    uint8_t *ref = lookReference(look), *w = ref ? F.wheelCreate(F.wheelVmt, 1, NULL) : NULL;
    if (!w) return NULL;
    BOOL pan = look == FLMKnobPan, mix = look == FLMKnobSlotMix;
    F.wheelOptions(w, pan ? 0x202 : 0x200);  // 0x2: bipolar, lit from the centre
    AT(w, F.w516, uint8_t) = 1;
    AT(w, F.wSweepFrom, float) = AT(w, F.wSweepTo, float) = *F.sweep;
    VMT(w, F.vBase, ControlIntFn)(w, (int)AT(ref, F.wBase, uint32_t));
    F.wheelColor(w, 0, 0x40bcff);
    F.wheelColor(w, 1, (int)AT(w, F.wColor0, uint32_t));
    AT(w, F.w57a, uint8_t) = 1;
    AT(w, F.w57b, uint8_t) = 8;
    F.wheelStyle(w, 0);
    AT(w, F.w57f, uint8_t) = 0;
    AT(w, F.w57e, uint8_t) = 2;
    F.wheelColor(w, 3, mix ? 0x59534c : 0x4d4740);
    F.wheelColor(w, 4, (int)(mix ? AT(w, F.wColor3, uint32_t) : F.lighten(AT(w, F.wColor3, uint32_t), 0xc)));
    F.wheelColor(w, 2, 0x4f4a41);
    F.wheelSetupA(w, 0);
    F.wheelSetupB(w, 0);
    int max = pan ? 6400 : mix ? 12800 : 16000;
    if (!mix) {
        F.wheelSetupC(w, 0, 0);
        F.wheelSetupC(w, 1, 0);
        AT(w, F.w50a, uint16_t) = 4;
    }
    VMT(w, F.vRange, ControlInt2Fn)(w, 1, max);
    VMT(w, F.vRange, ControlInt2Fn)(w, 0, pan ? -max : 0);
    AT(w, F.wStep, uint32_t) = (uint32_t)max >> (mix ? 4 : 3);
    int def = pan ? 0 : max;
    VMT(w, F.vDefault, ControlIntFn)(w, def);
    VMT(w, F.vValue, ControlInt2Fn)(w, def, 0);
    if (!mix) {
        int32_t v = def;
        VMT(w, F.v528, Wheel528Fn)(w, &v, 0);
        if (pan) F.detent(*F.detentK, w, def);
        F.wheelColor(w, 3, (*F.lookMode != 7 ? -0x60606 : 0) + 0x514b44);
        F.wheelColor(w, 4, (int)F.lighten(AT(w, F.wColor3, uint32_t), 0xc));
    }
    AT(w, F.styleKey, const void *) = FLMFpcConstString(mix ? @"forms.mixer.controls.wheel.pluginmixwheel:wheel"
                                                            : @"forms.mixer.track.controls.wheel.pan:wheel");
    F.applyStyle(w, 1);
    copyLook(w, ref);
    FLMLogDebug(@"paint: FL wheel for look %d made", look);
    return w;
}

static uint8_t *wheelFor(FLMPaintKnobLook look) {
    if (look < FLMKnobPan || look > FLMKnobSlotMix || !ready() || !lookReference(look)) return NULL;
    return gWheels[look] ?: (gWheels[look] = makeWheel(look));
}

// A parentless control: SetBounds and SetValue invalidate nothing of FL's (no parent to tell), so they may run in a
// paint.
BOOL FLMPaintKnob(void *dib, void *control, FLMPaintKnobLook look, FLMPaintRect r, double value) {
    uint8_t *w = dib ? wheelFor(look) : NULL;
    int side = MIN(r.r - r.l, r.b - r.t);
    if (!w || side < 4) return NO;
    void *metrics = metricsOf(control);
    if (metrics) F.setMetrics(w, metrics);
    if (AT(w, F.width, int) != side || AT(w, F.height, int) != side) VMT(w, F.vSetBounds, SetBoundsFn)(w, 0, 0, side, side);
    int min = AT(w, F.wMin, int), max = AT(w, F.wMax, int);
    VMT(w, F.vValue, ControlInt2Fn)(w, (int)lround(min + fmin(fmax(value, 0), 1) * (max - min)), 0);
    copyLook(w, lookReference(look));
    F.paintTo(w, dib, r.l + (r.r - r.l - side) / 2, r.t + (r.b - r.t - side) / 2);
    return YES;
}

// ---- FL's LED ----

// FL's LED glyph's bitmap (`locked`: the one for a slot kept out of solo), a 32-bit TDIBmp of two frames side by side:
// its pixels, row stride, one frame's width and its height; NO when unavailable.
typedef struct { uint8_t *bits; int64_t stride; int w, h; } Glyph;

static BOOL ledGlyph(BOOL locked, Glyph *g) {
    static uint8_t **glyph, **glyphLocked;
    static NSDictionary<NSString *, NSNumber *> *f;
    if (!f && ready()) {
        glyph = FLMAnchor(@"led_glyph"), glyphLocked = FLMAnchor(@"led_glyph_locked");
        f = glyph && glyphLocked ? FLMAnchorFields(@[@"glyph_dib", @"dib_bits", @"dib_bpp", @"dib_stride", @"dib_width", @"dib_height"]) : nil;
    }
    uint8_t *owner = f ? (locked ? *glyphLocked : *glyph) : NULL, *dib = owner ? AT(owner, f[@"glyph_dib"].integerValue, uint8_t *) : NULL;
    if (!dib || AT(dib, f[@"dib_bpp"].integerValue, int) != 32) return NO;
    *g = (Glyph){AT(dib, f[@"dib_bits"].integerValue, uint8_t *), AT(dib, f[@"dib_stride"].integerValue, int64_t),
                 AT(dib, f[@"dib_width"].integerValue, int) / 2, AT(dib, f[@"dib_height"].integerValue, int)};
    return g->bits && g->w >= 4 && g->h >= 4 && g->w <= 64 && g->h <= 64 && g->stride >= 8 * g->w;
}

uint32_t FLMPaintLedSample(BOOL on) {
    Glyph g;
    if (!ledGlyph(NO, &g)) return 0;
    return *(uint32_t *)(g.bits + (g.h / 2) * g.stride + ((on ? g.w : 0) + g.w / 2) * 4) | 0xff000000u;
}

// FL's LED glyph: a 32-bit bitmap of two frames side by side (off, lit) that FL's slot list's mute switch draws,
// rendered by FL over its mixer's ground (the frame's corner pixel). Drawn here without that ground: its pixels are
// left out (around the glyph and in the lock's shackle), and an anti-aliased edge pixel touching it (between that
// ground and the LED's dark ring) is blended onto the panel's own ground. Every other pixel is the glyph's own and
// drawn as it is, as FL's switch draws it (an unlit LED's greys inside its ring too).
BOOL FLMPaintLed(void *dib, void *control, FLMPaintRect r, BOOL on, BOOL locked) {
    Glyph g;
    if (!dib || !ledGlyph(locked, &g)) return NO;
    uint8_t *bits = g.bits;
    int64_t stride = g.stride;
    int w = g.w, h = g.h;
    int fx = on ? w : 0, x0 = r.l + (r.r - r.l - w) / 2, y0 = r.t + (r.b - r.t - h) / 2;
    uint32_t (^at)(int, int) = ^uint32_t(int x, int y) { return *(uint32_t *)(bits + y * stride + (fx + x) * 4) | 0xff000000u; };
    uint32_t ground = at(0, 0), ring = ground;
    int (^lum)(uint32_t) = ^int(uint32_t c) { return (int)(c >> 16 & 0xff) + (int)(c >> 8 & 0xff) + (int)(c & 0xff); };
    for (int x = 0; x < w / 2; x++)  // the LED's dark ring: the darkest pixel from its left edge to its middle
        if (lum(at(x, h / 2)) < lum(ring)) ring = at(x, h / 2);
    float e[3] = {(float)(ring >> 16 & 0xff) - (ground >> 16 & 0xff), (float)(ring >> 8 & 0xff) - (ground >> 8 & 0xff),
                  (float)(ring & 0xff) - (ground & 0xff)}, ee = e[0] * e[0] + e[1] * e[1] + e[2] * e[2];
    // bare: a pixel of FL's ground, which isn't drawn.
    BOOL (^bare)(int, int) = ^BOOL(int x, int y) { return x >= 0 && y >= 0 && x < w && y < h && at(x, y) == ground; };
    for (int y = 0; y < h; y++) {
        int run = -1, runAlpha = 0;  // equal pixels side by side: one FL fill
        uint32_t runColor = 0;
        for (int x = 0; x <= w; x++) {
            uint32_t c = x < w ? at(x, y) : ground, color = c;
            int alpha = -1;  // nothing drawn: FL's ground (and past the row's end)
            if (x < w && c != ground) {
                alpha = 0x100;
                BOOL edge = bare(x - 1, y) || bare(x + 1, y) || bare(x, y - 1) || bare(x, y + 1);
                float d[3] = {(float)(c >> 16 & 0xff) - (ground >> 16 & 0xff), (float)(c >> 8 & 0xff) - (ground >> 8 & 0xff),
                              (float)(c & 0xff) - (ground & 0xff)};
                float t = ee > 0 ? (d[0] * e[0] + d[1] * e[1] + d[2] * e[2]) / ee : 1, off = 0;
                for (int i = 0; i < 3; i++) off = fmaxf(off, fabsf(d[i] - t * e[i]));
                // A color on the line from the ground to the ring: the ring's, covering that share of the pixel.
                if (edge && t > 0 && t < 1 && off < 10) {
                    color = ring;
                    alpha = (int)lroundf(t * 0x100);
                }
            }
            if (run >= 0 && (alpha != runAlpha || color != runColor)) {
                F.fill(dib, FLMPaintRectXYWH(x0 + run, y0 + y, x - run, 1), runColor, runAlpha);
                run = -1;
            }
            if (alpha >= 0 && run < 0) run = x, runColor = color, runAlpha = alpha;
        }
    }
    return YES;
}

BOOL FLMPaintKnobMenu(FLMPaintKnobLook look, uint32_t event, NSPoint screen) {
    uint8_t *w = wheelFor(look), *main = w ? *F.mainForm : NULL, *menu = main ? AT(main, F.wheelMenu, uint8_t *) : NULL;
    void *fx = FLMFormInstance(@"TFXForm");
    if (!menu || !fx) return NO;
    AT(w, F.tag, int64_t) = event;  // FL's knob menu takes the event from its PopupComponent's Tag (WheelMenuPopup)
    // A wheel's OnChange lies at the offset of a paint box's OnPaint (F.onPaint). Wired as FL wires its slot mix knobs:
    // the handler writes Tag's event.
    AT(w, F.onPaint, void *) = F.changeGeneric;
    AT(w, F.onPaint + 8, void *) = fx;  // the handler's data (its Self): FL's mixer form
    return FLMMenuPopup(menu, w, screen);
}

void FLMPaintHeaderMeter(void *panel, void *dib, int track, int mixer) {
    uint8_t *form = ready() && dib ? *F.playlistForm : NULL, *arr = form ? F.arrangement() : NULL, *grid = form ? AT(form, F.eventPanel, uint8_t *) : NULL;
    void *m = metricsOf(panel);
    if (!arr || !grid || !m || track < 1 || track > 500) return;
    uint8_t *rec = arr + F.recBase + track * F.recStride;
    int top = AT(rec, F.recTop, int) - AT(grid, F.scrollY, int), bottom = top + AT(rec, F.recHeight, int), k = AT(m, F.mLine, int);
    int width = AT(panel, F.width, int);
    // The strip as AUTracksPanelPaint lays it out: FL rounds the right inset to nearest (frintx).
    int inset = (int)rint((double)(*F.insetK * AT(m, F.mScale, float)) + *F.insetC);
    FLMPaintRect r = {width - AT(form, F.strip, int), top + k, width - inset, bottom - 2 * k};
    if (r.r <= r.l || r.b <= r.t) return;
    F.meter(*F.meterScale, dib, r, mixer, track);
    // FL's outline of a selected track, drawn after its meter as FL does.
    if (AT(arr, F.selected + track * F.recStride, uint8_t))
        F.roundFrame(dib, r, AT(m, F.mCorner, int), AT(m, F.mCorner, int), *F.selectedColor, 0x100, 1, 1);
}

BOOL FLMPaintHeaderMeters(BOOL audio) { return ready() && *(audio ? F.audioMeters : F.instrumentMeters); }

// ---- outside a paint ----

uint32_t FLMPaintDropLineColor(void) {
    uint32_t *c = FLMAnchor(@"theme_drop_line");  // FxSlotDropPosIndicator's, as FL passes it to FillRect
    return c ? *c | 0xFF000000u : 0xFF000000u | FLMPaletteGet().selected;
}

BOOL FLMPaintCaptured(void *control) {
    void **captured = FLMAnchor(@"control_captured");
    return control && captured && *captured == control;
}

void FLMPaintInvalidate(void *control, FLMPaintRect r) {
    if (ready() && control && r.r > r.l && r.b > r.t) F.invalidateRect(control, r);
}

void FLMPaintInvalidateAll(void *control) {
    if (ready() && control) VMT(control, F.vInvalidate, ControlFn)(control);
}

void FLMPaintHeaderStrips(void) {
    if (ready() && *F.playlistForm) F.stripInvalidate(*F.playlistForm);
}

void FLMPaintCapture(void *control, BOOL on) {
    if (ready() && control) (on ? F.capture : F.release)(control);
}

// ---- paint boxes ----

@implementation FLMPaintBox {
@public
    void *_control, *_form;
    void (^_paint)(void *, int, int);
    void (^_mouse)(FLMPaintMouse, int, uint32_t, int, int);
}

- (void *)control { return _control; }
- (void *)form { return _form; }

- (void)setBounds:(NSRect)r {
    int x = (int)NSMinX(r), y = (int)NSMinY(r), w = (int)NSWidth(r), h = (int)NSHeight(r);
    if (!_control || (AT(_control, F.left, int) == x && AT(_control, F.top, int) == y && AT(_control, F.width, int) == w &&
                      AT(_control, F.height, int) == h))
        return;
    VMT(_control, F.vSetBounds, SetBoundsFn)(_control, x, y, w, h);
}

- (NSRect)bounds {
    return _control ? NSMakeRect(AT(_control, F.left, int), AT(_control, F.top, int), AT(_control, F.width, int), AT(_control, F.height, int))
                    : NSZeroRect;
}

- (void)setVisible:(BOOL)visible {
    if (_control) F.setVisible(_control, visible);
}

- (void)setTransparent:(BOOL)transparent {
    if (_control) F.setTransparent(_control, transparent);
}

- (void)bringToFront {
    if (_control) F.toFront(_control);
}

- (void)invalidate { FLMPaintInvalidateAll(_control); }
- (void)invalidate:(FLMPaintRect)r { FLMPaintInvalidate(_control, r); }

@end

// A box's object stays in this list for good (FL keeps its pointer as the handlers' data until it frees the box); one
// per box ever made, a handful per FL run.
static NSMutableArray<FLMPaintBox *> *gBoxes;

static FLMPaintBox *boxOf(void *data) {
    FLMPaintBox *b = (__bridge FLMPaintBox *)data;
    return b && b->_control ? b : nil;
}

static void boxPaint(void *data, void *sender) {
    FLMPaintBox *b = boxOf(data);
    void *dib = b ? FLMPaintDIB(sender) : NULL;
    if (dib) b->_paint(dib, AT(sender, F.width, int), AT(sender, F.height, int));
}

static void boxDown(void *data, void *sender, int button, uint32_t shift, int x, int y) {
    FLMPaintBox *b = boxOf(data);
    if (b) b->_mouse(FLMMouseDown, button, shift, x, y);
}

static void boxMove(void *data, void *sender, uint32_t shift, int x, int y) {
    FLMPaintBox *b = boxOf(data);
    if (b) b->_mouse(FLMMouseMove, 0, shift, x, y);
}

static void boxUp(void *data, void *sender, int button, uint32_t shift, int x, int y) {
    FLMPaintBox *b = boxOf(data);
    if (b) b->_mouse(FLMMouseUp, button, shift, x, y);
}

static void boxLeave(void *data, void *sender) {
    FLMPaintBox *b = boxOf(data);
    if (b) b->_mouse(FLMMouseLeave, 0, 0, 0, 0);
}

// TMouseWheelEvent, as AUTracksPanelMouseWheel takes it: shift, delta, the point as one TPoint, var handled.
static void boxWheel(void *data, void *sender, uint32_t shift, int delta, uint64_t point, uint8_t *handled) {
    FLMPaintBox *b = boxOf(data);
    if (!b) return;
    b->_mouse(FLMMouseWheel, delta, shift, (int32_t)(point & 0xffffffff), (int32_t)(point >> 32));
    if (handled) *handled = 1;
}

FLMPaintBox *FLMPaintBoxNew(void *form, void *sibling, void (^paint)(void *, int, int), void (^mouse)(FLMPaintMouse, int, uint32_t, int, int)) {
    void *metrics = ready() && form ? metricsOf(sibling) : NULL;
    CreateFn create = metrics ? AT(F.boxVmt, F.vCreate, CreateFn) : NULL;  // TQuickPaintBox.Create, from its VMT
    uint8_t *box = create ? create(F.boxVmt, 1, form) : NULL;  // owned by the form: FL frees it with it
    if (!box) return nil;
    VMT(box, F.vSetParent, SetParentFn)(box, form);
    F.setMetrics(box, metrics);
    FLMPaintBox *b = [FLMPaintBox new];
    b->_control = box;
    b->_form = form;
    b->_paint = [paint copy];
    b->_mouse = [mouse copy];
    if (!gBoxes) gBoxes = [NSMutableArray array];
    [gBoxes addObject:b];
    void *data = (__bridge void *)b;
    void *handlers[][2] = {{(void *)boxPaint, (void *)F.onPaint}, {(void *)boxDown, (void *)F.mDown}, {(void *)boxMove, (void *)F.mMove},
                           {(void *)boxUp, (void *)F.mUp}, {(void *)boxLeave, (void *)F.mLeave}, {(void *)boxWheel, (void *)F.mWheel}};
    for (size_t i = 0; i < sizeof handlers / sizeof *handlers; i++) {
        NSInteger off = (NSInteger)handlers[i][1];
        AT(box, off, void *) = handlers[i][0];
        AT(box, off + 8, void *) = data;  // FL's event fields are method pointers: code, then data
    }
    FLMLog(@"paint: FL paint box %p on form %p", box, form);
    return b;
}

// FL frees a form's child controls itself once its FormDestroy returned: the boxes are only dropped.
static FLMEventHandler origFormDestroy;

static void formDestroy(void *self, void *sender) {
    for (FLMPaintBox *b in gBoxes)
        if (b->_form == self) {
            FLMLog(@"paint: FL paint box %p goes with its form", b->_control);
            b->_control = b->_form = NULL;
        }
    origFormDestroy(self, sender);
}

void FLMPaintStart(void) {
    static BOOL started;
    if (started) return;
    started = YES;
    FLMHookMethod(@"FormDestroy", @"TEventEditForm", (void *)formDestroy, (void **)&origFormDestroy);
    dispatch_async(dispatch_get_main_queue(), ^{  // AppKit once FL's main made its application
        [NSNotificationCenter.defaultCenter addObserverForName:FLMThemeChanged object:nil queue:nil usingBlock:^(NSNotification *n) {
            for (int i = 0; i < 3; i++)
                if (gWheels[i]) F.applyStyle(gWheels[i], 1);  // FL's theme pass; the look is copied at each stamp
        }];
    });
}
