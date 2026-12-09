// Pure native tests of the chain panel's layout and mouse (chain_layout.h, chain_view.h): no FL, no fake FL, no MIDI.
// Linked against the platform and Sync's test build, run from the repo root (tests/native/run.sh). Prints PASS/FAIL
// lines; exit status = number of failures.
#import <Foundation/Foundation.h>
#import "chain_layout.h"
#import "chain_view.h"
#import "fl_paint.h"

static int failures;

static void check(BOOL ok, NSString *what) {
    printf("%s %s\n", ok ? "PASS" : "FAIL", what.UTF8String);
    if (!ok) failures++;
}

static NSPoint centre(FLMChainView *v, NSString *part) {
    NSRect f = [v part:part].frame;
    return NSMakePoint(NSMidX(f), NSMidY(f));
}

static void click(FLMChainView *v, NSString *part, int button, uint32_t shift) {
    [v mouse:FLMMouseDown button:button shift:shift at:centre(v, part)];
    [v mouse:FLMMouseUp button:button shift:shift at:centre(v, part)];
}

// What the view asked of FL but FL's capture (checked on its own).
static NSArray<NSString *> *acts(NSArray<NSString *> *got) {
    return [got filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"NOT SELF BEGINSWITH 'capture'"]];
}

static NSString *actionName(FLMChainAction a) {
    return @[@"open", @"pick", @"menu", @"picker", @"more", @"rename", @"context", @"solo", @"lock", @"knobmenu", @"ledmenu"][(NSUInteger)a];
}

// A view recording what it asks of FL: "<what> <mixer> <slot>[ …]".
static FLMChainView *recorder(NSMutableArray<NSString *> *got) {
    FLMChainView *v = [FLMChainView new];
    v.screenPoint = ^NSPoint(NSPoint p) { return NSMakePoint(1000 + p.x, 1000 - p.y); };
    v.onAction = ^(FLMChainAction a, int mixer, int slot, NSPoint at) { [got addObject:[NSString stringWithFormat:@"%@ %d %d", actionName(a), mixer, slot]]; };
    v.onToggle = ^(int mixer, int slot, BOOL enable) { [got addObject:[NSString stringWithFormat:@"toggle %d %d %d", mixer, slot, enable]]; };
    v.onMove = ^(int mixer, int from, int to) { [got addObject:[NSString stringWithFormat:@"move %d %d %d", mixer, from, to]]; };
    v.onSwap = ^int(int mixer, int slot, int with) {
        [got addObject:[NSString stringWithFormat:@"swap %d %d %d", mixer, slot, with]];
        return with < 0 ? 0 : with;  // as if FL wrapped and moved it
    };
    v.onCapture = ^(BOOL on) { [got addObject:on ? @"capture on" : @"capture off"]; };
    v.onPlus = ^(int mixer, int button, BOOL shift, NSPoint at) { [got addObject:[NSString stringWithFormat:@"plus %d %d %d", mixer, button, shift]]; };
    v.onButton = ^(NSString *command) { [got addObject:[@"button " stringByAppendingString:command]]; };
    v.onHint = ^(NSString *text) { [got addObject:[@"hint " stringByAppendingString:text]]; };
    v.onMix = ^(int mixer, int slot, FLMMixPhase phase, double value) {
        [got addObject:[NSString stringWithFormat:@"mix %d %d %d %.4f", mixer, slot, phase, value]];
    };
    return v;
}

static NSDictionary *strip(int mixer, int n, NSDictionary<NSNumber *, NSString *> *loaded) {
    NSMutableArray *slots = [NSMutableArray array], *mix = [NSMutableArray array];
    for (int k = 0; k < n; k++) {
        NSString *name = loaded[@(k)];
        [slots addObject:name ? @{@"name": name, @"on": @YES} : NSNull.null];
        [mix addObject:@0.5];
    }
    return @{@"i": @(mixer), @"name": @"KICK", @"slots": slots, @"mix": mix};
}

static void test_layout(void) {
    NSDictionary *master = @{@"i": @0, @"name": @"Master", @"db": @-3.5, @"slots": @[@{@"name": @"Maximus", @"on": @NO}, NSNull.null]};
    FLMChainInfo info;
    for (NSNumber *height in @[@150, @180, @250, @400, @700])
        for (NSNumber *n in @[@3, @10, @25]) {
            FLMChainState s = FLMChainStateNone(NSMakeSize(156, height.doubleValue));
            NSArray<FLMChainPart *> *parts = FLMChainLayout(strip(5, n.intValue, @{@1: @"Fruity Limiter"}), master, nil, s, &info);
            NSRect box = NSZeroRect, bar = NSZeroRect;
            BOOL inside = YES, whole = YES, overlap = NO;
            int rows = 0;
            NSMutableArray<FLMChainPart *> *slotRows = [NSMutableArray array];
            for (FLMChainPart *p in parts) {
                if ([p.identifier isEqual:@"box"]) box = p.frame;
                if ([p.identifier isEqual:@"master"]) bar = p.frame;
                inside = inside && NSMinX(p.frame) >= 0 && NSMaxX(p.frame) <= 156.01 && NSMinY(p.frame) >= 0 && NSMaxY(p.frame) <= height.doubleValue + 0.01;
                if (p.kind == FLMChainRow && ![p.identifier hasPrefix:@"master_"]) [slotRows addObject:p];
            }
            for (FLMChainPart *p in slotRows) {
                rows++;
                whole = whole && NSMinY(p.frame) >= NSMinY(box) && NSMaxY(p.frame) <= NSMaxY(box);
                for (FLMChainPart *q in slotRows) overlap = overlap || (p != q && NSIntersectsRect(p.frame, q.frame));
            }
            BOOL mark = NO;
            for (FLMChainPart *p in parts) mark = mark || p.kind == FLMChainScrollMark;
            check(rows == info.shown && rows >= 1 && whole && !overlap && inside && NSMinY(bar) >= NSMaxY(box) && mark == (rows < n.intValue) &&
                      info.maxFirst == n.intValue - rows,
                  [NSString stringWithFormat:@"layout %@ pt, %@ slots: %d whole rows in the box, none overlapping, every part inside, Master under them, a mark when rows are hidden",
                                             height, n, rows]);
        }
    for (NSNumber *n in @[@1, @10, @25]) {  // at the height FL is asked for, every row shows
        FLMChainLayout(strip(5, n.intValue, @{}), master, nil, FLMChainStateNone(NSMakeSize(156, 2000)), &info);
        FLMChainLayout(strip(5, n.intValue, @{}), master, nil, FLMChainStateNone(NSMakeSize(156, info.preferredHeight)), &info);
        check(info.shown == n.intValue && info.maxFirst == 0, [NSString stringWithFormat:@"layout: at its preferred height all %@ rows show", n]);
    }
    FLMChainState s = FLMChainStateNone(NSMakeSize(156, 700));
    NSArray<FLMChainPart *> *parts = FLMChainLayout(strip(5, 10, @{@1: @"Fruity Limiter"}), master, nil, s, NULL);
    NSRect sync = NSZeroRect, header = NSZeroRect, clock = NSZeroRect;
    for (FLMChainPart *p in parts) {
        if ([p.identifier isEqual:@"ableton_mode"]) sync = p.frame;
        if ([p.identifier isEqual:@"header"]) header = p.frame;
        if ([p.identifier isEqual:@"clock"]) clock = p.frame;
    }
    check(NSHeight(header) == 20 && NSMinY(sync) - NSMinY(header) == NSMaxY(header) - NSMaxY(sync) &&
              NSMinY(clock) - NSMinY(header) == NSMaxY(header) - NSMaxY(clock),
          @"layout: a 20 pt header, Sync and the clock with equal margins above and below");
    // FLMChainInsertAt: Master's compact list shows slots 2, 5 and 9.
    NSMutableArray *ms = [NSMutableArray arrayWithArray:@[NSNull.null, NSNull.null, @{@"name": @"A", @"on": @YES}, NSNull.null, NSNull.null,
                                                         @{@"name": @"B", @"on": @YES}, NSNull.null, NSNull.null, NSNull.null, @{@"name": @"C", @"on": @YES}]];
    parts = FLMChainLayout(strip(5, 10, @{}), @{@"i": @0, @"name": @"Master", @"slots": ms}, nil, s, NULL);
    NSRect r5 = NSZeroRect, r9 = NSZeroRect, r0 = NSZeroRect;
    for (FLMChainPart *p in parts) {
        if ([p.identifier isEqual:@"master_slot5"]) r5 = p.frame;
        if ([p.identifier isEqual:@"master_slot9"]) r9 = p.frame;
        if ([p.identifier isEqual:@"slot0"]) r0 = p.frame;
    }
    check(FLMChainInsertAt(parts, 0, NSMidY(r5) - 2) == 5 && FLMChainInsertAt(parts, 0, NSMidY(r5) + 2) == 9 &&
              FLMChainInsertAt(parts, 0, NSMaxY(r9) + 3) == 10 && FLMChainInsertAt(parts, 5, NSMidY(r0) + 2) == 1 &&
              FLMChainInsertAt(parts, 5, NSMidY(r0) - 2) == 0 && FLMChainInsertAt(parts, 5, 2) == -1,
          @"insert place: a row's upper half before it, its lower half before the next shown row, under the last one after it, the header nowhere");
}

static void test_presses(void) {
    NSMutableArray<NSString *> *got = [NSMutableArray array];
    FLMChainView *v = recorder(got);
    v.size = NSMakeSize(156, 700);
    [v showTrack:strip(5, 4, @{@1: @"Fruity Limiter", @2: @"Reverb"}) master:@{@"i": @0, @"name": @"Master", @"slots": @[@{@"name": @"Maximus", @"on": @NO}]} message:nil];
    click(v, @"menu0", 0, 0);
    click(v, @"menu0", 1, 0);
    click(v, @"menu0", 2, 0);
    click(v, @"slot0", 0, 0);
    click(v, @"slot0", 1, 0);
    click(v, @"slot0", 2, 0);
    check([got isEqual:@[@"menu 5 0", @"picker 5 0", @"more 5 0", @"pick 5 0", @"context 5 0", @"more 5 0"]],
          [NSString stringWithFormat:@"presses: the arrow (left, right, middle) and an empty row as FL's (%@)", [got componentsJoinedByString:@", "]]);
    [got removeAllObjects];
    [v mouse:FLMMouseDown button:0 shift:0 at:centre(v, @"slot1")];
    BOOL none = [got isEqual:@[@"capture on"]] && v.capturing;
    [v mouse:FLMMouseUp button:0 shift:0 at:centre(v, @"slot1")];
    click(v, @"slot1", 0, FLMShiftShift);
    click(v, @"slot1", 2, 0);
    click(v, @"slot1", 1, 0);
    [v mouse:FLMMouseDown button:0 shift:0 at:centre(v, @"slot1")];  // Shift pressed only before the release: FL renames
    [v mouse:FLMMouseUp button:0 shift:FLMShiftShift at:centre(v, @"slot1")];
    NSArray *want = @[@"capture on", @"open 5 1", @"capture off", @"capture on", @"rename 5 1", @"capture off", @"capture on", @"rename 5 1",
                      @"capture off", @"context 5 1", @"capture on", @"rename 5 1", @"capture off"];
    check(none && [got isEqual:want] && !v.capturing,
          [NSString stringWithFormat:@"presses: a loaded row holds FL's capture until the release, opens there; Shift or middle at the release renames, right is the context (%@)",
                                     [got componentsJoinedByString:@", "]]);
    [got removeAllObjects];
    [v mouse:FLMMouseDown button:0 shift:0 at:centre(v, @"slot1")];
    [v mouse:FLMMouseMove button:0 shift:0 at:NSMakePoint(centre(v, @"slot1").x + 2, centre(v, @"slot1").y + 2)];
    [v mouse:FLMMouseUp button:0 shift:0 at:centre(v, @"slot3")];
    check([got isEqual:@[@"capture on", @"capture off"]], @"presses: a loaded row let go on another row without a drag: nothing");
    [got removeAllObjects];
    [v mouse:FLMMouseDown button:0 shift:0 at:centre(v, @"slot1")];
    [v cancel];  // Esc (the view's key monitor calls it) or a project opened
    [v mouse:FLMMouseUp button:0 shift:0 at:centre(v, @"slot1")];
    check([got isEqual:@[@"capture on", @"capture off"]] && !v.capturing, @"presses: Esc during a hold lets FL's capture go at once; the release does nothing");
    [got removeAllObjects];
    [v mouse:FLMMouseDown button:0 shift:0 at:centre(v, @"slot1")];
    [v themeChanged];  // laid out again while held
    v.size = NSMakeSize(156, 690);
    [v mouse:FLMMouseUp button:0 shift:0 at:centre(v, @"slot1")];
    check([got containsObject:@"open 5 1"], @"presses: a row held over a new layout (theme, size) still opens at its release");
    [got removeAllObjects];
    click(v, @"dot0", 0, 0);
    click(v, @"dot1", 0, FLMShiftCommand);
    click(v, @"dot1", 0, FLMShiftShift);
    click(v, @"dot2", 1, 0);
    click(v, @"mix1", 1, 0);
    click(v, @"plus", 1, FLMShiftShift);
    click(v, @"chain_panel", 0, 0);
    check([got isEqual:@[@"toggle 5 0 0", @"solo 5 1", @"lock 5 1", @"ledmenu 5 2", @"knobmenu 5 1", @"plus 5 1 1", @"button chain_panel"]],
          [NSString stringWithFormat:@"presses: the LED switches an empty slot too, Command solos, Shift locks; right clicks give FL's menus (%@)",
                                     [got componentsJoinedByString:@", "]]);
    // An empty slot's switch and lock as FL holds them (read per slot): off shows off, and its click switches it on.
    NSMutableDictionary *t = [strip(5, 4, @{@1: @"Fruity Limiter"}) mutableCopy];
    t[@"on"] = @[@NO, @YES, @YES, @YES];
    t[@"locked"] = @[@YES, @NO, @NO, @NO];
    [v showTrack:t master:nil message:nil];
    [got removeAllObjects];
    BOOL shown = ![v part:@"dot0"].led.boolValue && [v part:@"dot0"].locked && [v part:@"dot1"].led.boolValue;
    click(v, @"dot0", 0, 0);
    check(shown && [acts(got) isEqual:@[@"toggle 5 0 1"]] && [v part:@"dot0"].led.boolValue, [NSString stringWithFormat:@"presses: an empty slot switched off shows off and locked, a click switches it on (%@)",
                                                                                [got componentsJoinedByString:@", "]]);
}

static void test_knob(void) {
    NSMutableArray<NSString *> *got = [NSMutableArray array];
    FLMChainView *v = recorder(got);
    v.size = NSMakeSize(156, 700);
    [v showTrack:strip(5, 3, @{@1: @"Fruity Limiter"}) master:nil message:nil];
    NSPoint knob = centre(v, @"mix1");
    [v mouse:FLMMouseDown button:0 shift:0 at:knob];
    [v mouse:FLMMouseMove button:0 shift:0 at:NSMakePoint(knob.x, knob.y - 10)];
    [v mouse:FLMMouseMove button:0 shift:0 at:NSMakePoint(knob.x, knob.y - 20)];
    [v mouse:FLMMouseUp button:0 shift:0 at:NSMakePoint(knob.x, knob.y - 20)];
    check([got isEqual:@[@"capture on", @"mix 5 1 0 0.5000", @"mix 5 1 1 0.5500", @"mix 5 1 1 0.6000", @"mix 5 1 2 0.6000", @"capture off"]],
          [NSString stringWithFormat:@"knob: a drag 20 pt up is one gesture to 60%%, FL's capture held through it (%@)", [got componentsJoinedByString:@", "]]);
    [got removeAllObjects];
    knob = centre(v, @"mix1");
    [v mouse:FLMMouseDown button:0 shift:FLMShiftShift at:knob];
    [v mouse:FLMMouseMove button:0 shift:FLMShiftShift at:NSMakePoint(knob.x, knob.y - 20)];
    [v mouse:FLMMouseUp button:0 shift:FLMShiftShift at:NSMakePoint(knob.x, knob.y - 20)];
    check(acts(got).count == 3 && [acts(got)[1] isEqual:@"mix 5 1 1 0.5100"], [NSString stringWithFormat:@"knob: Shift drags fine, from FL's value (%@)", [got componentsJoinedByString:@", "]]);
    [got removeAllObjects];
    [v mouse:FLMMouseDown button:2 shift:0 at:centre(v, @"mix1")];
    [v mouse:FLMMouseUp button:2 shift:0 at:centre(v, @"mix1")];
    check(acts(got).count == 3 && [acts(got)[1] isEqual:@"mix 5 1 1 1.0000"] && [acts(got)[2] isEqual:@"mix 5 1 2 1.0000"], @"knob: a middle click sets 100% at the release");
    [got removeAllObjects];
    [v showTrack:strip(5, 3, @{@1: @"Fruity Limiter"}) master:nil message:nil];  // mix back at 0.5
    [v mouse:FLMMouseWheel button:120 shift:0 at:centre(v, @"mix1")];
    check([got isEqual:@[@"mix 5 1 0 0.5000", @"mix 5 1 1 0.5625", @"mix 5 1 2 0.5625"]],
          [NSString stringWithFormat:@"knob: a wheel notch up is one gesture of FL's step (%@)", [got componentsJoinedByString:@", "]]);
    [got removeAllObjects];
    [v showTrack:strip(5, 3, @{@1: @"Fruity Limiter"}) master:nil message:nil];
    [v mouse:FLMMouseWheel button:60 shift:0 at:centre(v, @"mix1")];
    BOOL half = got.count == 0;
    [v mouse:FLMMouseWheel button:60 shift:0 at:centre(v, @"mix1")];
    BOOL one = got.count == 3 && [got[1] isEqual:@"mix 5 1 1 0.5625"];
    [v mouse:FLMMouseWheel button:-60 shift:0 at:centre(v, @"mix1")];  // the other way: what was summed is dropped
    [v mouse:FLMMouseWheel button:-60 shift:0 at:centre(v, @"mix1")];
    check(half && one && got.count == 6 && [got[4] isEqual:@"mix 5 1 1 0.5000"],
          [NSString stringWithFormat:@"knob: a smooth wheel's half notches add up to a step, each way (%@)", [got componentsJoinedByString:@", "]]);
    [got removeAllObjects];
    knob = centre(v, @"mix1");
    [v mouse:FLMMouseDown button:0 shift:0 at:knob];
    [v mouse:FLMMouseMove button:0 shift:0 at:NSMakePoint(knob.x, knob.y - 10)];
    [v themeChanged];  // laid out again while held: the knob keeps the value it was dragged to
    double shownValue = [v part:@"mix1"].knob.doubleValue;
    [v mouse:FLMMouseMove button:0 shift:0 at:NSMakePoint(knob.x, knob.y - 20)];
    [v mouse:FLMMouseUp button:0 shift:0 at:NSMakePoint(knob.x, knob.y - 20)];
    check(fabs(shownValue - 0.55) < 1e-9 && [got containsObject:@"mix 5 1 2 0.6000"] && [got.lastObject isEqual:@"capture off"],
          [NSString stringWithFormat:@"knob: held over a new layout it shows the value dragged to, and goes on (%@)", [got componentsJoinedByString:@", "]]);
}

static void test_drag_and_wheel(void) {
    NSMutableArray<NSString *> *got = [NSMutableArray array];
    FLMChainView *v = recorder(got);
    v.size = NSMakeSize(156, 700);
    [v showTrack:strip(5, 6, @{@0: @"A", @1: @"B", @2: @"C"}) master:nil message:nil];
    NSPoint a = centre(v, @"slot0");
    NSRect r2 = [v part:@"slot2"].frame;
    [v mouse:FLMMouseDown button:0 shift:0 at:a];
    [v mouse:FLMMouseMove button:0 shift:0 at:NSMakePoint(a.x, a.y + 6)];
    [v mouse:FLMMouseMove button:0 shift:0 at:NSMakePoint(a.x, NSMidY(r2) + 3)];
    BOOL line = [v part:@"drop_line"] != nil;
    [v mouse:FLMMouseUp button:0 shift:0 at:NSMakePoint(a.x, NSMidY(r2) + 3)];
    check(line && ![v part:@"drop_line"] && [got isEqual:@[@"capture on", @"move 5 0 3", @"capture off"]] && !v.capturing,
          [NSString stringWithFormat:@"drag: slot 0 held past 4 pt shows FL's line, let go under slot 2's middle: moved before slot 3 (%@)", [got componentsJoinedByString:@", "]]);
    [got removeAllObjects];
    [v mouse:FLMMouseDown button:0 shift:0 at:centre(v, @"slot1")];
    [v mouse:FLMMouseMove button:0 shift:0 at:NSMakePoint(a.x, centre(v, @"slot1").y + 6)];
    [v mouse:FLMMouseUp button:0 shift:0 at:NSMakePoint(a.x, centre(v, @"slot1").y + 6)];
    check([got isEqual:@[@"capture on", @"capture off"]], @"drag: let go on its own place: nothing");
    [got removeAllObjects];
    [v mouse:FLMMouseDown button:0 shift:0 at:a];
    [v mouse:FLMMouseMove button:0 shift:0 at:NSMakePoint(a.x, NSMidY(r2) + 3)];
    [v mouse:FLMMouseMove button:0 shift:0 at:NSMakePoint(-12, NSMidY(r2) + 3)];  // off the panel's left side
    BOOL gone = ![v part:@"drop_line"];
    [v mouse:FLMMouseUp button:0 shift:0 at:NSMakePoint(-12, NSMidY(r2) + 3)];
    check(gone && [got isEqual:@[@"capture on", @"capture off"]], @"drag: off the panel's side the line goes and a release there moves nothing");
    [got removeAllObjects];
    [v mouse:FLMMouseDown button:2 shift:0 at:a];  // the middle button: FL renames at the release, it never drags
    [v mouse:FLMMouseMove button:0 shift:0 at:NSMakePoint(a.x, NSMidY(r2) + 3)];
    BOOL noLine = ![v part:@"drop_line"];
    [v mouse:FLMMouseUp button:2 shift:0 at:NSMakePoint(a.x, NSMidY(r2) + 3)];
    check(noLine && [got isEqual:@[@"capture on", @"capture off"]], @"drag: a middle press doesn't drag a row");
    [got removeAllObjects];
    [v mouse:FLMMouseWheel button:120 shift:FLMShiftShift at:centre(v, @"slot1")];
    [v mouse:FLMMouseWheel button:-120 shift:FLMShiftShift at:centre(v, @"slot2")];
    [v mouse:FLMMouseWheel button:-120 shift:FLMShiftShift at:centre(v, @"slot4")];  // an empty row: FL swaps it too
    [v mouse:FLMMouseWheel button:120 shift:FLMShiftShift at:centre(v, @"slot0")];   // the top one up: FL wraps
    check([got isEqual:@[@"swap 5 1 0", @"swap 5 2 3", @"swap 5 4 5", @"swap 5 0 -1"]],
          [NSString stringWithFormat:@"wheel: Shift swaps a slot with the one above or below, empty ones too, wrapping at the ends (%@)", [got componentsJoinedByString:@", "]]);
    [got removeAllObjects];
    v.size = NSMakeSize(156, 150);
    [v mouse:FLMMouseWheel button:-120 shift:0 at:centre(v, @"slot0")];
    BOOL scrolled = got.count == 0 && [v part:@"slot1"] && ![v part:@"slot0"];
    [v mouse:FLMMouseWheel button:40 shift:0 at:centre(v, @"slot1")];
    [v mouse:FLMMouseWheel button:40 shift:0 at:centre(v, @"slot1")];
    BOOL notYet = [v part:@"slot1"] && ![v part:@"slot0"];
    [v mouse:FLMMouseWheel button:40 shift:0 at:centre(v, @"slot1")];
    check(scrolled && notYet && [v part:@"slot0"], @"wheel: a plain notch scrolls a short list by a row, smaller deltas once they add up to one; nothing moves");
    [got removeAllObjects];
    [v mouse:FLMMouseWheel button:-120 shift:FLMShiftShift at:centre(v, @"slot0")];  // its plug-in goes below the rows in sight
    check([got isEqual:@[@"swap 5 0 1"]] && [v part:@"slot1"], @"wheel: the row a swap moved a plug-in to is scrolled into sight");
}

// Master's compact list shows slots 2, 5 and 9: a row dropped before its own slot or the next row shown stays; Shift +
// wheel swaps with the next row shown, wrapping.
static void test_master_list(void) {
    NSMutableArray<NSString *> *got = [NSMutableArray array];
    FLMChainView *v = recorder(got);
    v.size = NSMakeSize(156, 700);
    NSMutableArray *ms = [NSMutableArray array];
    for (int k = 0; k < 10; k++) [ms addObject:k == 2 || k == 5 || k == 9 ? @{@"name": [NSString stringWithFormat:@"P%d", k], @"on": @YES} : NSNull.null];
    [v showTrack:strip(5, 3, @{}) master:@{@"i": @0, @"name": @"Master", @"slots": ms} message:nil];
    void (^drag)(NSString *, NSString *, CGFloat) = ^(NSString *from, NSString *onto, CGFloat dy) {
        NSPoint a = centre(v, from), b = centre(v, onto);
        [v mouse:FLMMouseDown button:0 shift:0 at:a];
        [v mouse:FLMMouseMove button:0 shift:0 at:NSMakePoint(a.x, b.y + dy)];
        [v mouse:FLMMouseUp button:0 shift:0 at:NSMakePoint(a.x, b.y + dy)];
    };
    drag(@"master_slot5", @"master_slot5", 6);  // its own lower half: before slot 9, the next row shown
    drag(@"master_slot5", @"master_slot9", -3);
    drag(@"master_slot5", @"master_slot9", 3);
    drag(@"master_slot5", @"master_slot2", -3);
    check([acts(got) isEqual:@[@"move 0 5 10", @"move 0 5 2"]],
          [NSString stringWithFormat:@"master: a row dropped on its own place or before the next row shown stays; past the next or above, it moves (%@)",
                                     [got componentsJoinedByString:@", "]]);
    [got removeAllObjects];
    [v mouse:FLMMouseWheel button:120 shift:FLMShiftShift at:centre(v, @"master_slot5")];
    [v mouse:FLMMouseWheel button:-120 shift:FLMShiftShift at:centre(v, @"master_slot9")];
    [v mouse:FLMMouseWheel button:120 shift:FLMShiftShift at:centre(v, @"master_slot2")];
    check([got isEqual:@[@"swap 0 5 2", @"swap 0 9 2", @"swap 0 2 9"]],
          [NSString stringWithFormat:@"master: Shift + wheel swaps with the next row shown, wrapping at the ends (%@)", [got componentsJoinedByString:@", "]]);
}

static void test_files(void) {
    NSMutableArray<NSString *> *got = [NSMutableArray array];
    FLMChainView *v = recorder(got);
    v.size = NSMakeSize(156, 700);
    [v showTrack:strip(5, 3, @{@1: @"B"}) master:@{@"i": @0, @"name": @"Master", @"slots": @[@{@"name": @"Maximus", @"on": @YES}]} message:nil];
    int mixer = -1, slot = -2;
    BOOL row = [v dropTarget:centre(v, @"mix1") mixer:&mixer slot:&slot] && mixer == 5 && slot == 1;
    BOOL plus = [v dropTarget:centre(v, @"plus") mixer:&mixer slot:&slot] && mixer == 5 && slot == -1;
    BOOL master = [v dropTarget:centre(v, @"master_plus") mixer:&mixer slot:&slot] && mixer == 0 && slot == -1;
    BOOL header = ![v dropTarget:centre(v, @"title") mixer:&mixer slot:&slot];
    BOOL lit = [v dragOver:centre(v, @"slot2")] && [v part:@"slot2"].fill != [v part:@"slot0"].fill;
    [v dragLeave];
    check(row && plus && master && header && lit && [v part:@"slot2"].fill == [v part:@"slot0"].fill,
          @"files: a row (its knob and LED too) takes a file into its slot, the + into the strip, not the header; the row under it lit, unlit after");
}

int main(void) {
    @autoreleasepool {
        test_layout();
        test_presses();
        test_knob();
        test_drag_and_wheel();
        test_master_list();
        test_files();
    }
    return failures;
}
