// The ring's geometry, pure: `count` wedges around a center, wedge 0 centered straight up, then clockwise (screen
// coordinates, y down). Inside the inner radius is the cancel zone.
#ifndef FMRADIAL_GEOMETRY_H
#define FMRADIAL_GEOMETRY_H

/// A ring in FL pixels: its center, its inner radius (the cancel zone's), its outer radius and its number of wedges.
typedef struct { float cx, cy, inner, outer; int count; } FMRadialRing;

/// The ring around (cx, cy) in FL pixels. `size`: 0 small, 1 medium, 2 large (anything else: medium); `scale`: FL
/// pixels per point.
FMRadialRing FMRadialRingMake(float cx, float cy, int count, int size, float scale);
/// The wedge the direction of (x, y) points at, 0..count-1, at any distance beyond the inner radius; -1 inside it, or
/// when the ring has no wedge.
int FMRadialHit(FMRadialRing ring, float x, float y);
/// The center of wedge i's icon, midway between the inner and outer radius.
void FMRadialSlot(FMRadialRing ring, int i, float *x, float *y);
/// Wedge i's span in radians, 0 straight up, clockwise: from < to, to - from = a full turn / count.
void FMRadialSector(FMRadialRing ring, int i, float *from, float *to);
/// Whether the pointer at (x, y) has moved `points` or more from the press at (px, py) (FL pixels).
int FMRadialMoved(float px, float py, float x, float y, float scale, float points);

#endif
