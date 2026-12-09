// Lays out the chain panel (chain_layout.h) to the measurements of FL's mixer slot list, in colors taken from FL's live
// theme.
#import "chain_layout.h"
#import "fl_paint.h"
#import "fl_theme.h"
#import "widgets.h"

// FL's mixer slot list (the right side of its Mixer window), measured on FL 26.2 at 2x: rows 20 pt high every 20.5 pt
// (a half point of the list's background between them), the arrow 6.5 pt in, the name 18 pt in, a 19.5 pt mix knob at
// the row's right end, then the LED, its centre 10 pt from the list's right edge; the "+" 13 pt below the last row.
static const CGFloat kHeader = 20, kRow = 20, kPitch = 20.5, kKnob = 19.5, kPlus = 27;
static const CGFloat kGutter = 5;  // the frame left of the list boxes: with FL's 0.5 pt, the picker box's 5.5 pt margin

static uint32_t rgb(uint32_t hex) { return 0xFF000000 | hex; }  // a set color (FL's 0xAARRGGBB)

// Every color of the panel, in one place (0xRRGGBB), from the Playlist column it sits in through FL's live theme:
// surfaces are FL's base colors themed by FL itself, text and glyphs blend with the theme's TextColor. Computed on
// first use and again when FL's theme changes.
static struct {
    uint32_t frame, header, background, rowEmpty, rowLoaded, rowEdgeEmpty, rowEdgeLoaded, edge, title, text, textFrame, dim,
        dimLoaded, arrowEmpty, arrowLoaded, plus, plusRow, message, syncOn, syncOnText, syncOff, syncOffText, textColor, hover,
        dropLine;
    BOOL set;
} kColors;

void FLMChainPaletteUpdate(void) {
    uint32_t text = FLMThemeText(), sel = FLMThemeSelectedColor();
    uint32_t frame = FLMThemeSurface(0x3F484D), well = FLMThemeSurface(0x313C45), tile = FLMThemeSurface(0x434C51);
    kColors.frame = kColors.header = frame;           // gutter, header and Master bars, the "+" strip (the column's frame)
    kColors.background = kColors.rowEmpty = well;     // the list box (the picker's well); empty rows flush with it
    kColors.rowLoaded = tile;                          // a loaded row (FL's pattern tile)
    kColors.rowEdgeEmpty = FLMShadeRGB(well, -6);
    kColors.rowEdgeLoaded = FLMShadeRGB(tile, -12);
    kColors.edge = FLMThemeLine(0x1D262B);            // the list box's border (the picker box's)
    kColors.title = kColors.textColor = text;
    kColors.text = kColors.arrowLoaded = FLMMixRGB(tile, text, 0.80);
    kColors.textFrame = FLMMixRGB(frame, text, 0.80);
    kColors.dim = FLMMixRGB(well, text, 0.27);
    kColors.dimLoaded = FLMMixRGB(tile, text, 0.27);
    kColors.arrowEmpty = FLMMixRGB(well, text, 0.44);
    kColors.plus = kColors.syncOffText = FLMMixRGB(frame, text, 0.57);  // also the clock and the collapse arrow
    kColors.plusRow = FLMMixRGB(well, text, 0.57);
    kColors.message = FLMMixRGB(frame, text, 0.44);
    kColors.syncOn = FLMMixRGB(frame, sel, 0.45);
    kColors.syncOnText = FLMMixRGB(sel, 0xFFFFFF, 0.35);
    kColors.syncOff = FLMShadeRGB(frame, 9);
    kColors.hover = FLMMixRGB(tile, text, 0.05);       // a row a file is held over
    kColors.dropLine = FLMPaintDropLineColor() & 0xFFFFFF;  // FL's own line where a held slot lands
    kColors.set = YES;
}

uint32_t FLMChainFrameColor(void) {
    if (!kColors.set) FLMChainPaletteUpdate();
    return rgb(kColors.frame);
}

// Slot k of a `mixer_track` result; nil when empty or missing.
static NSDictionary *slotAt(NSDictionary *mixerTrack, int k) {
    NSArray *slots = mixerTrack[@"slots"];
    id slot = [slots isKindOfClass:NSArray.class] && k < (int)slots.count ? slots[k] : nil;
    return [slot isKindOfClass:NSDictionary.class] ? slot : nil;
}

static int slotCount(NSDictionary *mixerTrack) {
    NSArray *slots = mixerTrack[@"slots"];
    return [slots isKindOfClass:NSArray.class] ? (int)slots.count : 0;
}

// Slot k's value in one of the per-slot lists read from FL ("mix", "on", "locked"), nil when unknown.
static NSNumber *perSlot(NSDictionary *mixerTrack, NSString *key, int k) {
    NSArray *list = mixerTrack[key];
    id v = [list isKindOfClass:NSArray.class] && k >= 0 && k < (int)list.count ? list[k] : nil;
    return [v isKindOfClass:NSNumber.class] ? v : nil;
}

// Master's compact list: its loaded slots, then one add row (FL's "+").
static NSArray<NSNumber *> *loadedSlots(NSDictionary *mixerTrack) {
    NSMutableArray<NSNumber *> *rows = [NSMutableArray array];
    for (int k = 0; k < slotCount(mixerTrack); k++)
        if (slotAt(mixerTrack, k)) [rows addObject:@(k)];
    return rows;
}

static CGFloat masterHeight(NSDictionary *master) { return 2 + (loadedSlots(master).count + 1) * kPitch; }  // its box

@implementation FLMChainPart

- (instancetype)init {
    if ((self = [super init])) {
        _inset = _trail = 4;
        _slot = -1;
        _enabled = YES;
    }
    return self;
}

@end

FLMChainState FLMChainStateNone(NSSize size) {
    return (FLMChainState){.size = size, .dragMixer = -1, .dragFrom = -1, .dragTo = -1, .dropMixer = -1, .dropSlot = -1};
}

// ---- the layout ----

typedef struct {
    NSMutableArray<FLMChainPart *> *parts;
    FLMChainState s;
    CGFloat w, masterSection;
} Ctx;

static FLMChainPart *add(Ctx *c, NSString *identifier, FLMChainKind kind, NSRect frame) {
    FLMChainPart *part = [FLMChainPart new];
    part.identifier = identifier;
    part.kind = kind;
    part.frame = frame;
    part.ink = rgb(kColors.text);
    [c->parts addObject:part];
    return part;
}

// The rows of a list of `n` that fit whole between the header and Master with the "+" strip under them, at least one.
static int rowsInSight(Ctx *c, int n) {
    int fit = (int)floor((c->s.size.height - c->masterSection - kHeader - kPlus - 0.5) / kPitch);  // the list: rows, box, "+" (list())
    return MAX(1, MIN(n, fit));
}

// A list box from y with `rows` rows: 1 pt border, the well inside, from the gutter to the right edge. Returns the y of
// its first row.
static CGFloat box(Ctx *c, NSString *identifier, CGFloat y, NSUInteger rows) {
    FLMChainPart *b = add(c, identifier, FLMChainBox, NSMakeRect(kGutter, y, c->w - kGutter, 1 + rows * kPitch - 0.5 + 1));
    b.fill = rgb(kColors.background);
    b.border = rgb(kColors.edge);
    return y + 1;
}

// One slot row at y, as FL's: the arrow (FL's slot menu), the name ("Slot N" dim when empty), the mix knob, the LED, in
// FL's own wording for their hints. prefix: "" or "master_".
static void slotRow(Ctx *c, NSString *prefix, CGFloat y, NSDictionary *mixerTrack, int k) {
    NSDictionary *slot = slotAt(mixerTrack, k);
    int mixer = [mixerTrack[@"i"] intValue];
    NSNumber *onRead = perSlot(mixerTrack, @"on", k), *lockRead = perSlot(mixerTrack, @"locked", k);  // FL's switch, empty slots too
    BOOL on = onRead ? onRead.boolValue : slot ? [slot[@"on"] boolValue] : YES, held = c->s.dragFrom == k && c->s.dragMixer == mixer;
    BOOL locked = lockRead ? lockRead.boolValue : [slot[@"locked"] boolValue];
    BOOL lit = c->s.dropMixer == mixer && c->s.dropSlot == k;  // a file held over the row
    CGFloat w = c->w, knobX = w - 2 * kKnob;
    FLMChainPart *row = add(c, [NSString stringWithFormat:@"%@slot%d", prefix, k], FLMChainRow,
                            NSMakeRect(kGutter + 1, y, knobX + kKnob / 2 - kGutter - 1, kRow));
    row.fill = rgb(lit ? kColors.hover : slot ? kColors.rowLoaded : kColors.rowEmpty);
    row.edge = rgb(slot ? kColors.rowEdgeLoaded : kColors.rowEdgeEmpty);
    row.inset = 17.5;
    row.text = slot ? [NSString stringWithFormat:@"%@", slot[@"name"]] : [NSString stringWithFormat:@"Slot %d", k + 1];
    row.trail = kKnob / 2 + 2;
    row.ink = rgb(!slot || held ? kColors.dim : on ? kColors.text : kColors.dimLoaded);
    row.hint = slot ? [NSString stringWithFormat:@"%@ (effect slot %d)", row.text, k + 1] : [NSString stringWithFormat:@"Effect slot %d", k + 1];
    row.mixer = mixer, row.slot = k, row.loaded = slot != nil;
    FLMChainPart *arrow = add(c, [NSString stringWithFormat:@"%@menu%d", prefix, k], FLMChainArrow, NSMakeRect(kGutter + 1, y, 16, kRow));
    arrow.glyph = FLMGlyphArrow;
    arrow.ink = rgb(slot ? kColors.arrowLoaded : kColors.arrowEmpty);
    arrow.text = @"▸";
    arrow.hint = [NSString stringWithFormat:@"FX slot %d options", k + 1];
    arrow.mixer = mixer, arrow.slot = k, arrow.loaded = slot != nil;
    NSNumber *mix = perSlot(mixerTrack, @"mix", k);
    if (mix) {
        FLMChainPart *knob = add(c, [NSString stringWithFormat:@"%@mix%d", prefix, k], FLMChainKnob, NSMakeRect(knobX, y, kKnob, kRow));
        knob.knob = mix;
        knob.text = [NSString stringWithFormat:@"%.0f%%", round(mix.doubleValue * 100)];
        knob.hint = @"Mix level";
        knob.mixer = mixer, knob.slot = k, knob.loaded = slot != nil;
    }
    FLMChainPart *dot = add(c, [NSString stringWithFormat:@"%@dot%d", prefix, k], FLMChainLed, NSMakeRect(w - 20, y, 20, kRow));
    dot.led = @(on);
    dot.text = on ? @"on" : @"off";
    dot.hint = @"Mute / solo";
    dot.mixer = mixer, dot.slot = k, dot.loaded = slot != nil, dot.locked = locked;
}

// FL's "+" for a strip: a click shows FL's plug-in list for a new slot, Shift adds an empty one, right-click the
// picker.
static FLMChainPart *plus(Ctx *c, NSString *identifier, int mixer, NSRect frame) {
    FLMChainPart *p = add(c, identifier, FLMChainPlus, frame);
    p.glyph = FLMGlyphPlus;
    p.text = @"+";
    p.hint = @"Add an effect (FL's +: click for its plug-in list, Shift-click for an empty slot, right-click for the picker)";
    p.mixer = mixer;
    if (c->s.dropMixer == mixer && c->s.dropSlot < 0) p.fill = rgb(kColors.hover);
    return p;
}

// FL's line where a held row would land: 2 pt over the upper edge of the row of slot `to` (the last row's lower edge at
// the end), the box's inner width.
static void dropLine(Ctx *c, NSString *prefix, int mixer, int to) {
    FLMChainPart *at = nil, *last = nil;
    for (FLMChainPart *p in c->parts)
        if (p.kind == FLMChainRow && p.mixer == mixer && [p.identifier hasPrefix:@"master_"] == (prefix.length > 0)) {
            if (p.slot >= to && (!at || p.slot < at.slot)) at = p;
            if (!last || p.slot > last.slot) last = p;
        }
    if (!at && !last) return;
    CGFloat y = at ? NSMinY(at.frame) - 0.25 : NSMaxY(last.frame) + 0.25;
    add(c, @"drop_line", FLMChainDropLine, NSMakeRect(kGutter + 1, y - 1, c->w - kGutter - 2, 2)).fill = rgb(kColors.dropLine);
}

// A strip's slot list from y: the rows from `first` that fit above Master (all of them when they fit), then FL's "+";
// with rows out of sight, a scroll mark inside the box's right border. Returns the y below it.
static CGFloat list(Ctx *c, NSDictionary *mixerTrack, CGFloat y, int first) {
    int n = slotCount(mixerTrack), mixer = [mixerTrack[@"i"] intValue], shown = rowsInSight(c, n);
    CGFloat top = y;
    y = box(c, @"box", y, (NSUInteger)shown);
    for (int k = first; k < first + shown; k++, y += kPitch) slotRow(c, @"", y, mixerTrack, k);
    if (shown < n) {  // a mark, not FL's scrollbar: it can't be dragged (FL's TNumBar would make it draggable)
        CGFloat inner = shown * kPitch - 0.5;
        add(c, @"scroll_mark", FLMChainScrollMark, NSMakeRect(c->w - 3.5, top + 1 + inner * first / n, 2, inner * shown / n)).fill = rgb(kColors.dim);
    }
    if (c->s.dragMixer == mixer && c->s.dragTo >= 0 && c->s.dragMixer != 0) dropLine(c, @"", mixer, c->s.dragTo);
    plus(c, @"plus", mixer, NSMakeRect(kGutter, y + 3, c->w - kGutter, kRow)).ink = rgb(kColors.plus);  // below the box, on the frame
    return y + kPlus - 0.5;
}

// Master's compact list from y: its loaded slots as FL's rows, then one add row: an empty row whose "+" is FL's.
static void masterList(Ctx *c, NSDictionary *master, CGFloat y) {
    y = box(c, @"master_box", y, loadedSlots(master).count + 1);
    for (NSNumber *k in loadedSlots(master)) {
        slotRow(c, @"master_", y, master, k.intValue);
        y += kPitch;
    }
    if (c->s.dragMixer == 0 && c->s.dragTo >= 0) dropLine(c, @"master_", 0, c->s.dragTo);
    FLMChainPart *a = plus(c, @"master_plus", 0, NSMakeRect(kGutter + 1, y, c->w - kGutter - 2, kRow));
    if (!a.fill) a.fill = rgb(kColors.rowEmpty);
    a.edge = rgb(kColors.rowEdgeEmpty);
    a.ink = rgb(kColors.plusRow);
}

NSArray<FLMChainPart *> *FLMChainLayout(NSDictionary *track, NSDictionary *master, NSString *message, FLMChainState s, FLMChainInfo *info) {
    if (!kColors.set) FLMChainPaletteUpdate();
    Ctx ctx = {[NSMutableArray array], s, s.size.width, kHeader + masterHeight(master ?: @{})}, *c = &ctx;
    CGFloat w = s.size.width, h = s.size.height;
    BOOL strip = !message && track;
    int n = strip ? slotCount(track) : 0, shown = strip ? rowsInSight(c, n) : 0, first = MAX(0, MIN(s.first, n - shown));
    CGFloat stripHeight = strip ? 1 + n * kPitch + kPlus : 1 + 10 * kPitch + kPlus;  // a message: a ten-row list's place
    if (info) *info = (FLMChainInfo){n, shown, MAX(0, n - shown),
                                     s.collapsed ? kHeader + (s.keepMaster && master ? c->masterSection : 0) : kHeader + stripHeight + c->masterSection};
    CGFloat y = kHeader;
    if (!s.collapsed) {
        if (!strip) {  // the list box as with a strip, ten rows high (as many as fit), the message centred in it
            int rows = rowsInSight(c, 10);
            CGFloat top = box(c, @"box", y, (NSUInteger)rows);
            FLMChainPart *m = add(c, @"message", FLMChainMessage, NSMakeRect(kGutter + 1, top, w - kGutter - 2, rows * kPitch - 0.5));
            m.text = message ?: @"Click a track to see its effects";
            m.wrap = YES;
            m.align = NSTextAlignmentCenter;
            m.inset = m.trail = 8;
            m.ink = rgb(kColors.dim);
            m.enabled = NO;
            y = top + rows * kPitch + kPlus - 0.5;
        } else {
            y = list(c, track, y, first);
        }
    }
    if (!s.collapsed || (s.keepMaster && master)) {
        // Master, whatever track is shown (also under the collapsed bar while it is kept), right under the strip's "+":
        // the list shows only the rows that fit above it, so Master is always whole: its fader value and its compact
        // list.
        y = MAX(kHeader, MIN(y, h - c->masterSection));
        add(c, @"master_area", FLMChainFill, NSMakeRect(0, y, w, h - y)).fill = rgb(kColors.frame);
        FLMChainPart *m = add(c, @"master", FLMChainText, NSMakeRect(0, y, w, kHeader));
        m.text = @"Master";
        m.ink = rgb(kColors.title);
        m.fill = rgb(kColors.header);
        FLMChainPart *db = add(c, @"master_db", FLMChainText, NSMakeRect(w / 2, y, w / 2, kHeader));
        db.text = [master[@"db"] isKindOfClass:NSNumber.class] ? [NSString stringWithFormat:@"%.1f dB", [master[@"db"] doubleValue]] : nil;
        db.align = NSTextAlignmentRight;
        db.ink = rgb(kColors.textFrame);
        if (master) masterList(c, master, y + kHeader);
    }

    // Header, over the lists: "<mixer> · <name>", FL's latency clock of the strip, the Sync mode button, the collapse
    // button.
    BOOL clockOn = !s.collapsed && strip && [track[@"i"] isKindOfClass:NSNumber.class];
    NSString *name = [NSString stringWithFormat:@"%@", track[@"name"] ?: @""];
    add(c, @"header", FLMChainFill, NSMakeRect(0, 0, w, kHeader)).fill = rgb(kColors.header);
    add(c, @"top_line", FLMChainFill, NSMakeRect(kGutter, 0, w - kGutter, 1)).fill = rgb(kColors.edge);  // closes FL's picker box above
    FLMChainPart *title = add(c, @"title", FLMChainTitle, NSMakeRect(0, 0, w - 82, kHeader));
    title.text = track[@"i"] ? [NSString stringWithFormat:@"%@ · %@", track[@"i"], name] : name.length ? name : @"No track";
    title.ink = rgb(kColors.title);
    if (!s.collapsed) {  // in its place also without a strip, dimmer and without a menu then
        FLMChainPart *clock = add(c, @"clock", FLMChainClock, NSMakeRect(w - 80, 2, 16, kHeader - 4));
        clock.glyph = FLMGlyphClock;
        clock.ink = rgb(clockOn ? kColors.plus : kColors.dim);
        clock.text = @"latency";
        clock.hint = clockOn ? @"FL's latency menu of this strip's input" : @"FL's latency menu, once a track's strip is shown";
        clock.mixer = [track[@"i"] intValue];
        clock.enabled = clockOn;
    }
    FLMChainPart *sync = add(c, @"ableton_mode", FLMChainSync, NSMakeRect(w - 60, 2, 38, kHeader - 4));
    sync.text = @"Sync";
    sync.align = NSTextAlignmentCenter;
    sync.inset = sync.trail = 0;
    sync.fill = rgb(s.abletonOn ? kColors.syncOn : kColors.syncOff);
    sync.ink = rgb(s.abletonOn ? kColors.syncOnText : kColors.syncOffText);
    sync.hint = @"Sync mode on/off: the mixer follows the Playlist";
    FLMChainPart *collapse = add(c, @"chain_panel", FLMChainCollapse, NSMakeRect(w - 19, 2, 16, kHeader - 4));
    collapse.glyph = s.collapsed ? FLMGlyphArrow : FLMGlyphArrowDown;
    collapse.text = s.collapsed ? @"▸" : @"▾";
    collapse.ink = rgb(kColors.plus);
    collapse.hint = @"Show or hide the chain panel";
    return [c->parts copy];
}

// The rows of one list as laid out, in slot order: the strip's, or Master's (its parts start with "master_").
static NSArray<FLMChainPart *> *listRows(NSArray<FLMChainPart *> *parts, int mixer, BOOL master) {
    NSMutableArray<FLMChainPart *> *rows = [NSMutableArray array];
    for (FLMChainPart *p in parts)
        if (p.kind == FLMChainRow && p.mixer == mixer && [p.identifier hasPrefix:@"master_"] == master) [rows addObject:p];
    [rows sortUsingComparator:^NSComparisonResult(FLMChainPart *a, FLMChainPart *b) { return a.slot < b.slot ? NSOrderedAscending : NSOrderedDescending; }];
    return rows;
}

int FLMChainNextShown(NSArray<FLMChainPart *> *parts, FLMChainPart *row) {
    for (FLMChainPart *p in listRows(parts, row.mixer, [row.identifier hasPrefix:@"master_"]))
        if (p.slot > row.slot) return p.slot;
    return row.slot + 1;
}

NSArray<NSNumber *> *FLMChainShownSlots(NSArray<FLMChainPart *> *parts, FLMChainPart *row) {
    return [listRows(parts, row.mixer, [row.identifier hasPrefix:@"master_"]) valueForKey:@"slot"];
}

int FLMChainInsertAt(NSArray<FLMChainPart *> *parts, int mixer, CGFloat y) {
    NSArray<FLMChainPart *> *rows = listRows(parts, mixer, mixer == 0);
    if (!rows.count || y < NSMinY(rows.firstObject.frame) - 2 || y > NSMaxY(rows.lastObject.frame) + kPitch) return -1;
    for (NSUInteger i = 0; i < rows.count; i++) {
        NSRect r = rows[i].frame;
        if (y < NSMidY(r)) return rows[i].slot;                                  // its upper half: before it
        if (y < NSMaxY(r) + 0.5) return i + 1 < rows.count ? rows[i + 1].slot : rows[i].slot + 1;  // its lower half: before the next
    }
    return rows.lastObject.slot + 1;  // under the last row: after it
}
