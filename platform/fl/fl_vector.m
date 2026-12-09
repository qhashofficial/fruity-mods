// Ring sectors and lines through FL's vector renderer on a paint bitmap (fl_vector.h).
#import "fl_vector.h"
#import <math.h>
#import "anchors.h"
#import "fl_paint.h"
#import "hooks.h"
#import "log.h"

typedef void *(*VectorFn)(void *dib);
typedef void (*DibFn)(void *dib);
typedef void (*SetClipFn)(void *dib, FLMPaintRect r, uint32_t flags);
typedef void (*V0)(void *self);
typedef void (*VInt)(void *self, int value);
typedef void (*VDouble)(void *self, double value);
typedef void (*VXY)(void *self, double x, double y);
// SVG's arc: the doubles go in d0-d4 and the two flags in w1, w2, whatever their order here (AAPCS64).
typedef void (*VArc)(void *self, double rx, double ry, double angle, int large, int sweep, double x, double y);

static struct {
    VectorFn vector;
    DibFn origin;
    SetClipFn setClip;
    void **factory;  // FL's factory of vector interfaces, set when FL loaded libblend2d; FL calls it unguarded
    NSInteger clip, iface, fillColor, lineColor, lineWidth, resetPath, moveTo, lineTo, arcTo, closePolygon, drawPath;
} F;

static BOOL ready(void) {
    static int state;  // 0 not tried, 1 ready, -1 missing (logged once)
    if (state || !FLMEngineBase()) return state > 0;
    F.vector = (VectorFn)FLMAnchor(@"dib_vector");
    F.origin = (DibFn)FLMAnchor(@"dib_vector_origin");
    F.setClip = (SetClipFn)FLMAnchor(@"dib_set_clip");
    F.factory = (void **)FLMAnchor(@"vector_factory");
    NSString *const names[] = {@"dib_clip", @"dib_vector_interface", @"vector_fill_color", @"vector_line_color", @"vector_line_width", @"vector_reset_path",
                               @"vector_move_to", @"vector_line_to", @"vector_arc_to", @"vector_close_polygon", @"vector_draw_path"};
    NSInteger *const slots[] = {&F.clip, &F.iface, &F.fillColor, &F.lineColor, &F.lineWidth, &F.resetPath, &F.moveTo, &F.lineTo, &F.arcTo,
                                &F.closePolygon, &F.drawPath};
    BOOL ok = F.vector && F.origin && F.setClip && F.factory;
    for (size_t i = 0; i < sizeof slots / sizeof *slots; i++) ok &= (*slots[i] = FLMAnchorField(names[i])) >= 0;
    state = ok ? 1 : -1;
    if (!ok) FLMLog(@"vector: FL's vector renderer unavailable (anchors missing)");
    return ok;
}

BOOL FLMVectorReady(void) { return ready(); }

#define SLOT(v, off, type) (*(type *)(*(uint8_t **)(v) + (off)))

// The bitmap's vector interface with FL's origin and FL's clip, as FL's own vector drawing sets them. FL makes the
// interface on first use through its factory pointer without a check: without a factory (libblend2d not loaded) nothing
// is drawn.
static void *begin(void *dib) {
    if (!ready() || !dib) return NULL;
    if (!*(void **)((uint8_t *)dib + F.iface) && !*F.factory) {
        static BOOL logged;
        if (!logged) FLMLog(@"vector: FL has no vector renderer (its factory is unset): wedges and lines are not drawn");
        logged = YES;
        return NULL;
    }
    void *v = F.vector(dib);
    if (!v) return NULL;
    F.origin(dib);
    F.setClip(dib, *(FLMPaintRect *)((uint8_t *)dib + F.clip), 1);
    return v;
}

static int abgr(uint32_t argb) { return (int)((argb & 0xff00ff00u) | (argb & 0xff) << 16 | (argb >> 16 & 0xff)); }

FLMSectorPath FLMVectorSectorPath(float cx, float cy, float inner, float outer, float from, float to) {
    FLMSectorPath p;
    const float a[4] = {from, to, to, from}, r[4] = {outer, outer, inner, inner};
    for (int i = 0; i < 4; i++) p.x[i] = cx + r[i] * sinf(a[i]), p.y[i] = cy - r[i] * cosf(a[i]);
    p.large = to - from > (float)M_PI;
    p.outerSweep = 1, p.innerSweep = 0;
    return p;
}

void FLMVectorSector(void *dib, float cx, float cy, float inner, float outer, float from, float to, uint32_t argb) {
    if (!dib || !(outer > 0) || !(to > from)) return;
    if (to - from >= 2 * (float)M_PI - 1e-4f) {  // a full turn: FL's disc
        FLMPaintDisc(dib, cx, cy, inner, outer, argb);
        return;
    }
    void *v = begin(dib);
    if (!v) return;
    FLMSectorPath p = FLMVectorSectorPath(cx, cy, inner, outer, from, to);
    SLOT(v, F.resetPath, V0)(v);
    SLOT(v, F.moveTo, VXY)(v, p.x[0], p.y[0]);
    SLOT(v, F.arcTo, VArc)(v, outer, outer, 0, p.large, p.outerSweep, p.x[1], p.y[1]);
    if (inner >= 0.5f) {
        SLOT(v, F.lineTo, VXY)(v, p.x[2], p.y[2]);
        SLOT(v, F.arcTo, VArc)(v, inner, inner, 0, p.large, p.innerSweep, p.x[3], p.y[3]);
    } else
        SLOT(v, F.lineTo, VXY)(v, cx, cy);
    SLOT(v, F.closePolygon, V0)(v);
    SLOT(v, F.fillColor, VInt)(v, abgr(argb));
    SLOT(v, F.drawPath, VInt)(v, 0);  // fill only
}

void FLMVectorLine(void *dib, float x0, float y0, float x1, float y1, float width, uint32_t argb) {
    void *v = width > 0 ? begin(dib) : NULL;
    if (!v) return;
    SLOT(v, F.resetPath, V0)(v);
    SLOT(v, F.moveTo, VXY)(v, x0, y0);
    SLOT(v, F.lineTo, VXY)(v, x1, y1);
    SLOT(v, F.lineColor, VInt)(v, abgr(argb));
    SLOT(v, F.lineWidth, VDouble)(v, width);
    SLOT(v, F.drawPath, VInt)(v, 1);  // stroke only
}
