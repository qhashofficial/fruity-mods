// The chain panel's view (chain_view.h): its parts painted with FL's own drawing functions, and FL's mouse events for
// the panel's box turned into slot actions, knob gestures, row drags and scrolling.
#import "chain_view.h"
#import "fl_paint.h"
#import "overlay_layout.h"
#import "widgets.h"

// FL's text routine centres a font's line box, not its letters: a label goes into a box one line high, placed so the
// letters (cap top to baseline) are centred on the part. Of the font's size, measured in FL's frame buffer on its name
// font (26 px at 2x: caps from 6 px to 22.5 px below the top of a box 31 px high).
static const CGFloat kLine = 1.19, kCapTop = 0.23, kBaseline = 0.865;
static const CGFloat kLed = 10, kKnob = 19.5, kDragStart = 4, kEdge = 8;  // a row's drag begins after 4 pt; edges scroll it
static const double kWheelStep = 800.0 / 12800;  // a wheel notch on FL's slot mix knob: its own step, 800 of 12800

// ---- drawing on FL's bitmap (k: FL pixels per point) ----

static FLMPaintRect px(NSRect r, CGFloat k) {
    return (FLMPaintRect){(int)round(NSMinX(r) * k), (int)round(NSMinY(r) * k), (int)round(NSMaxX(r) * k), (int)round(NSMaxY(r) * k)};
}

// A triangle pointing right (or down) in r, one fill per pixel row (column).
static void triangle(void *dib, NSRect r, BOOL down, uint32_t ink, CGFloat k) {
    FLMPaintRect b = px(r, k);
    int w = b.r - b.l, h = b.b - b.t, n = down ? w : h, depth = down ? h : w;
    for (int i = 0; i < n; i++) {
        int reach = (int)round(depth * (1 - fabs(i + 0.5 - n / 2.0) / (n / 2.0)));
        if (reach <= 0) continue;
        FLMPaintFill(dib, down ? FLMPaintRectXYWH(b.l + i, b.t, 1, reach) : FLMPaintRectXYWH(b.l, b.t + i, reach, 1), ink);
    }
}

static void glyph(void *dib, FLMGlyph g, NSRect r, uint32_t ink, CGFloat k) {
    NSPoint c = NSMakePoint(NSMidX(r), NSMidY(r));
    if (g == FLMGlyphArrow) triangle(dib, NSMakeRect(c.x - 2, c.y - 4, 4, 8), NO, ink, k);  // FL's slot arrow: 4 x 8 pt
    else if (g == FLMGlyphArrowDown) triangle(dib, NSMakeRect(c.x - 4, c.y - 2, 8, 4), YES, ink, k);
    else if (g == FLMGlyphPlus) {  // FL's "+": 8 x 8 pt, 1 pt strokes
        FLMPaintFill(dib, px(NSMakeRect(round(c.x) - 4, round(c.y) - 0.5, 8, 1), k), ink);
        FLMPaintFill(dib, px(NSMakeRect(round(c.x) - 0.5, round(c.y) - 4, 1, 8), k), ink);
    } else if (g == FLMGlyphClock) {  // FL's latency clock: a ring and two hands
        CGFloat d = fmin(NSWidth(r), NSHeight(r)) - 4;
        FLMPaintDisc(dib, c.x * k, c.y * k, (d / 2 - 1.25) * k, d / 2 * k, ink);
        FLMPaintFill(dib, px(NSMakeRect(c.x - 0.6, c.y - d * 0.28, 1.2, d * 0.28), k), ink);
        FLMPaintFill(dib, px(NSMakeRect(c.x, c.y - 0.6, d * 0.22, 1.2), k), ink);
    }
}

// FL's slot LED (its mixer's mute switch, FLMPaintLed) in the LED column; without FL's glyph, a disc in FL's Mute
// color.
static void led(void *dib, void *box, NSRect column, BOOL on, BOOL locked, CGFloat k) {
    if (FLMPaintLed(dib, box, px(column, k), on, locked)) return;
    NSPoint c = NSMakePoint(NSMidX(column) * k, NSMidY(column) * k);
    uint32_t lit = FLMPaletteGet().led;
    FLMPaintDisc(dib, c.x, c.y, 0, kLed / 2 * k, 0xFF1E2225);
    FLMPaintDisc(dib, c.x, c.y, 0, (kLed / 2 - 1) * k, 0xFF000000 | (on ? lit : 0x30373B));
}

// FL's text routine draws one line: a message wraps by an average letter width measured on FL's name font (5.5 pt),
// so a line of wide letters can still end in FL's ellipsis.
static NSArray<NSString *> *wrapped(NSString *text, CGFloat width) {
    NSUInteger fit = MAX(4, (NSUInteger)(width / 5.5));
    NSMutableArray *lines = [NSMutableArray array];
    NSMutableString *line = [NSMutableString string];
    for (NSString *word in [text componentsSeparatedByString:@" "]) {
        if (line.length && line.length + 1 + word.length > fit) {
            [lines addObject:[line copy]];
            [line setString:@""];
        }
        if (line.length) [line appendString:@" "];
        [line appendString:word];
    }
    if (line.length) [lines addObject:line];
    return lines;
}

static void paintPart(FLMChainPart *part, void *dib, void *box, CGFloat k, void *font) {
    NSRect r = part.frame;
    if (part.fill) FLMPaintFill(dib, px(r, k), part.fill);
    if (part.edge) {  // FL's slot border: a half point on the top, bottom and left
        FLMPaintRect b = px(r, k);
        int line = MAX(1, (int)round(0.5 * k));
        FLMPaintFill(dib, (FLMPaintRect){b.l, b.t, b.r, b.t + line}, part.edge);
        FLMPaintFill(dib, (FLMPaintRect){b.l, b.b - line, b.r, b.b}, part.edge);
        FLMPaintFill(dib, (FLMPaintRect){b.l, b.t, b.l + line, b.b}, part.edge);
    }
    if (part.border) FLMPaintFrame(dib, px(r, k), part.border, MAX(1, (int)round(k)));
    if (part.glyph) glyph(dib, part.glyph, r, part.ink, k);
    if (part.led) led(dib, box, r, part.led.boolValue, part.locked, k);
    if (part.knob)  // FL's slot list mix knob, stamped
        FLMPaintKnob(dib, box, FLMKnobSlotMix, px(NSMakeRect(NSMidX(r) - kKnob / 2, NSMidY(r) - kKnob / 2, kKnob, kKnob), k), part.knob.doubleValue);
    if (!part.text.length || part.glyph || part.knob || part.led) return;
    uint32_t align = part.align == NSTextAlignmentCenter ? FLMTextCenter : part.align == NSTextAlignmentRight ? FLMTextRight : 0;
    NSRect area = NSMakeRect(NSMinX(r) + part.inset, NSMinY(r), NSWidth(r) - part.inset - part.trail, NSHeight(r));
    NSArray<NSString *> *lines = part.wrap ? wrapped(part.text, NSWidth(area)) : @[part.text];
    CGFloat lineHeight = 14, top = NSMidY(r) - lines.count * lineHeight / 2, size = FLMPaintFontSize(font);
    for (NSUInteger i = 0; i < lines.count; i++) {
        NSRect one = lines.count == 1 ? area : NSMakeRect(NSMinX(area), top + i * lineHeight, NSWidth(area), lineHeight);
        FLMPaintRect b = px(one, k);
        if (size > 0) {  // one line box high, its letters centred on the line's middle
            b.t = (int)round(NSMidY(one) * k - (kCapTop + kBaseline) / 2 * size);
            b.b = b.t + (int)ceil(kLine * size);
        }
        FLMPaintText(dib, font, lines[i], b, align | FLMTextEllipsis | FLMTextClip, part.ink);
    }
}

@implementation FLMChainView {
    NSDictionary *_track, *_master;
    NSString *_message;
    NSArray *_next;                // data that came while something was held: shown at the release
    FLMChainState _state;
    FLMChainInfo _info;
    NSArray<FLMChainPart *> *_parts;
    NSString *_hovered;            // the hint last sent, so one goes out per control entered, not per mouse move
    // The held knob: its part, the value at the press, the drag summed (points up), the last y, fine, a gesture begun,
    // a reset (double-click, Option, the middle button).
    FLMChainPart *_knob;
    double _base;
    CGFloat _dy, _lastY;
    BOOL _fine, _open, _reset;
    // A loaded row pressed (left or middle): its part, where, the button; a drag once it moved 4 pt (left only), and
    // where the mouse was last during it.
    FLMChainPart *_row;
    NSPoint _pressAt, _dragAt;
    BOOL _dragging;
    int _pressButton;
    NSTimer *_edgeTimer;           // a drag held near the list's top or bottom with rows hidden there: a row per 150 ms
    id _escMonitor;
    BOOL _captured;                // FL's capture as last asked for (onCapture)
    int _wheelSum;                 // a wheel's deltas not yet a notch, on _wheelOn (a part's identifier, or the list)
    NSString *_wheelOn;
}

- (instancetype)init {
    if ((self = [super init])) {
        _parts = @[];
        _state = FLMChainStateNone(NSMakeSize(156, 200));
    }
    return self;
}

- (NSArray<FLMChainPart *> *)parts { return _parts; }

- (FLMChainPart *)part:(NSString *)identifier {
    for (FLMChainPart *p in _parts)
        if ([p.identifier isEqual:identifier]) return p;
    return nil;
}

- (BOOL)capturing { return _knob != nil || _row != nil; }

- (NSSize)size { return _state.size; }

- (void)setSize:(NSSize)size {
    if (NSEqualSizes(size, _state.size)) return;
    _state.size = size;
    [self rebuild];  // rows have fixed heights; the rows in sight follow the height
}

- (void)rebuild {
    _parts = FLMChainLayout(_track, _master, _message, _state, &_info);
    _state.first = MAX(0, MIN(_state.first, _info.maxFirst));
    // A hold goes on over a new layout (FL's theme, the panel's size or a setting changed meanwhile): the held parts
    // are this layout's, the knob at the value it was dragged to.
    FLMChainPart *knob = _knob ? [self part:_knob.identifier] : nil, *row = _row ? [self part:_row.identifier] : nil;
    if (knob) {
        knob.knob = _knob.knob;
        knob.text = _knob.text;
        _knob = knob;
    }
    if (row) _row = row;
    if (self.onDirty) self.onDirty();
}

- (void)showTrack:(NSDictionary *)track master:(NSDictionary *)master message:(NSString *)message {
    if (self.capturing) {  // a rebuild would take the held part away from under the mouse
        _next = @[track ?: NSNull.null, master ?: NSNull.null, message ?: NSNull.null];
        return;
    }
    if (![track[@"i"] isEqual:_track[@"i"]]) _state.first = 0;
    _track = track;
    _master = master;
    _message = message;
    [self rebuild];
}

- (void)setKeepMaster:(BOOL)keep {
    if (keep == _state.keepMaster) return;
    _state.keepMaster = keep;
    [self rebuild];
}

- (BOOL)keepMaster { return _state.keepMaster; }

- (void)setCollapsed:(BOOL)collapsed abletonOn:(BOOL)on {
    if (collapsed == _state.collapsed && on == _state.abletonOn) return;  // the panel sets them on every tick
    _state.collapsed = collapsed;
    _state.abletonOn = on;
    [self rebuild];
}

- (CGFloat)preferredHeight {
    FLMChainInfo info;
    FLMChainLayout(_track, _master, _message, _state, &info);
    return info.preferredHeight;
}

- (void)themeChanged {
    FLMChainPaletteUpdate();
    [self rebuild];
}

- (void)setMix:(double)value part:(NSString *)identifier {
    FLMChainPart *p = [self part:identifier];
    if (!p.knob || [identifier isEqual:_knob.identifier] || p.knob.doubleValue == value) return;
    p.knob = @(value);
    p.text = [NSString stringWithFormat:@"%.0f%%", round(value * 100)];
    if (self.onDirty) self.onDirty();
}

// ---- FL's paint ----

- (void)paint:(void *)dib box:(void *)box pixels:(CGFloat)k {
    FLMPaintFill(dib, px(NSMakeRect(0, 0, _state.size.width, _state.size.height), k), FLMChainFrameColor());  // free space
    void *font = FLMPaintFont();
    for (FLMChainPart *part in _parts) paintPart(part, dib, box, k, font);
}

// ---- FL's mouse ----

- (FLMChainPart *)partAt:(NSPoint)p {
    for (FLMChainPart *part in _parts.reverseObjectEnumerator)  // the last laid out is on top
        if (NSPointInRect(p, part.frame) && part.enabled && part.kind != FLMChainFill && part.kind != FLMChainBox &&
            part.kind != FLMChainText && part.kind != FLMChainTitle && part.kind != FLMChainMessage &&
            part.kind != FLMChainDropLine && part.kind != FLMChainScrollMark)
            return part;
    return nil;
}

- (NSPoint)screenOf:(NSPoint)p { return self.screenPoint ? self.screenPoint(p) : NSEvent.mouseLocation; }
- (NSPoint)screenBelow:(FLMChainPart *)part { return [self screenOf:NSMakePoint(NSMinX(part.frame), NSMaxY(part.frame))]; }

- (void)act:(FLMChainAction)action part:(FLMChainPart *)part at:(NSPoint)at {
    if (self.onAction) self.onAction(action, part.mixer, part.slot, at);
}

- (void)mouse:(int)kind button:(int)button shift:(uint32_t)shift at:(NSPoint)p {
    if (kind == FLMMouseDown) [self down:button shift:shift at:p];
    else if (kind == FLMMouseMove) [self move:shift at:p];
    else if (kind == FLMMouseUp) [self up:button shift:shift at:p];
    else if (kind == FLMMouseLeave) _hovered = nil;
    else if (kind == FLMMouseWheel) [self wheel:button shift:shift at:p];
    [self syncCapture];
}

// FL's capture follows the hold however it ends: the release, Esc, a project opened, a press while something is held.
- (void)syncCapture {
    if (self.capturing == _captured) return;
    _captured = self.capturing;
    if (self.onCapture) self.onCapture(_captured);
}

- (void)down:(int)button shift:(uint32_t)shift at:(NSPoint)p {
    [self cancel];  // a press while something is held: the release went elsewhere
    FLMChainPart *part = [self partAt:p];
    BOOL shiftKey = (shift & FLMShiftShift) != 0, command = (shift & FLMShiftCommand) != 0;
    switch (part.kind) {
        case FLMChainKnob:
            if (button == 1) [self act:FLMChainKnobMenu part:part at:[self screenOf:p]];
            else [self knobDown:part reset:button == 2 || (shift & (FLMShiftDouble | FLMShiftAlt)) y:p.y];
            break;
        case FLMChainLed:
            if (button == 1) [self act:FLMChainLedMenu part:part at:[self screenOf:p]];
            else if (button == 0 && command) [self act:FLMChainSolo part:part at:p];
            else if (button == 0 && shiftKey) [self act:FLMChainLock part:part at:p];
            else if (button == 0 && self.onToggle) {  // FL's switch shows its new state at once; FL applies it a moment later
                BOOL on = !part.led.boolValue;
                part.led = @(on);
                part.text = on ? @"on" : @"off";
                if (self.onDirty) self.onDirty();
                self.onToggle(part.mixer, part.slot, on);
            }
            break;
        case FLMChainArrow:
            [self act:button == 1 ? FLMChainPicker : button == 2 ? FLMChainMore : FLMChainMenu part:part at:[self screenBelow:part]];
            break;
        case FLMChainRow:
            if (button == 1) [self act:FLMChainContext part:part at:[self screenOf:p]];
            else if (!part.loaded) [self act:button == 2 ? FLMChainMore : FLMChainPick part:part at:[self screenBelow:part]];
            else {  // FL acts on a loaded slot at the release (its name button's OnMouseUp): armed, a drag after 4 pt
                _row = part;
                _pressAt = p;
                _pressButton = button;
                _dragging = NO;
                [self watchEsc];
            }
            break;
        case FLMChainPlus:
            if (self.onPlus) self.onPlus(part.mixer, button, shiftKey, [self screenBelow:part]);
            break;
        case FLMChainClock:
            if (button == 0 && self.onClock) self.onClock(part.mixer, [self screenBelow:part]);
            break;
        case FLMChainSync:
        case FLMChainCollapse:
            if (button == 0 && self.onButton) self.onButton(part.kind == FLMChainSync ? @"ableton_mode" : @"chain_panel");
            break;
        default:
            break;
    }
}

- (void)move:(uint32_t)shift at:(NSPoint)p {
    if (self.capturing && NSApp.currentEvent.type == NSEventTypeMouseMoved) {
        [self cancel];  // a move without the button: the release went elsewhere
        return;
    }
    if (_knob) [self knobDrag:shift y:p.y];
    else if (_row) [self rowDrag:p];
    else [self hover:p];
}

- (void)up:(int)button shift:(uint32_t)shift at:(NSPoint)p {
    if (_knob) {
        [self knobUp:YES];
        return;
    }
    FLMChainPart *row = _row;
    if (!row) return;
    BOOL dragged = _dragging;
    int to = _state.dragTo, mixer = row.mixer, from = row.slot, next = FLMChainNextShown(_parts, row);
    [self endHold];
    if (dragged) {  // dropped before its own slot or before the next row shown: it stays, as in FL's list
        if (to >= 0 && to != from && to != next && self.onMove) self.onMove(mixer, from, to);
        return;
    }
    FLMChainPart *under = [self partAt:p];
    if (![under.identifier isEqual:row.identifier]) return;  // let go somewhere else: nothing, as FL's button
    // FL's test in that OnMouseUp: Shift or the middle button renames, else the editor.
    BOOL rename = button == 2 || (shift & (FLMShiftShift | FLMShiftMiddle));
    [self act:rename ? FLMChainRename : FLMChainOpen part:under at:[self screenBelow:under]];
}

- (void)wheel:(int)delta shift:(uint32_t)shift at:(NSPoint)p {
    if (self.capturing || !delta) return;
    FLMChainPart *part = [self partAt:p];
    BOOL swap = (shift & FLMShiftShift) && part.kind == FLMChainRow, knob = !swap && part.kind == FLMChainKnob;
    // FL's wheel steps by notches of 120 (`delta`, up positive): a smooth wheel's smaller deltas add up to one, on the
    // same target and in the same direction.
    NSString *target = swap || knob ? part.identifier : @"list";
    if (![target isEqual:_wheelOn] || (_wheelSum > 0) != (delta > 0)) _wheelSum = 0;
    _wheelOn = target;
    _wheelSum += delta;
    int notches = _wheelSum / 120;
    if (swap && notches) notches = notches > 0 ? 1 : -1;  // FL moves a plug-in one slot per wheel event
    if (!notches) return;
    _wheelSum -= notches * 120;
    if (knob) {  // the notches as steps of FL's knob, one gesture
        if (!self.onMix) return;
        double v = fmin(1, fmax(0, part.knob.doubleValue + notches * kWheelStep));
        self.onMix(part.mixer, part.slot, FLMMixBegin, part.knob.doubleValue);
        self.onMix(part.mixer, part.slot, FLMMixSet, v);
        self.onMix(part.mixer, part.slot, FLMMixEnd, v);
        [self setMix:v part:part.identifier];
        return;
    }
    if (swap) {
        [self swap:part up:notches > 0];
        return;
    }
    int to = MIN(_info.maxFirst, MAX(0, _state.first - notches));
    if (to == _state.first) return;
    _state.first = to;
    [self rebuild];
}

// FL's Shift + wheel over a row, loaded or empty: its plug-in swapped with the row above or below as shown, wrapping at
// the ends as FL's swap does; on the strip the next slot, on Master's compact list the next row it shows (each step
// shows there too).
- (void)swap:(FLMChainPart *)row up:(BOOL)up {
    BOOL master = [row.identifier hasPrefix:@"master_"];
    int with = up ? row.slot - 1 : row.slot + 1;  // FL's swap wraps -1 and the count to the other end
    if (master) {
        NSArray<NSNumber *> *slots = FLMChainShownSlots(_parts, row);
        NSUInteger i = [slots indexOfObject:@(row.slot)], n = slots.count;
        if (n < 2 || i == NSNotFound) return;
        with = slots[up ? (i + n - 1) % n : (i + 1) % n].intValue;
    }
    int now = self.onSwap ? self.onSwap(row.mixer, row.slot, with) : -1;
    if (now >= 0) [self follow:now master:master];
}

// The row the plug-in is on now: in sight (the strip scrolled to it, as FL's list is) and, after a real wheel, under
// the mouse at the mouse's own x (FL moves the cursor onto it so).
- (void)follow:(int)slot master:(BOOL)master {
    if (!master && (slot < _state.first || slot >= _state.first + _info.shown)) {
        _state.first = MAX(0, MIN(_info.maxFirst, slot < _state.first ? slot : slot - _info.shown + 1));
        [self rebuild];
    }
    FLMChainPart *row = [self part:[NSString stringWithFormat:@"%@slot%d", master ? @"master_" : @"", slot]];
    if (!row || NSApp.currentEvent.type != NSEventTypeScrollWheel || !self.screenPoint) return;
    NSPoint at = self.screenPoint(NSMakePoint(NSMidX(row.frame), NSMidY(row.frame)));
    CGWarpMouseCursorPosition(CGPointMake(NSEvent.mouseLocation.x, NSMaxY(NSScreen.screens.firstObject.frame) - at.y));
    CGAssociateMouseAndMouseCursorPosition(true);
}

- (void)hover:(NSPoint)p {
    NSString *hint;
    for (FLMChainPart *part in _parts.reverseObjectEnumerator)
        if (NSPointInRect(p, part.frame) && part.hint) {
            hint = part.hint;
            break;
        }
    if (hint && ![hint isEqual:_hovered] && self.onHint) self.onHint(hint);
    _hovered = hint;
}

// ---- a row held: FL's drag of a slot, with its line where it lands ----

- (void)rowDrag:(NSPoint)p {
    if (_pressButton != 0) return;  // FL drags a slot with the left button only; a middle press renames at its release
    if (!_dragging && fabs(p.y - _pressAt.y) < kDragStart && fabs(p.x - _pressAt.x) < kDragStart) return;
    if (!_dragging) {
        _dragging = YES;
        _state.dragMixer = _row.mixer;
        _state.dragFrom = _row.slot;
    }
    _dragAt = p;
    [self dragTo:p];
    BOOL master = _row.mixer == 0 && [_row.identifier hasPrefix:@"master_"];
    FLMChainPart *box = [self part:master ? @"master_box" : @"box"];
    BOOL edge = !master && p.x >= 0 && p.x <= _state.size.width &&  // near the list's top or bottom with rows hidden there
                ((p.y < NSMinY(box.frame) + kEdge && _state.first > 0) || (p.y > NSMaxY(box.frame) - kEdge && _state.first < _info.maxFirst));
    if (edge && !_edgeTimer) {
        __weak FLMChainView *weak = self;
        _edgeTimer = [NSTimer scheduledTimerWithTimeInterval:0.15 repeats:YES block:^(NSTimer *t) { [weak edgeStep]; }];
    } else if (!edge) {
        [_edgeTimer invalidate];
        _edgeTimer = nil;
    }
}

- (void)dragTo:(NSPoint)p {
    BOOL beside = p.x < 0 || p.x > _state.size.width;  // off the panel's sides: outside the list, it lands nowhere
    int to = beside ? -1 : FLMChainInsertAt(_parts, _row.mixer, p.y);
    if (to == _state.dragTo) return;
    _state.dragTo = to;
    [self rebuild];
}

- (void)edgeStep {
    FLMChainPart *box = [self part:@"box"];
    int step = _dragAt.y < NSMidY(box.frame) ? -1 : 1, to = MIN(_info.maxFirst, MAX(0, _state.first + step));
    if (!_dragging || to == _state.first) {
        [_edgeTimer invalidate];
        _edgeTimer = nil;
        return;
    }
    _state.first = to;
    _state.dragTo = -2;  // laid out again for the new rows, then the place under the mouse
    [self rebuild];
    [self dragTo:_dragAt];
}

- (void)watchEsc {
    if (_escMonitor) return;
    __weak FLMChainView *weak = self;
    _escMonitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown handler:^NSEvent *(NSEvent *e) {
        FLMChainView *view = weak;
        if (!view.capturing || e.keyCode != 53) return e;
        [view cancel];  // Esc: a held row let go where it was; a held knob's gesture ends at the value reached
        return nil;
    }];
}

- (void)endHold {
    [_edgeTimer invalidate];
    _edgeTimer = nil;
    BOOL laidOut = _state.dragFrom >= 0;
    _row = nil;
    _dragging = NO;
    _state.dragMixer = _state.dragFrom = _state.dragTo = -1;
    if (_next) {
        NSArray *n = _next;
        _next = nil;
        [self showTrack:n[0] == NSNull.null ? nil : n[0] master:n[1] == NSNull.null ? nil : n[1] message:n[2] == NSNull.null ? nil : n[2]];
    } else if (laidOut) {
        [self rebuild];
    }
}

- (void)cancel {
    if (_knob) [self knobUp:NO];
    if (_row) [self endHold];
    [self syncCapture];
}

// ---- a knob held: one gesture per press ----

// The value at the press plus the drag summed (up; Command or Shift: fine, and a change of it sums again from the value
// reached); a double-click, Option or the middle button: 100 % at the release.
- (void)knobDown:(FLMChainPart *)part reset:(BOOL)reset y:(CGFloat)y {
    _knob = part;
    _reset = reset;
    _base = part.knob.doubleValue;
    _dy = 0;
    _lastY = y;
    _fine = _open = NO;
    [self watchEsc];
}

- (void)knobDrag:(uint32_t)shift y:(CGFloat)y {
    if (_reset) return;
    NSEvent *e = NSApp.currentEvent;  // the mouse's own movement goes on at the screen's edge
    CGFloat d = (e.type == NSEventTypeLeftMouseDragged || e.type == NSEventTypeOtherMouseDragged) && e.deltaY != 0 ? -e.deltaY : _lastY - y;
    _lastY = y;
    BOOL fine = (shift & (FLMShiftCommand | FLMShiftShift)) != 0;
    if (fine != _fine) {
        _base = FLMKnobDrag(_base, _dy, _fine);
        _dy = 0;
        _fine = fine;
    }
    _dy += d;
    if (!_open) {
        if (_dy == 0) return;
        _open = YES;
        if (self.onMix) self.onMix(_knob.mixer, _knob.slot, FLMMixBegin, _knob.knob.doubleValue);
    }
    double v = FLMKnobDrag(_base, _dy, _fine);
    _knob.knob = @(v);
    _knob.text = [NSString stringWithFormat:@"%.0f%%", round(v * 100)];
    if (self.onMix) self.onMix(_knob.mixer, _knob.slot, FLMMixSet, v);
    if (self.onDirty) self.onDirty();
}

- (void)knobUp:(BOOL)released {
    FLMChainPart *k = _knob;
    _knob = nil;
    if (!k) return;
    if (released && _reset && self.onMix) {
        self.onMix(k.mixer, k.slot, FLMMixBegin, k.knob.doubleValue);
        k.knob = @1;
        self.onMix(k.mixer, k.slot, FLMMixSet, 1);
        self.onMix(k.mixer, k.slot, FLMMixEnd, 1);
    } else if (_open && self.onMix) {
        self.onMix(k.mixer, k.slot, FLMMixEnd, k.knob.doubleValue);
    }
    _open = NO;
    [self endHold];
    [self rebuild];
}

- (BOOL)pressPart:(NSString *)identifier {
    FLMChainPart *p = [self part:identifier];
    if (!p || ![self partAt:NSMakePoint(NSMidX(p.frame), NSMidY(p.frame))]) return NO;
    NSPoint c = NSMakePoint(NSMidX(p.frame), NSMidY(p.frame));
    [self mouse:FLMMouseDown button:0 shift:0 at:c];
    [self mouse:FLMMouseUp button:0 shift:0 at:c];
    return YES;
}

// ---- files held over the panel ----

- (BOOL)dropTarget:(NSPoint)p mixer:(int *)mixer slot:(int *)slot {
    FLMChainPart *part = [self partAt:p];
    BOOL row = part.kind == FLMChainRow || part.kind == FLMChainArrow || part.kind == FLMChainKnob || part.kind == FLMChainLed;
    if (!row && part.kind != FLMChainPlus) return NO;
    *mixer = part.mixer;
    *slot = row ? part.slot : -1;
    return YES;
}

- (BOOL)dragOver:(NSPoint)p {
    int mixer = -1, slot = -1;
    BOOL in = [self dropTarget:p mixer:&mixer slot:&slot];
    if (mixer != _state.dropMixer || slot != _state.dropSlot) {
        _state.dropMixer = mixer;
        _state.dropSlot = slot;
        [self rebuild];
    }
    return in;
}

- (void)dragLeave {
    if (_state.dropMixer < 0) return;
    _state.dropMixer = _state.dropSlot = -1;
    [self rebuild];
}

@end
