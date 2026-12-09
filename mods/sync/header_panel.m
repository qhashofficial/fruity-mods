// The header knobs and meters (header_panel.h): which tracks get a row, the rows laid out and painted inside FL's paint
// of the header column, the meters' fall while FL is stopped, and the knob gestures from FL's header mouse handlers.
#import "header_panel.h"
#import <Cocoa/Cocoa.h>
#import <QuartzCore/QuartzCore.h>
#import "ableton.h"
#import "bridge.h"
#import "dev.h"
#import "fl_native.h"
#import "fl_events.h"
#import "fl_geometry.h"
#import "fl_mixer.h"
#import "fl_paint.h"
#import "hooks.h"
#import "fl_playlist.h"
#import "fl_theme.h"
#import "fl_undo.h"
#import "header_view.h"
#import "log.h"
#import "actions.h"
#import "anchors.h"
#import "model.h"
#import "overlay_layout.h"
#import "settings.h"
#import "menu.h"

static BOOL gStarted;
static FLMHeaderView *gView;         // the rows' layout and paint, in FL's header paint
static FLMModel *gModel;             // the rows' tracks, read again when FL's history or view moved
static uint64_t gSerial;             // FL's newest entry at that read
static FLMWatchMark gMark;           // FL's resets and arrangement at that read (a change of either: read again)
static BOOL gStale = YES;            // read the model at the next placement
static NSDictionary<NSNumber *, NSString *> *gShown;  // what each shown row draws, by track, to repaint only on a change
static NSRect gFrame;                // the header column in the Playlist's window, as last laid out
static NSString *gHidden = @"not placed yet";  // why nothing is drawn, nil while the rows are drawn
static BOOL gPainting;               // inside FL's header paint: nothing is invalidated there
static NSTimer *gMeterTimer;         // 30 Hz while FL is stopped and the meters show: FL's strip repaint for the meters' fall
static int gHoverHeader;             // the header under the mouse: a row without room shows its knobs only then
static double gMeterMs;              // dev: main-thread time spent in the meter timer since the start

static BOOL setting(NSString *key) { return [FLMSettings.shared.all[key] boolValue]; }

BOOL FLMHeaderPanelActive(void) { return gStarted && (setting(@"header_knobs") || setting(@"track_meters") || setting(@"unsync_mark")); }

static void *headerPanel(void) {
    void **form = FLMAnchor(@"playlist_form");
    NSInteger off = FLMAnchorField(@"form_tracks_panel");
    return form && *form && off >= 0 ? *(void **)((uint8_t *)*form + off) : NULL;
}

// The column's points (window coordinates, y up) to the header panel's pixels.
static FLMPaintRect panelPixels(NSRect inWindow, FLMPlaylistGeometry *g) {
    CGFloat k = 1 / g.scale;
    return (FLMPaintRect){(int)floor((NSMinX(inWindow) - NSMinX(g.headers)) * k), (int)floor((NSMaxY(g.headers) - NSMaxY(inWindow)) * k),
                          (int)ceil((NSMaxX(inWindow) - NSMinX(g.headers)) * k), (int)ceil((NSMaxY(g.headers) - NSMinY(inWindow)) * k)};
}

// FL paints those headers (window coordinates) again in its next pass, the rows on them. Never inside FL's paint.
static void repaint(NSRect inWindow) {
    FLMPlaylistGeometry *g = NSIsEmptyRect(inWindow) || gPainting ? nil : FLMPlaylistGeometryRead();
    if (g) FLMPaintInvalidate(headerPanel(), panelPixels(NSIntersectionRect(inWindow, g.headers), g));
}

// FL's meters fall back once FL stops: FL repaints its strip column on every UI tick while it plays, so the timer runs
// only while FL is stopped, and asks for FL's strip repaint only while a shown row's peaks move.
static NSArray *peaks(void) {
    NSMutableArray *out = [NSMutableArray array];
    for (FLMHeaderRow *row in gView.rows) {
        float l = 0, r = 0;
        if (!row.unsync && !row.ownMeter && FLMMixerPeaks(row.mixer, &l, &r)) [out addObject:@[@(isfinite(l) ? l : 0), @(isfinite(r) ? r : 0)]];
    }
    return out;
}

static void meters(BOOL run) {
    if (!run || !gView.meters || !gView.stripMeters || FLMNativePlaying() == 1 || FLMQuitting()) {
        [gMeterTimer invalidate];
        gMeterTimer = nil;
        return;
    }
    if (gMeterTimer) return;
    __block NSArray *last;
    gMeterTimer = [NSTimer timerWithTimeInterval:1.0 / 30 repeats:YES block:^(NSTimer *t) {
        CFTimeInterval time = CACurrentMediaTime();
        if (FLMNativePlaying() == 1) {  // FL's own tick repaints the strips now
            meters(NO);
            return;
        }
        NSArray *now = peaks();
        if (![now isEqual:last]) FLMPaintHeaderStrips();
        last = now;
        gMeterMs += (CACurrentMediaTime() - time) * 1000;
    }];
    [NSRunLoop.mainRunLoop addTimer:gMeterTimer forMode:NSDefaultRunLoopMode];  // not while FL runs a menu or a modal loop
}

static void hide(NSString *why) {
    meters(NO);
    if (!gHidden) repaint(gFrame);  // FL paints the column again, without the rows
    if (![why isEqual:gHidden]) FLMLogDebug(@"headers: out of sight (%@)", why);
    gHidden = why;
    gShown = nil;
}

static void makeView(void) {
    gView = [FLMHeaderView new];
    float l, r;
    gView.meters = FLMMixerPeaks(0, &l, &r);  // the anchor resolved
}

// The mixer track a header's knobs and meter drive: in Sync mode track N's strip (FLMTrackStrip: its insert N, empty or
// not; a bus track's own strip), with Sync off only the one FL itself links the track to (Audio or Instrument track
// mode): a free track plays wherever its clips' channels route, so it gets none. -1: none.
static int headerStrip(FLMModel *model, int track, BOOL sync) {
    int mode = [model track:track].mode;
    return sync ? FLMTrackStrip(model, track, YES) : mode == 1 || mode == 3 ? FLMTrackStrip(model, track, NO) : -1;
}

// A group's parent: the next track is grouped under it.
static BOOL isParent(int track) { return [gModel track:track + 1].parent == track; }

// The rows for FL's visible tracks that have a mixer track by that rule, in the column's points. FL clips and covers
// them itself (they are drawn inside its paint).
static NSArray<FLMHeaderRow *> *rowsFor(FLMPlaylistGeometry *g) {
    NSIndexSet *selection = FLMPlaylistSelection(), *muted = FLMPlaylistMuted();  // read here: neither makes a history entry
    BOOL sync = setting(@"ableton_mode"), marks = setting(@"unsync_mark");
    NSMutableArray *rows = [NSMutableArray array];
    for (NSNumber *n in g.visibleTracks) {
        int strip = headerStrip(gModel, n.intValue, sync);
        BOOL unsync = strip < 1 && sync && marks && [gModel track:n.intValue].unsync;  // its mark instead of a meter
        if (strip < 1 && !unsync) continue;
        NSRect h = [g headerOfTrack:n.intValue];
        if (NSIsEmptyRect(h)) continue;
        FLMHeaderRow *row = [FLMHeaderRow new];
        row.track = n.intValue;
        row.mixer = MAX(strip, 0);
        row.header = NSOffsetRect(h, -NSMinX(g.headers), -NSMinY(g.headers));
        row.strip = g.strip;
        if ((row.unsync = unsync)) {  // no knobs, no meter
            [rows addObject:row];
            continue;
        }
        // The name line stays FL's: the controls go on the lower line's free span, FL's "…", icon and buttons left
        // clear, as small as they must be (FLMHeaderLineLayout). A group's parent keeps its own rule: three knobs of
        // 9 pt or more there, else they show over its icon's place only while the mouse is over its header; so does
        // any other row without room for even two of the smallest knobs.
        int mode = [gModel track:n.intValue].mode;
        row.ownMeter = (mode == 1 && FLMPaintHeaderMeters(YES)) || (mode == 3 && FLMPaintHeaderMeters(NO));  // FL meters it
        row.strip = g.strip;
        row.selected = [selection containsIndex:(NSUInteger)n.intValue];
        row.muted = [muted containsIndex:(NSUInteger)n.intValue];
        NSRect line = [g lineOfTrack:n.intValue icons:YES];
        FLMHeaderRects fit = FLMHeaderLineLayout(line, NO);
        if (isParent(n.intValue) ? NSWidth(fit.stereo) < 9 : NSIsEmptyRect(fit.volume))
            line = n.intValue == gHoverHeader ? [g lineOfTrack:n.intValue icons:NO] : NSZeroRect;
        row.line = NSIsEmptyRect(line) ? NSZeroRect : NSOffsetRect(line, -NSMinX(g.headers), -NSMinY(g.headers));
        row.volume = FLMEventGet(FLMEventMixer(strip, FLMMixerVolume));
        row.pan = FLMEventGet(FLMEventMixer(strip, FLMMixerPan));
        row.stereo = FLMEventGet(FLMEventMixer(strip, FLMMixerStereo));
        [rows addObject:row];
    }
    return rows;
}

// What a row draws: its place, controls, values and looks.
static NSString *rowPrint(FLMHeaderRow *r) {
    return [NSString stringWithFormat:@"%d:%@:%@:%.4f:%.4f:%.4f:%d:%.1f:%d:%d:%d", r.mixer, NSStringFromRect(r.header), NSStringFromRect(r.line),
                                      r.volume, r.pan, r.stereo, r.ownMeter, r.strip, r.selected, r.muted, r.unsync];
}

static BOOL modelStale(void) {
    return gStale || !gModel || FLMUndoNewestSerial() != gSerial || !FLMOverlayStateValid(gMark, FLMAbletonMark());
}

// The rows on FL's header column of `g`. Returns the headers (window coordinates) of the rows whose look changed, where
// they were and where they are: FL paints them again.
static NSRect show(FLMPlaylistGeometry *g, NSArray<FLMHeaderRow *> *rows) {
    NSRect was = gFrame;
    gFrame = g.headers;
    NSMutableDictionary<NSNumber *, NSString *> *shown = [NSMutableDictionary dictionary];
    for (FLMHeaderRow *r in rows) shown[@(r.track)] = rowPrint(r);
    NSArray<FLMHeaderRow *> *before = gView.rows;
    gView.rows = rows;
    if ([shown isEqual:gShown]) return NSZeroRect;
    NSRect changed = NSZeroRect;
    for (FLMHeaderRow *r in before)
        if (![gShown[@(r.track)] isEqual:shown[@(r.track)]]) changed = NSUnionRect(changed, NSOffsetRect(r.header, NSMinX(was), NSMinY(was)));
    for (FLMHeaderRow *r in rows)
        if (![gShown[@(r.track)] isEqual:shown[@(r.track)]]) changed = NSUnionRect(changed, NSOffsetRect(r.header, NSMinX(gFrame), NSMinY(gFrame)));
    gShown = shown;
    return changed;
}

static BOOL gPlaceAsked;

// A whole placement on the next run-loop turn, at most one asked at a time.
static void placeLater(void) {
    if (gPlaceAsked) return;
    gPlaceAsked = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        gPlaceAsked = NO;
        FLMHeaderPanelPlace();
    });
}

// The mouse left the header column: a hover-only row hides its knobs again (checked on placements; FL's header sends no
// leave of its own to the mod).
static void hoverGone(FLMPlaylistGeometry *g) {
    if (!gHoverHeader) return;
    NSPoint p = [g.window mouseLocationOutsideOfEventStream];
    if (!NSPointInRect(p, g.headers) || !FLMPlaylistHitPoint(g.window, p)) gHoverHeader = 0;
}

void FLMHeaderPanelPlace(void) {
    if (!gStarted || gPainting) return;
    CFTimeInterval t0 = CACurrentMediaTime();
    if (!FLMHeaderPanelActive()) {
        hide(@"setting off");
        return;
    }
    FLMPlaylistGeometry *g = FLMPlaylistGeometryRead();
    if (!g) {
        hide(@"no Playlist geometry");
        return;
    }
    BOOL read = modelStale();
    if (read) {
        gModel = FLMModelReadRecent();
        gSerial = FLMUndoNewestSerial();
        gMark = FLMAbletonMark();
        gStale = NO;
    }
    if (!gModel) {
        hide(@"FL's Playlist can't be read");
        return;
    }
    if (!gView) makeView();
    BOOL knobs = setting(@"header_knobs"), stripMeters = setting(@"track_meters");
    if (gView.knobs != knobs || gView.stripMeters != stripMeters) {
        gView.knobs = knobs;
        gView.stripMeters = stripMeters;
        gShown = nil;
        repaint(g.headers);  // laid out again for them, FL paints the column with them
    }
    hoverGone(g);
    NSArray<FLMHeaderRow *> *rows = rowsFor(g);
    if (!rows.count) {
        hide(@"no row");
        return;
    }
    NSRect changed = show(g, rows);
    if (gHidden) {
        FLMLogDebug(@"headers: shown on %@ in window %ld", NSStringFromRect(gFrame), (long)g.window.windowNumber);
        gHidden = nil;
        changed = g.headers;
    }
    repaint(changed);
    meters(YES);
    FLMLogDebug(@"headers: %lu rows in %.2f ms%@", (unsigned long)rows.count, (CACurrentMediaTime() - t0) * 1000, read ? @" (model read)" : @"");
}

// FL painted its header column (a scroll, a zoom, a resize, a repaint the rows asked for, its meter tick): inside that
// paint the rows follow FL's live geometry and are drawn on FL's own bitmap with FL's functions, under FL's clip, so
// they are part of the frame FL shows. The model as last read (no read during FL's paint); a new read, or the rows
// shown or hidden, is a whole placement right after.
static void painted(void *panel) {
    if (!FLMHeaderPanelActive() || gPainting || gHidden || !gView) return;  // shown again by a placement (ticks, settings)
    void *dib = FLMPaintDIB(panel);
    FLMPlaylistGeometry *g = dib ? FLMPlaylistGeometryRead() : nil;
    if (!g) return;
    gPainting = YES;
    CGFloat k = 1 / g.scale;
    FLMPaintRect clip = FLMPaintClip(dib);
    // FL's meter tick repaints only its strip column: the meters alone, on the rows as last laid out.
    BOOL metersOnly = clip.l >= (int)floor((NSWidth(g.headers) - g.strip) * k);
    NSRect changed = metersOnly ? NSZeroRect : show(g, rowsFor(g));
    [gView paintPanel:panel dib:dib pixels:k height:NSHeight(g.headers) metersOnly:metersOnly];
    gPainting = NO;
    // A row whose look changed inside this paint was drawn only where FL paints now: FL paints those headers whole
    // next.
    FLMPaintRect c = NSIsEmptyRect(changed) ? clip : panelPixels(changed, g);
    if (c.l < clip.l || c.t < clip.t || c.r > clip.r || c.b > clip.b) dispatch_async(dispatch_get_main_queue(), ^{ repaint(changed); });
    if (modelStale()) placeLater();
}

void FLMHeaderPanelTick(void) {
    gStale = YES;
    FLMHeaderPanelPlace();
}

// ---- knob gestures, through FL's own header mouse handlers ----

static uint32_t knobEvent(FLMHeaderRow *row, FLMHeaderPart part) {
    return FLMEventMixer(row.mixer, part == FLMPartVolume ? FLMMixerVolume : part == FLMPartPan ? FLMMixerPan : FLMMixerStereo);
}

static double knobValue(FLMHeaderRow *row, FLMHeaderPart part) {
    return part == FLMPartVolume ? row.volume : part == FLMPartPan ? row.pan : row.stereo;
}

static NSString *partName(FLMHeaderPart part) { return part == FLMPartVolume ? @"volume" : part == FLMPartPan ? @"pan" : @"stereo"; }

// The shown row and knob at a pixel of FL's header panel; nil off a drawn knob.
static FLMHeaderRow *knobAt(int x, int y, FLMHeaderPart *part) {
    FLMPlaylistGeometry *g = gHidden || !gView ? nil : FLMPlaylistGeometryRead();
    if (!g) return nil;
    FLMHeaderPart found = FLMPartNone;
    FLMHeaderRow *row = [gView rowAt:NSMakePoint(x * g.scale, NSHeight(g.headers) - y * g.scale) part:&found];
    if (found != FLMPartVolume && found != FLMPartPan && found != FLMPartStereo) return nil;
    *part = found;
    return row;
}

static void setDefault(uint32_t event, FLMHeaderPart part, int track) {
    if (!FLMEventGestureBegin(event)) return;  // NO while a mod action's undo group is open: nothing written
    FLMEventGestureSet(FLMKnobDefault(part));
    FLMEventGestureEnd();
    FLMLogDebug(@"knob: track %d %@ to its default", track, partName(part));
    FLMHeaderPanelPlace();
}

// The press on a knob, from FL's header handlers. One gesture, so one FL entry, per press: the first drag that moves
// begins it, each drag sets the value from the press's and the drag summed so far (Command: fine; pressing or letting
// go of Command sums again from the value reached), the release or a lost release ends it. A double-click or Option
// sets the default at the release, in a gesture of its own. Right: FL's own knob menu for the knob's event.
static struct {
    BOOL on, reset, fine, open;
    uint32_t event;
    FLMHeaderPart part;
    int track, drags, lastY;
    double base;
    CGFloat dy;
    void *panel;
} gPress;

static void pressEnd(BOOL released) {
    if (!gPress.on) return;
    gPress.on = NO;
    FLMPaintCapture(gPress.panel, NO);
    if (gPress.reset) {
        if (released) setDefault(gPress.event, gPress.part, gPress.track);
        return;
    }
    if (!gPress.open) return;
    FLMEventGestureEnd();
    FLMLogDebug(@"knob: track %d %@ to %.3f in %d drags%@", gPress.track, partName(gPress.part), FLMEventGet(gPress.event), gPress.drags,
                released ? @"" : @" (no release)");
    FLMHeaderPanelPlace();
}

BOOL FLMHeaderPanelMouseDown(void *panel, int button, uint32_t shift, int x, int y) {
    if (gPress.on) pressEnd(NO);
    FLMHeaderPart part;
    FLMHeaderRow *row = FLMHeaderPanelActive() && (button == 0 || button == 1) ? knobAt(x, y, &part) : nil;
    if (!row) return NO;
    uint32_t event = knobEvent(row, part);
    if (button == 1) {
        NSPoint at = NSEvent.mouseLocation;
        FLMPaintKnobLook look = part == FLMPartVolume ? FLMKnobVolume : FLMKnobPan;
        dispatch_async(dispatch_get_main_queue(), ^{  // FL's menu loop once FL's press handler returned
            if (!FLMPaintKnobMenu(look, event, at)) FLMHint(@"FL's knob menu isn't available");
            FLMHeaderPanelPlace();
        });
        return YES;
    }
    gPress.on = YES;
    gPress.reset = (shift & (FLMShiftDouble | FLMShiftAlt)) != 0;
    gPress.fine = gPress.open = NO;
    gPress.event = event;
    gPress.part = part;
    gPress.track = row.track;
    gPress.drags = 0;
    gPress.lastY = y;
    gPress.base = knobValue(row, part);
    gPress.dy = 0;
    gPress.panel = panel;
    FLMPaintCapture(panel, YES);  // the drag goes on above and below the header column
    return YES;
}

BOOL FLMHeaderPanelMouseMove(uint32_t shift, int x, int y) {
    if (!gPress.on) return NO;
    NSEvent *e = NSApp.currentEvent;
    if (e.type == NSEventTypeMouseMoved) {  // a move without the button: the release went elsewhere
        pressEnd(NO);
        return YES;
    }
    if (gPress.reset) return YES;
    // Up is positive: the mouse's own movement, which goes on at the screen's edge; else FL's pixels.
    FLMPlaylistGeometry *g = FLMPlaylistGeometryRead();
    CGFloat d = e.type == NSEventTypeLeftMouseDragged && e.deltaY != 0 ? -e.deltaY : (gPress.lastY - y) * (g ? g.scale : 0.5);
    gPress.lastY = y;
    BOOL fine = (shift & FLMShiftCommand) != 0;
    if (fine != gPress.fine) {
        gPress.base = FLMKnobDrag(gPress.base, gPress.dy, gPress.fine);
        gPress.dy = 0;
        gPress.fine = fine;
    }
    gPress.dy += d;
    // FLMEventGestureBegin answers NO while a mod action's undo group is open: the drag writes nothing then.
    if (!gPress.open && (gPress.dy == 0 || !(gPress.open = FLMEventGestureBegin(gPress.event)))) return YES;
    FLMEventGestureSet(FLMKnobDrag(gPress.base, gPress.dy, gPress.fine));
    gPress.drags++;
    FLMHeaderPanelPlace();  // FL paints the knob again with the new value
    return YES;
}

BOOL FLMHeaderPanelMouseUp(int button, uint32_t shift, int x, int y) {
    if (!gPress.on) return NO;
    pressEnd(YES);
    return YES;
}

// The value in FL's hint bar when the mouse comes onto a knob, once per knob, never while a press is held.
static int gHoverTrack;
static FLMHeaderPart gHoverPart;

void FLMHeaderPanelHover(int x, int y) {
    if (gPress.on || !gView || gHidden) return;
    FLMPlaylistGeometry *g = FLMPlaylistGeometryRead();
    int over = 0;
    for (FLMHeaderRow *row in g ? gView.rows : @[])
        if (NSPointInRect(NSMakePoint(x * g.scale, NSHeight(g.headers) - y * g.scale), row.header)) over = row.track;
    if (over != gHoverHeader) {  // a row without room shows its knobs while the mouse is over its header
        gHoverHeader = over;
        placeLater();
    }
    FLMHeaderPart part = FLMPartNone;
    FLMHeaderRow *row = FLMHeaderPanelActive() ? knobAt(x, y, &part) : nil;
    int track = row ? row.track : 0;
    if (track == gHoverTrack && part == gHoverPart) return;
    gHoverTrack = track;
    gHoverPart = row ? part : FLMPartNone;
    NSDictionary *r = row ? FLMNativeEventText(knobEvent(row, part)) : nil;
    if ([r[@"name"] length]) FLMHint([NSString stringWithFormat:@"%@: %@", r[@"name"], r[@"text"]]);
}

// ---- dev ----

static id topLeft(NSRect r) {
    NSView *content = FLMPlaylistFormView().window.contentView;
    if (NSIsEmptyRect(r) || !content) return NSNull.null;
    CGFloat h = NSHeight(content.frame);
    return @[@(round(NSMinX(r) * 100) / 100), @(round((h - NSMaxY(r)) * 100) / 100), @(round(NSWidth(r) * 100) / 100),
             @(round(NSHeight(r) * 100) / 100)];
}

static NSDictionary *state(void) {
    NSMutableArray *rows = [NSMutableArray array];
    FLMPlaylistGeometry *g = FLMPlaylistGeometryRead();
    for (FLMHeaderRow *r in (gHidden ? @[] : gView.rows)) {
        FLMHeaderRects parts = [gView rectsOf:r];
        NSRect (^win)(NSRect) = ^NSRect(NSRect v) { return NSIsEmptyRect(v) ? v : NSOffsetRect(v, NSMinX(gFrame), NSMinY(gFrame)); };
        float l = 0, rr = 0;
        BOOL peak = !r.unsync && !r.ownMeter && FLMMixerPeaks(r.mixer, &l, &rr);
        NSRect hoverLine = g ? [g lineOfTrack:r.track icons:YES] : NSZeroRect;
        [rows addObject:@{@"track": @(r.track), @"mixer": @(r.mixer), @"header": topLeft(win(r.header)), @"line": topLeft(win(r.line)),
                          @"hover_only": @(r.track == gHoverHeader && !NSEqualRects(win(r.line), hoverLine)),
                          @"volume": @(r.volume), @"pan": @(r.pan), @"stereo": @(r.stereo), @"strip": @(r.strip),
                          @"peak": peak && isfinite(l) && isfinite(rr) ? @[@(l), @(rr)] : NSNull.null, @"own_meter": @(r.ownMeter),
                          @"selected": @(r.selected), @"muted": @(r.muted), @"unsync": @(r.unsync),
                          @"parts": @{@"volume": topLeft(win(parts.volume)), @"pan": topLeft(win(parts.pan)), @"stereo": topLeft(win(parts.stereo))}}];
    }
    NSMutableDictionary *strips = [NSMutableDictionary dictionary];  // every visible track's strip, -1: none
    BOOL sync = [FLMSettings.shared.all[@"ableton_mode"] boolValue];
    for (NSNumber *n in (gModel ? g.visibleTracks : @[])) strips[n.stringValue] = @(headerStrip(gModel, n.intValue, sync));
    return @{@"visible": @(!gHidden), @"hidden_because": gHidden ?: NSNull.null, @"strips": strips,
             @"meters": @(gView.meters), @"meter_timer": @(gMeterTimer != nil), @"knobs": @(gView.knobs),
             @"strip_meters": @(gView.stripMeters), @"meter_ms": @(gMeterMs), @"native": @YES,
             @"window": @(g.window.windowNumber), @"frame": gHidden ? NSNull.null : topLeft(gFrame), @"rows": rows};
}

// A knob gesture through the same functions FL's header handlers call, in the header panel's pixels: {"track", "part",
// "to" or "dy" (points up), "steps", "pause_ms", "fine", "reset", "abandon", "hover"}.
static void devSteps(NSArray<NSNumber *> *ys, NSUInteger i, uint32_t shift, int x, double pause, BOOL abandon, dispatch_block_t done) {
    if (i == ys.count) {
        if (!abandon) FLMHeaderPanelMouseUp(0, shift, x, ys.count ? ys.lastObject.intValue : gPress.lastY);
        else gPress.on ? pressEnd(NO) : (void)0;
        done();
        return;
    }
    FLMHeaderPanelMouseMove(shift, x, ys[i].intValue);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(pause * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        devSteps(ys, i + 1, shift, x, pause, abandon, done);
    });
}

static void devKnob(NSDictionary *a, FLMReply reply) {
    gHoverHeader = [a[@"track"] intValue];  // as the mouse over that header: a row without room shows its knobs then
    FLMHeaderPanelPlace();
    FLMHeaderPart part = [a[@"part"] isEqual:@"pan"] ? FLMPartPan : [a[@"part"] isEqual:@"stereo"] ? FLMPartStereo : FLMPartVolume;
    FLMHeaderRow *row = nil;
    for (FLMHeaderRow *r in (gHidden ? @[] : gView.rows))
        if (r.track == [a[@"track"] intValue]) row = r;
    FLMHeaderRects parts = row ? [gView rectsOf:row] : (FLMHeaderRects){0};
    NSRect knob = part == FLMPartVolume ? parts.volume : part == FLMPartPan ? parts.pan : parts.stereo;
    FLMPlaylistGeometry *g = FLMPlaylistGeometryRead();
    if (!row || NSIsEmptyRect(knob) || !g) {
        reply(nil, [NSString stringWithFormat:@"no %@ knob shown on track %@", partName(part), a[@"track"]]);
        return;
    }
    int x = (int)round(NSMidX(knob) / g.scale), y = (int)round((NSHeight(g.headers) - NSMidY(knob)) / g.scale);
    uint32_t event = knobEvent(row, part);
    NSDictionary *(^result)(void) = ^NSDictionary * {
        return @{@"value": @(FLMEventGet(event)), @"raw": @(FLMEventRaw(event)), @"event": @(event), @"mixer": @(row.mixer), @"x": @(x), @"y": @(y)};
    };
    if ([a[@"hover"] boolValue]) {
        gHoverTrack = 0;
        gHoverPart = FLMPartNone;
        FLMHeaderPanelHover(x, y);
        dispatch_async(dispatch_get_main_queue(), ^{  // FL's hint bar read once the mod's hint is in
            NSMutableDictionary *out = [result() mutableCopy];
            out[@"hint"] = FLMNativeHintText() ?: NSNull.null;
            reply(out, nil);
        });
        return;
    }
    BOOL fine = [a[@"fine"] boolValue], reset = [a[@"reset"] boolValue];
    uint32_t shift = (fine ? FLMShiftCommand : 0) | (reset ? FLMShiftDouble : 0);
    if (!FLMHeaderPanelMouseDown(headerPanel(), 0, shift, x, y)) {
        reply(nil, @"the knob didn't take the press");
        return;
    }
    double start = knobValue(row, part);
    int steps = reset ? 0 : MAX([a[@"steps"] intValue], 0);
    CGFloat total = a[@"dy"] ? [a[@"dy"] doubleValue] : ([a[@"to"] doubleValue] - start) * (fine ? 2000 : 200);
    NSMutableArray *ys = [NSMutableArray array];
    for (int i = 1; i <= steps; i++) [ys addObject:@(y - (int)lround(total * i / steps / g.scale))];
    devSteps(ys, 0, shift, x, [a[@"pause_ms"] doubleValue] / 1000, [a[@"abandon"] boolValue], ^{ reply(result(), nil); });
}

void FLMHeaderPanelStart(void) {
    gStarted = YES;
    FLMPaintStart();
    [NSNotificationCenter.defaultCenter addObserverForName:FLMFLQuits object:nil queue:nil usingBlock:^(NSNotification *n) {
        meters(NO);  // no read of FL's freed objects on the way out
        FLMLog(@"headers: FL quits: the meter timer stopped");
    }];
    FLMDevRegister(@"headers", ^(NSDictionary *a, FLMReply reply) {
        FLMHeaderPanelPlace();
        reply(state(), nil);
    });
    FLMDevRegister(@"knob", ^(NSDictionary *a, FLMReply reply) { devKnob(a, reply); });
    FLMPlaylistOnRepaint(^(void *panel) { painted(panel); });
    FLMUndoOnTravel(^{ FLMHeaderPanelTick(); });  // after an undo or redo: read again, nothing written
    for (NSString *name in @[FLMMixerDirty, FLMControlsDirty])
        [NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:nil
                                                    usingBlock:^(NSNotification *n) { FLMHeaderPanelPlace(); }];
    // No AppKit before FL's main has made its own NSApplication subclass: the main queue runs after.
    dispatch_async(dispatch_get_main_queue(), ^{
        [NSNotificationCenter.defaultCenter addObserverForName:FLMSettingsChanged object:nil queue:nil
                                                    usingBlock:^(NSNotification *n) { FLMHeaderPanelPlace(); }];
        [NSNotificationCenter.defaultCenter addObserverForName:FLMThemeChanged object:nil queue:nil
                                                    usingBlock:^(NSNotification *n) { repaint(gFrame); }];
    });
}
