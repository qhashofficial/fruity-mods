// FL's vector renderer on a paint bitmap: the Agg2D interface on Blend2D that FL attaches to a TDIBmp (anchor
// dib_vector_interface) and draws its knobs with. Filled ring sectors and lines, antialiased, in the control's pixels
// under FL's own origin and clip, so they are part of FL's frame like FL's fills. Inside a paint only (the bitmap
// FLMPaintDIB gives). Main thread.
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// YES when every anchor this service uses is there for this FL.
BOOL FLMVectorReady(void);

/// A ring sector's outline: the outer arc from `from` to `to` (radians, 0 straight up, clockwise, y down), then the
/// inner arc back. Points: 0 outer at from, 1 outer at to, 2 inner at to, 3 inner at from; `large` when the span passes
/// half a turn; the arcs' sweep flags as SVG's arc takes them in y-down pixels (1 clockwise on screen): the outer 1,
/// the inner 0.
typedef struct { float x[4], y[4]; int large, outerSweep, innerSweep; } FLMSectorPath;
/// The outline of the ring sector around (cx, cy) between radii `inner` and `outer`, from `from` to `to`. Pure.
FLMSectorPath FLMVectorSectorPath(float cx, float cy, float inner, float outer, float from, float to);

/// A filled ring sector (inner 0: a pie slice; a full turn: a ring, drawn with FL's disc). argb 0xAARRGGBB. Nothing is
/// drawn without FL's vector renderer.
void FLMVectorSector(void *dib, float cx, float cy, float inner, float outer, float from, float to, uint32_t argb);
/// A straight line `width` pixels wide. Nothing is drawn without FL's vector renderer.
void FLMVectorLine(void *dib, float x0, float y0, float x1, float y1, float width, uint32_t argb);

NS_ASSUME_NONNULL_END
