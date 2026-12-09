// The ring's geometry (geometry.h). Angles run from straight up, clockwise, in FL's pixel coordinates (y down); the
// radii per size are in points, scaled to FL pixels.
#import "geometry.h"
#import <math.h>

// Outer and inner (cancel zone) radius per size, in points.
static const float kOuter[3] = {72, 92, 116}, kInner[3] = {24, 28, 34};

FMRadialRing FMRadialRingMake(float cx, float cy, int count, int size, float scale) {
    if (size < 0 || size > 2) size = 1;
    return (FMRadialRing){cx, cy, kInner[size] * scale, kOuter[size] * scale, count};
}

int FMRadialHit(FMRadialRing r, float x, float y) {
    float dx = x - r.cx, dy = y - r.cy;
    if (r.count < 1 || hypotf(dx, dy) < r.inner) return -1;
    float sector = 2 * (float)M_PI / r.count;
    float angle = atan2f(dx, -dy) + sector / 2;  // 0 straight up, clockwise; shifted so wedge 0 starts at 0
    if (angle < 0) angle += 2 * (float)M_PI;
    return (int)(angle / sector) % r.count;
}

void FMRadialSlot(FMRadialRing r, int i, float *x, float *y) {
    float angle = i * 2 * (float)M_PI / (r.count ? r.count : 1), d = (r.inner + r.outer) / 2;
    *x = r.cx + d * sinf(angle);
    *y = r.cy - d * cosf(angle);
}

void FMRadialSector(FMRadialRing r, int i, float *from, float *to) {
    float sector = 2 * (float)M_PI / (r.count ? r.count : 1);
    *from = (i - 0.5f) * sector;
    *to = (i + 0.5f) * sector;
}

int FMRadialMoved(float px, float py, float x, float y, float scale, float points) { return hypotf(x - px, y - py) >= points * scale; }
