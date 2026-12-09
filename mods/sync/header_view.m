// The track header rows (header_view.h): their parts placed by overlay_layout.h, and FL's knobs and meters (or an
// unsync track's ring) stamped inside FL's paint of the header column.
#import "header_view.h"
#import "fl_paint.h"

@implementation FLMHeaderRow
@end

// The column's points (y up, its bottom left) to the header panel's pixels (y down, its top left).
static FLMPaintRect pixels(NSRect r, CGFloat k, CGFloat height) {
    return (FLMPaintRect){(int)round(NSMinX(r) * k), (int)round((height - NSMaxY(r)) * k), (int)round(NSMaxX(r) * k),
                          (int)round((height - NSMinY(r)) * k)};
}

@implementation FLMHeaderView

- (instancetype)init {
    if ((self = [super init])) {
        _rows = @[];
        _knobs = YES;
    }
    return self;
}

- (FLMHeaderRects)rectsOf:(FLMHeaderRow *)row {
    FLMHeaderRects r = {NSZeroRect, NSZeroRect, NSZeroRect, NSZeroRect, NSZeroRect, NSZeroRect};
    if (_knobs) r = _automation ? FLMHeaderLayout(row.header, row.strip, _automation, row.autoOn, NO) : FLMHeaderLineLayout(row.line, NO);
    return r;
}

- (FLMHeaderRow *)rowAt:(NSPoint)p part:(FLMHeaderPart *)part {
    if (part) *part = FLMPartNone;
    for (FLMHeaderRow *row in _rows) {
        if (row.unsync || !NSPointInRect(p, row.header)) continue;
        FLMHeaderRects r = [self rectsOf:row];
        if (NSIsEmptyRect(NSUnionRect(r.volume, r.chooser))) return nil;  // nothing drawn on the row
        if (part) *part = FLMHeaderHit(r, p);
        return row;
    }
    return nil;
}

- (void)paintPanel:(void *)panel dib:(void *)dib pixels:(CGFloat)k height:(CGFloat)height metersOnly:(BOOL)metersOnly {
    for (FLMHeaderRow *row in _rows) {
        if (row.unsync) {  // a thin ring where a sync track's meter is, in FL's dim text grey: "no strip of its own"
            CGFloat radius = MAX(2, MIN(row.strip / 2 - 1, 3)) * k;
            FLMPaintDisc(dib, (float)((NSMaxX(row.header) - row.strip / 2) * k), (float)((height - NSMidY(row.header)) * k),
                         (float)(radius - MAX(1, k)), (float)radius, 0x99A0A0A0);
            continue;
        }
        if (_meters && _stripMeters && !row.ownMeter) FLMPaintHeaderMeter(panel, dib, row.track, row.mixer);
        if (!_knobs || metersOnly) continue;
        FLMHeaderRects r = [self rectsOf:row];
        if (!NSIsEmptyRect(r.volume)) FLMPaintKnob(dib, panel, FLMKnobVolume, pixels(r.volume, k, height), row.volume);
        if (!NSIsEmptyRect(r.pan)) FLMPaintKnob(dib, panel, FLMKnobPan, pixels(r.pan, k, height), row.pan);
        if (!NSIsEmptyRect(r.stereo)) FLMPaintKnob(dib, panel, FLMKnobPan, pixels(r.stereo, k, height), row.stereo);
    }
}

@end
