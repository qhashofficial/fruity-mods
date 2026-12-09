// A Playlist track moved by dragging its header, as in Ableton. FL's header panel handlers are hooked; a left press on
// a header's name/body (not its bottom edge, where FL resizes, its mute switch or the selection strip at its right
// edge; the mod's own knobs take their presses before FL) that moves vertically past a few points is the mod's: FL sees
// no more moves, a 2-point line in the theme's text color shows the slot, and the release moves the track there as one
// step (FLMMoveTrack). A release outside the header column changes nothing. Everything else stays FL's.
#import <Cocoa/Cocoa.h>
#import "actions.h"
#import "anchors.h"
#import "fl_geometry.h"
#import "fl_paint.h"
#import "header_panel.h"
#import "header_plus.h"
#import "fl_playlist.h"
#import "fl_theme.h"
#import "hooks.h"
#import "log.h"

typedef void (*DownFn)(void *self, void *sender, int button, int shift, int x, int y);
typedef void (*MoveFn)(void *self, void *sender, int shift, int x, int y);
static DownFn origDown, origUp;
static MoveFn origMove;
static int gFrom, gSlot;  // the pressed track; the slot it would go before (0: none yet)
static CGFloat gY0;
static BOOL gClaimed, gCancelled;  // the drag is the mod's; Esc pressed during it
static NSPoint gLast;              // where the drag's last event was (window points)
static NSTimer *gScroll;
static void slotAt(FLMPlaylistGeometry *g, NSPoint p);

// Near or past the header column's top or bottom edge the list scrolls (FL's own scrollbar setter, as FL's clip drag
// scrolls), faster further past it, also while the pointer rests; the slot line follows.
static void autoScroll(void) {
    FLMPlaylistGeometry *g = gClaimed && !gCancelled ? FLMPlaylistGeometryRead() : nil;
    if (!g) return;
    CGFloat top = NSMaxY(g.headers) - 4, bottom = NSMinY(g.headers) + 4, over = gLast.y > top ? gLast.y - top : gLast.y < bottom ? gLast.y - bottom : 0;
    if (!over) return;
    double step = MIN(MAX(fabs(over) * 0.6, 2), 60) / g.scale;  // FL pixels per tick of the 60 Hz timer
    FLMPlaylistScrollBy(over > 0 ? -step : step);
    g = FLMPlaylistGeometryRead();
    if (!g) return;
    slotAt(g, gLast);
    FLMPlaylistRepaint(g.headers);
}

static void scrollTimer(BOOL on) {
    if (on && !gScroll) {
        gScroll = [NSTimer timerWithTimeInterval:1.0 / 60 repeats:YES block:^(NSTimer *t) { autoScroll(); }];
        [NSRunLoop.mainRunLoop addTimer:gScroll forMode:NSRunLoopCommonModes];
    } else if (!on && gScroll) {
        [gScroll invalidate];
        gScroll = nil;
    }
}

static BOOL isPlaylist(void *self) {
    void **playlist = FLMAnchor(@"playlist_form");
    return playlist && self == *playlist;
}

// The mouse event FL is handling (posted ones included), else where the mouse is.
static NSPoint pointer(FLMPlaylistGeometry *g) {
    NSEvent *e = NSApp.currentEvent;
    BOOL mouse = e && e.window == g.window && (e.type == NSEventTypeLeftMouseDown || e.type == NSEventTypeLeftMouseDragged || e.type == NSEventTypeLeftMouseUp);
    return mouse ? e.locationInWindow : [g.window mouseLocationOutsideOfEventStream];
}

// The track whose header holds `p`; with `body` only its name/body area.
static int headerAt(FLMPlaylistGeometry *g, NSPoint p, BOOL body) {
    for (NSNumber *t in g.visibleTracks) {
        NSRect h = [g headerOfTrack:t.intValue];
        if (!NSPointInRect(p, h)) continue;
        // An estimate: FL's resize handle is about a quarter of the row, 4 to 14 pixels as FL scales them; asking FL's
        // own scaling function would be exact.
        CGFloat handle = MIN(MAX(NSHeight(h) / 4, 4), 14) + 1;
        if (body && (p.y < NSMinY(h) + handle || p.x > NSMaxX(h) - g.strip - 2 || NSPointInRect(p, NSInsetRect([g muteOfTrack:t.intValue], -2, -2))))
            return 0;
        return t.intValue;
    }
    return 0;
}

static void slotAt(FLMPlaylistGeometry *g, NSPoint p) {
    int t = headerAt(g, p, NO);
    NSArray<NSNumber *> *rows = g.visibleTracks;
    if (!t && rows.count) {  // past the first or last visible row: drop there (Ableton, FL's clip drags)
        int first = rows.firstObject.intValue, last = rows.lastObject.intValue;
        if (p.y > NSMaxY([g headerOfTrack:first])) gSlot = first;
        else if (p.y < NSMinY([g headerOfTrack:last])) gSlot = last + 1;
        return;
    }
    if (!t) return;
    NSRect h = [g headerOfTrack:t];
    gSlot = p.y > NSMidY(h) ? t : t + 1;  // y up: the upper half goes before the track
}

static void downHook(void *self, void *sender, int button, int shift, int x, int y) {
    if (isPlaylist(self) && FLMHeaderPlusMouseDown(sender, button, (uint32_t)shift, x, y)) return;  // the header's +
    // a header knob's press
    if (isPlaylist(self) && FLMHeaderPanelMouseDown(sender, button, (uint32_t)shift, x, y)) return;
    gFrom = gSlot = 0;
    gClaimed = gCancelled = NO;
    // A press with Cmd, Ctrl, Shift or Option stays FL's: its multi-track selection.
    BOOL modified = (NSEvent.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagControl |
                                              NSEventModifierFlagShift | NSEventModifierFlagOption)) != 0;
    FLMPlaylistGeometry *g = isPlaylist(self) && button == 0 && !modified ? FLMPlaylistGeometryRead() : nil;
    if (g) {
        gFrom = headerAt(g, pointer(g), YES);
        gY0 = pointer(g).y;
    }
    origDown(self, sender, button, shift, x, y);
}

static void moveHook(void *self, void *sender, int shift, int x, int y) {
    if (isPlaylist(self) && FLMHeaderPanelMouseMove((uint32_t)shift, x, y)) return;  // a header knob's drag
    if (isPlaylist(self) && !gFrom) FLMHeaderPanelHover(x, y);
    if (isPlaylist(self) && !gFrom) FLMHeaderPlusHover(x, y);
    // The release went elsewhere (grid capture, modal, FL inactive): no left button down. FL handling a left drag event
    // counts as down, so posted test events (which leave the hardware state at 0) keep the drag.
    NSEvent *now = NSApp.currentEvent;
    BOOL down = now.type == NSEventTypeLeftMouseDragged || now.type == NSEventTypeLeftMouseDown || (NSEvent.pressedMouseButtons & 1);
    if (gFrom && !down) {
        FLMPlaylistGeometry *lost = gClaimed ? FLMPlaylistGeometryRead() : nil;
        gFrom = gSlot = 0;
        gClaimed = gCancelled = NO;
        scrollTimer(NO);
        if (lost) FLMPlaylistRepaint(lost.headers);
    }
    FLMPlaylistGeometry *g = gFrom && isPlaylist(self) ? FLMPlaylistGeometryRead() : nil;
    if (!g || (!gClaimed && fabs(pointer(g).y - gY0) < 5)) {
        origMove(self, sender, shift, x, y);
        return;
    }
    gClaimed = YES;  // FL's own drag (its selection) doesn't start, also after Esc, until the release
    gLast = pointer(g);
    scrollTimer(YES);
    if (!gCancelled) slotAt(g, gLast);
    FLMPlaylistRepaint(g.headers);
}

static void upHook(void *self, void *sender, int button, int shift, int x, int y) {
    if (isPlaylist(self) && FLMHeaderPlusMouseUp(button, (uint32_t)shift, x, y)) return;  // the header's +
    if (isPlaylist(self) && FLMHeaderPanelMouseUp(button, (uint32_t)shift, x, y)) return;  // a header knob's release
    BOOL claimed = gClaimed && isPlaylist(self);
    FLMPlaylistGeometry *g = claimed ? FLMPlaylistGeometryRead() : nil;
    int from = gFrom, slot = gSlot;
    BOOL inside = g && pointer(g).x >= NSMinX(g.headers) && pointer(g).x <= NSMaxX(g.headers);
    gFrom = gSlot = 0;
    gClaimed = gCancelled = NO;
    scrollTimer(NO);
    origUp(self, sender, button, shift, x, y);
    if (!claimed) return;
    if (g) FLMPlaylistRepaint(g.headers);
    int to = slot > from ? slot - 1 : slot;
    if (!inside || !slot || to == from) return;
    FLMLog(@"track drag: track %d to %d", from, to);
    dispatch_async(dispatch_get_main_queue(), ^{ FLMMoveTrack(from, to, nil); });  // once FL's handler has returned
}

void FLMTrackDragStart(void) {
    FLMHookMethod(@"AUTracksPanelMouseDown", @"TEventEditForm", (void *)downHook, (void **)&origDown);
    FLMHookMethod(@"AUTracksPanelMouseMove", @"TEventEditForm", (void *)moveHook, (void **)&origMove);
    FLMHookMethod(@"AUTracksPanelMouseUp", @"TEventEditForm", (void *)upHook, (void **)&origUp);
    // Esc during the drag: the line goes, the release moves nothing. Only while the mod's drag runs; FL keeps Esc
    // otherwise.
    [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown handler:^NSEvent *(NSEvent *e) {
        if (!gClaimed || e.keyCode != 53) return e;
        gCancelled = YES;
        gSlot = 0;
        FLMPlaylistGeometry *g = FLMPlaylistGeometryRead();
        if (g) FLMPlaylistRepaint(g.headers);
        FLMLog(@"track drag: cancelled (Esc)");
        return nil;
    }];
    FLMPlaylistOnRepaint(^(void *panel) {  // the slot, inside FL's paint of the header column, on FL's bitmap
        FLMPlaylistGeometry *g = gClaimed && gSlot ? FLMPlaylistGeometryRead() : nil;
        void *dib = g ? FLMPaintDIB(panel) : NULL;
        if (!dib) return;
        NSRect h = [g headerOfTrack:gSlot], above = [g headerOfTrack:gSlot - 1];
        CGFloat y = !NSIsEmptyRect(h) ? NSMaxY(h) : NSMinY(above), k = 1 / g.scale;
        int top = (int)round((NSMaxY(g.headers) - y) * k) - (int)round(k);
        FLMPaintFill(dib, FLMPaintRectXYWH(0, top, (int)round(NSWidth(g.headers) * k), (int)round(2 * k)), 0xFF000000 | FLMThemeText());
    });
}
