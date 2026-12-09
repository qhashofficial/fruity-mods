// Pure native tests of the overlays' layout and math (the track header's knobs, meter and rows): no FL, no fake FL, no
// MIDI. Linked against the platform and Sync's test build and run from the repo root, like logic. Prints PASS/FAIL
// lines; exit status = number of failures.
#import <Foundation/Foundation.h>
#import "fl_paint.h"
#import "header_view.h"
#import "overlay_layout.h"
#import "widgets.h"

static int failures;

static void check(BOOL ok, NSString *what) {
    printf("%s %s\n", ok ? "PASS" : "FAIL", what.UTF8String);
    if (!ok) failures++;
}

static BOOL near(double a, double b, double within) { return fabs(a - b) <= within; }

static NSRect R(CGFloat x, CGFloat y, CGFloat w, CGFloat h) { return NSMakeRect(x, y, w, h); }

static BOOL same(NSRect a, NSRect b) { return NSEqualRects(a, b); }

static NSString *show(FLMHeaderRects r) {
    return [NSString stringWithFormat:@"volume %@, pan %@, stereo %@, a %@, chooser %@, meter %@", NSStringFromRect(r.volume),
                                      NSStringFromRect(r.pan), NSStringFromRect(r.stereo), NSStringFromRect(r.a),
                                      NSStringFromRect(r.chooser), NSStringFromRect(r.meter)];
}

static void checkLayout(FLMHeaderRects r, BOOL ok, NSString *what) {
    check(ok, what);
    if (!ok) printf("  got %s\n", show(r).UTF8String);
}

// A 200 × 40 pt header at (0, 100) with FL's 12 pt selection strip at its right edge.
static const NSRect kHeader = {{0, 100}, {200, 40}};

static void test_header_layout_full(void) {
    FLMHeaderRects r = FLMHeaderLayout(kHeader, 12, YES, NO, YES);
    checkLayout(r, same(r.meter, R(178, 124, 6, 14)) && same(r.a, R(162, 124, 14, 14)) && same(r.stereo, R(144, 124, 14, 14)) &&
                       same(r.pan, R(128, 124, 14, 14)) && same(r.volume, R(112, 124, 14, 14)) && same(r.chooser, NSZeroRect),
                @"header layout: meter, A, stereo, pan, volume from the strip leftwards, no chooser");
}

static void test_header_layout_lower_line(void) {
    FLMHeaderRects r = FLMHeaderLayout(kHeader, 12, NO, NO, NO);
    checkLayout(r, same(r.stereo, R(170, 124, 14, 14)) && same(r.pan, R(154, 124, 14, 14)) && same(r.volume, R(138, 124, 14, 14)) &&
                       same(r.a, NSZeroRect) && same(r.meter, NSZeroRect) && same(r.chooser, NSZeroRect),
                @"header layout: without A and meter the knobs start at the strip");
    r = FLMHeaderLayout(kHeader, 12, NO, NO, YES);
    checkLayout(r, same(r.meter, R(178, 124, 6, 14)) && same(r.stereo, R(160, 124, 14, 14)) && same(r.pan, R(144, 124, 14, 14)) &&
                       same(r.volume, R(128, 124, 14, 14)) && same(r.a, NSZeroRect),
                @"header layout: without A the meter sits 4 pt from stereo");
    r = FLMHeaderLayout(kHeader, 12, YES, NO, NO);
    checkLayout(r, same(r.a, R(170, 124, 14, 14)) && same(r.stereo, R(152, 124, 14, 14)) && same(r.meter, NSZeroRect),
                @"header layout: without the meter A starts at the strip, stereo 4 pt from it");
}

static void test_header_layout_chooser(void) {
    FLMHeaderRects r = FLMHeaderLayout(kHeader, 12, YES, YES, YES);
    checkLayout(r, same(r.chooser, R(112, 106, 72, 14)) && same(r.volume, R(112, 124, 14, 14)) && same(r.pan, R(128, 124, 14, 14)) &&
                       same(r.stereo, R(144, 124, 14, 14)) && same(r.a, R(162, 124, 14, 14)) && same(r.meter, R(178, 124, 6, 14)),
                @"header layout: a header 40 pt high shows the chooser in a second band, knobs as ever");
    r = FLMHeaderLayout(R(0, 100, 200, 24), 12, YES, YES, YES);
    checkLayout(r, same(r.volume, NSZeroRect) && same(r.pan, NSZeroRect) && same(r.stereo, NSZeroRect) &&
                       same(r.chooser, R(112, 108, 46, 14)) && same(r.a, R(162, 108, 14, 14)) && same(r.meter, R(178, 108, 6, 14)),
                @"header layout: a header 24 pt high gives the knobs' place to the chooser");
    r = FLMHeaderLayout(R(0, 100, 200, 36), 12, YES, YES, YES);
    checkLayout(r, same(r.chooser, R(112, 102, 72, 14)) && same(r.volume, R(112, 120, 14, 14)),
                @"header layout: 36 pt is high enough for the second band");
}

static void test_header_line_layout(void) {
    FLMHeaderRects zero = {NSZeroRect, NSZeroRect, NSZeroRect, NSZeroRect, NSZeroRect, NSZeroRect};
    // A free lower line of 70 pt (FL's rows without an icon between "…" and the mute switch): everything at 14 pt.
    FLMHeaderRects r = FLMHeaderLineLayout(R(20, 10, 70, 14), YES);
    checkLayout(r, same(r.meter, R(84, 10, 6, 14)) && same(r.stereo, R(68, 10, 14, 14)) && same(r.pan, R(52, 10, 14, 14)) &&
                       same(r.volume, R(36, 10, 14, 14)) && same(r.a, NSZeroRect) && same(r.chooser, NSZeroRect),
                @"line layout: 70 pt: meter and three 14 pt knobs, right-aligned");
    // 33.5 pt (a row with FL's type icon): no room for the meter, three 9.5 pt knobs.
    r = FLMHeaderLineLayout(R(27, 10, 33.5, 14), YES);
    checkLayout(r, same(r.meter, NSZeroRect) && same(r.stereo, R(51, 12.25, 9.5, 9.5)) && same(r.pan, R(39.5, 12.25, 9.5, 9.5)) &&
                       same(r.volume, R(28, 12.25, 9.5, 9.5)),
                @"line layout: 33.5 pt: no meter, three 9.5 pt knobs centred in the line");
    // 31 pt: three 9 pt knobs; narrower, smaller knobs down to 7 pt, then volume and pan only, down to 7 pt.
    r = FLMHeaderLineLayout(R(0, 0, 31, 14), NO);
    checkLayout(r, same(r.volume, R(0, 2.5, 9, 9)), @"line layout: 31 pt: three 9 pt knobs");
    r = FLMHeaderLineLayout(R(0, 0, 30, 14), YES);
    checkLayout(r, same(r.meter, NSZeroRect) && same(r.stereo, R(21.5, 2.75, 8.5, 8.5)) && same(r.pan, R(11, 2.75, 8.5, 8.5)) &&
                       same(r.volume, R(0.5, 2.75, 8.5, 8.5)),
                @"line layout: 30 pt: three 8.5 pt knobs, no meter");
    r = FLMHeaderLineLayout(R(10, 0, 25, 14), NO);
    checkLayout(r, same(r.stereo, R(28, 3.5, 7, 7)) && same(r.volume, R(10, 3.5, 7, 7)), @"line layout: 25 pt: three 7 pt knobs");
    r = FLMHeaderLineLayout(R(10, 0, 24, 14), YES);
    checkLayout(r, same(r.stereo, NSZeroRect) && same(r.meter, NSZeroRect) && same(r.pan, R(23, 1.5, 11, 11)) &&
                       same(r.volume, R(10, 1.5, 11, 11)),
                @"line layout: 24 pt: the stereo knob goes, volume and pan 11 pt");
    r = FLMHeaderLineLayout(R(0, 0, 16, 14), NO);
    checkLayout(r, same(r.pan, R(9, 3.5, 7, 7)) && same(r.volume, R(0, 3.5, 7, 7)) && same(r.stereo, NSZeroRect),
                @"line layout: 16 pt: volume and pan 7 pt");
    r = FLMHeaderLineLayout(R(0, 0, 15, 14), NO);
    checkLayout(r, memcmp(&r, &zero, sizeof r) == 0, @"line layout: 15 pt: nothing (two 7 pt knobs need 16)");
    // A line lower than the knobs would be: knobs as high as the line, under 7 pt nothing.
    r = FLMHeaderLineLayout(R(0, 0, 70, 10), NO);
    checkLayout(r, same(r.stereo, R(60, 0, 10, 10)), @"line layout: a 10 pt line: 10 pt knobs");
    r = FLMHeaderLineLayout(R(0, 0, 70, 7), NO);
    checkLayout(r, same(r.stereo, R(63, 0, 7, 7)), @"line layout: a 7 pt line: 7 pt knobs");
    r = FLMHeaderLineLayout(R(0, 0, 70, 6.5), NO);
    checkLayout(r, memcmp(&r, &zero, sizeof r) == 0, @"line layout: a 6.5 pt line: nothing");
    r = FLMHeaderLineLayout(NSZeroRect, YES);
    checkLayout(r, memcmp(&r, &zero, sizeof r) == 0, @"line layout: no line: nothing");
}

static void test_header_layout_small(void) {
    FLMHeaderRects zero = {NSZeroRect, NSZeroRect, NSZeroRect, NSZeroRect, NSZeroRect, NSZeroRect};
    FLMHeaderRects r = FLMHeaderLayout(R(0, 100, 90, 40), 12, YES, YES, YES);
    checkLayout(r, memcmp(&r, &zero, sizeof r) == 0, @"header layout: 78 pt inside the strip: nothing drawn");
    r = FLMHeaderLayout(R(0, 100, 92, 40), 12, YES, YES, YES);
    checkLayout(r, !same(r.volume, NSZeroRect), @"header layout: 80 pt inside the strip: drawn");
    r = FLMHeaderLayout(R(0, 100, 200, 17), 12, YES, YES, YES);
    checkLayout(r, memcmp(&r, &zero, sizeof r) == 0, @"header layout: 17 pt high: nothing drawn");
    r = FLMHeaderLayout(R(0, 100, 200, 18), 12, YES, NO, YES);
    checkLayout(r, same(r.volume, R(112, 102, 14, 14)), @"header layout: 18 pt high: drawn");
    r = FLMHeaderLayout(R(0, 100, 200, 0), 12, YES, YES, YES);
    checkLayout(r, memcmp(&r, &zero, sizeof r) == 0, @"header layout: a collapsed track (height 0): nothing drawn");
}

static void test_header_hit(void) {
    FLMHeaderRects r = FLMHeaderLayout(kHeader, 12, YES, NO, YES);
    check(FLMHeaderHit(r, NSMakePoint(115, 130)) == FLMPartVolume && FLMHeaderHit(r, NSMakePoint(130, 130)) == FLMPartPan &&
              FLMHeaderHit(r, NSMakePoint(150, 130)) == FLMPartStereo && FLMHeaderHit(r, NSMakePoint(170, 130)) == FLMPartAuto &&
              FLMHeaderHit(r, NSMakePoint(180, 130)) == FLMPartMeter,
          @"header hit: each control answers its part");
    check(FLMHeaderHit(r, NSMakePoint(100, 130)) == FLMPartNone && FLMHeaderHit(r, NSMakePoint(115, 110)) == FLMPartNone &&
              FLMHeaderHit(r, NSMakePoint(127, 130)) == FLMPartNone,
          @"header hit: beside, below and between the controls: none");
    r = FLMHeaderLayout(kHeader, 12, YES, YES, YES);
    check(FLMHeaderHit(r, NSMakePoint(150, 110)) == FLMPartChooser, @"header hit: the chooser's band answers the chooser");
}

static void test_knob(void) {
    check(near(FLMKnobDrag(0.5, 20, NO), 0.6, 1e-9) && near(FLMKnobDrag(0.5, 20, YES), 0.51, 1e-9) &&
              FLMKnobDrag(0.95, 100, NO) == 1 && FLMKnobDrag(0.1, -100, NO) == 0,
          @"knob: 200 pt the whole range, 2000 pt with fine, clamped 0…1");
    check(near(FLMKnobAngle(0), 225 * M_PI / 180, 1e-9) && near(FLMKnobAngle(1), -45 * M_PI / 180, 1e-9) &&
              near(FLMKnobAngle(0.5), M_PI / 2, 1e-9),
          @"knob: 0 at 225°, 1 at -45°, the middle straight up");
    check(FLMKnobDefault(FLMPartVolume) == 0.8 && FLMKnobDefault(FLMPartPan) == 0.5 && FLMKnobDefault(FLMPartStereo) == 0.5,
          @"knob: defaults volume 0.8, pan and stereo 0.5");
}

static void test_meter(void) {
    check(near(FLMMeterHeight(1.0f, 14), 11.9, 0.01) && FLMMeterHeight(2.0f, 14) == 14 && FLMMeterHeight(0, 14) == 0 &&
              near(FLMMeterHeight(0.1f, 14), 1.19, 0.01),
          [NSString stringWithFormat:@"meter: FL's linear level, 0 dB 11.9 of 14 (got %.3f), +6 dB full, -20 dB 1.19 (got %.3f), silence 0",
                                     FLMMeterHeight(1.0f, 14), FLMMeterHeight(0.1f, 14)]);
    check(FLMMeterHeight(0.001f, 14) < 0.15 && FLMMeterHeight(-0.5f, 14) == 0 && FLMMeterHeight(NAN, 14) == 0 && FLMMeterHeight(INFINITY, 14) == 0,
          @"meter: -60 dB under 0.15 of 14, a negative, NaN or infinite peak: 0");
}

// The rows' hit test: three rows (full, 16 pt high, showing automation), then the knobs on a row's lower line
// (FLMHeaderLineLayout).
static void test_header_rows(void) {
    NSRect full = R(0, 80, 240, 40), low = R(0, 64, 240, 16), autoRow = R(0, 24, 240, 40);
    FLMHeaderView *view = [FLMHeaderView new];
    view.automation = view.meters = YES;
    NSMutableArray *rows = [NSMutableArray array];
    for (NSArray *spec in @[@[@2, [NSValue valueWithRect:full], @NO], @[@3, [NSValue valueWithRect:low], @NO], @[@4, [NSValue valueWithRect:autoRow], @YES]]) {
        FLMHeaderRow *row = [FLMHeaderRow new];
        row.track = [spec[0] intValue];
        row.mixer = row.track - 1;
        row.header = [spec[1] rectValue];
        row.strip = 12;
        row.autoOn = [spec[2] boolValue];
        [rows addObject:row];
    }
    view.rows = rows;
    FLMHeaderRects f = FLMHeaderLayout(full, 12, YES, NO, NO), shown = FLMHeaderLayout(autoRow, 12, YES, YES, NO);
    FLMHeaderPart part = -1, gap = -1, chooser = -1;
    FLMHeaderRow *atVolume = [view rowAt:NSMakePoint(NSMidX(f.volume), NSMidY(f.volume)) part:&part];
    FLMHeaderRow *atGap = [view rowAt:NSMakePoint(20, 100) part:&gap];
    FLMHeaderRow *atLow = [view rowAt:NSMakePoint(NSMidX(f.volume), NSMaxY(low) - 9) part:NULL];
    FLMHeaderRow *atChooser = [view rowAt:NSMakePoint(NSMidX(shown.chooser), NSMidY(shown.chooser)) part:&chooser];
    check(atVolume.track == 2 && part == FLMPartVolume, @"header rows: track 2 and its volume knob at the knob's centre");
    check(atGap.track == 2 && gap == FLMPartNone, @"header rows: track 2 and no part beside its controls");
    check(atVolume && !atLow, @"header rows: nothing in the 16 pt row's knob place (nothing drawn there)");
    check(atChooser.track == 4 && chooser == FLMPartChooser, @"header rows: the row that shows automation has its chooser in the second band");
    view.automation = NO;  // no automation: the knobs on the lower line
    NSRect line = R(27, 83, 56, 14);
    FLMHeaderRects lower = FLMHeaderLineLayout(line, NO);
    FLMHeaderRow *row = [FLMHeaderRow new];
    row.track = 5;
    row.header = full;
    row.line = line;
    view.rows = @[row];
    FLMHeaderPart onLine = -1, onName = -1;
    FLMHeaderRow *a = [view rowAt:NSMakePoint(NSMidX(lower.volume), NSMidY(lower.volume)) part:&onLine];
    FLMHeaderRow *b = [view rowAt:NSMakePoint(NSMidX(lower.volume), NSMaxY(full) - 6) part:&onName];
    check(a.track == 5 && onLine == FLMPartVolume && b.track == 5 && onName == FLMPartNone && NSMaxY(lower.volume) <= NSMidY(full),
          @"header rows: the volume knob sits on the lower line; the name line above holds no control");
    view.knobs = NO;
    check(![view rowAt:NSMakePoint(NSMidX(lower.volume), NSMidY(lower.volume)) part:NULL], @"header rows: Track knobs off: no row takes a press");
}

static void test_overlay_state_valid(void) {
    FLMWatchMark base = {.travels = 1, .resets = 2, .arrangement = 0x10, .entries = 5, .onlyReset = NO}, now = base;
    check(FLMOverlayStateValid(base, now), @"overlay state: nothing changed: kept");
    now.travels = 2;
    check(FLMOverlayStateValid(base, now), @"overlay state: after an undo or redo: kept (read again)");
    now = base;
    now.resets = 3;
    check(!FLMOverlayStateValid(base, now), @"overlay state: FL reset its history (a project opened): dropped");
    now = base;
    now.arrangement = 0x20;
    check(!FLMOverlayStateValid(base, now), @"overlay state: another arrangement: dropped");
    now = base;
    now.onlyReset = YES;
    now.entries = 1;
    check(FLMOverlayStateValid(base, now), @"overlay state: FL's history at its reset entry, same resets: kept (a project just opened may be shown)");
}

int main(void) {
    @autoreleasepool {
        test_header_layout_full();
        test_header_line_layout();
        test_header_layout_lower_line();
        test_header_layout_chooser();
        test_header_layout_small();
        test_header_hit();
        test_knob();
        test_meter();
        test_header_rows();
        test_overlay_state_valid();
    }
    return failures;
}
