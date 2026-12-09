// The track header controls' layout and the knob and meter math (overlay_layout.h). Pure: no FL access.
#import "overlay_layout.h"

static const CGFloat kControl = 14;

// The next control `width` wide left of *x, `gap` from the one placed before it (no gap for the first).
static NSRect place(CGFloat *x, BOOL *placed, CGFloat gap, CGFloat width, CGFloat y) {
    *x -= (*placed ? gap : 0) + width;
    *placed = YES;
    return NSMakeRect(*x, y, width, kControl);
}

FLMHeaderRects FLMHeaderLayout(NSRect header, CGFloat strip, BOOL automation, BOOL autoOn, BOOL meters) {
    FLMHeaderRects r = {NSZeroRect, NSZeroRect, NSZeroRect, NSZeroRect, NSZeroRect, NSZeroRect};
    // A fixed 80 pt: it fits FL's default header column (112 pt, its mute switch from 82.5 pt); a narrower header gets
    // no controls.
    if (NSWidth(header) - strip < 80 || NSHeight(header) < 18) return r;
    CGFloat top = NSMaxY(header) - 16, right = NSMaxX(header) - strip - 4, x = right;
    BOOL placed = NO;
    // Each gap belongs to the control on its left, so an absent A leaves stereo's 4 pt to the meter.
    if (meters) r.meter = place(&x, &placed, 0, 6, top);
    if (automation) r.a = place(&x, &placed, 2, kControl, top);
    r.stereo = place(&x, &placed, 4, kControl, top);
    r.pan = place(&x, &placed, 2, kControl, top);
    r.volume = place(&x, &placed, 2, kControl, top);
    if (!autoOn) return r;
    if (NSHeight(header) >= 36) {
        r.chooser = NSMakeRect(NSMinX(r.volume), NSMaxY(header) - 34, right - NSMinX(r.volume), kControl);
    } else {
        r.chooser = NSMakeRect(NSMinX(r.volume), top, NSMaxX(r.stereo) - NSMinX(r.volume), kControl);
        r.volume = r.pan = r.stereo = NSZeroRect;
    }
    return r;
}

FLMHeaderRects FLMHeaderLineLayout(NSRect line, BOOL meters) {
    FLMHeaderRects r = {NSZeroRect, NSZeroRect, NSZeroRect, NSZeroRect, NSZeroRect, NSZeroRect};
    // The widest knob `count` of them fit with 2 pt gaps (and the meter), in half points, at most 14 pt and the line's
    // height.
    CGFloat (^knob)(int, BOOL) = ^CGFloat(int count, BOOL meter) {
        CGFloat k = floor((NSWidth(line) - 2 * (count - 1) - (meter ? 8 : 0)) / count * 2) / 2;
        return fmin(fmin(k, kControl), NSHeight(line));
    };
    if (meters && knob(3, YES) < 9) meters = NO;
    int count = 3;
    CGFloat k = knob(3, meters);
    if (k < FLMKnobMin) k = knob(count = 2, meters = NO);  // the stereo knob goes before the knobs do
    if (k < FLMKnobMin) return r;
    CGFloat x = NSMaxX(line), y = NSMidY(line) - k / 2;
    if (meters) {
        x -= 6;
        r.meter = NSMakeRect(x, y, 6, k);
        x -= 2;
    }
    if (count == 3) {
        r.stereo = NSMakeRect(x -= k, y, k, k);
        x -= 2;
    }
    r.pan = NSMakeRect(x -= k, y, k, k);
    r.volume = NSMakeRect(x -= 2 + k, y, k, k);
    return r;
}

FLMHeaderPart FLMHeaderHit(FLMHeaderRects r, NSPoint p) {
    NSRect parts[] = {r.volume, r.pan, r.stereo, r.a, r.chooser, r.meter};  // FLMPartVolume … FLMPartMeter, in order
    for (int i = 0; i < 6; i++)
        if (NSPointInRect(p, parts[i])) return (FLMHeaderPart)(FLMPartVolume + i);
    return FLMPartNone;
}

double FLMKnobDrag(double start, CGFloat dy, BOOL fine) { return fmin(fmax(start + dy / (fine ? 2000 : 200), 0), 1); }

double FLMKnobDefault(FLMHeaderPart part) { return part == FLMPartVolume ? 0.8 : 0.5; }

CGFloat FLMMeterHeight(float peak, CGFloat full) {
    // As FL's own level bars: linear, the peak times 0.85, at most the whole height.
    double x = isfinite(peak) && peak > 0 ? peak : 0;
    return fmin(x * 0.85, 1) * full;
}

BOOL FLMOverlayStateValid(FLMWatchMark base, FLMWatchMark now) {
    return base.resets == now.resets && base.arrangement == now.arrangement;
}
