// The + on the track headers (header_plus.h).
#import "header_plus.h"
#import <Cocoa/Cocoa.h>
#import "fl_geometry.h"
#import "fl_native.h"
#import "fl_paint.h"
#import "fl_playlist.h"
#import "fl_theme.h"
#import "instr_menu.h"
#import "instr_rules.h"
#import "settings.h"

static void *gPanel;   // FL's header panel, as last painted
static int gHover, gPressed;

static BOOL shown(void) {
    NSDictionary *s = FLMSettings.shared.all;
    return [s[@"ableton_mode"] boolValue] && [s[@"sync.add_button"] boolValue];
}

// Window points (y up) to the header panel's pixels.
static FLMPaintRect toPanel(NSRect r, FLMPlaylistGeometry *g) {
    CGFloat k = 1 / g.scale;
    return (FLMPaintRect){(int)floor((NSMinX(r) - NSMinX(g.headers)) * k), (int)floor((NSMaxY(g.headers) - NSMaxY(r)) * k),
                          (int)ceil((NSMaxX(r) - NSMinX(g.headers)) * k), (int)ceil((NSMaxY(g.headers) - NSMinY(r)) * k)};
}

static NSRect plusOf(FLMPlaylistGeometry *g, int track) {
    return FLMHeaderPlusRect([g headerOfTrack:track], g.strip, [g lineOfTrack:track icons:YES]);
}

// The track whose + is under a pixel of the header panel (2 pixels of slack around it), 0 for none.
static int plusAt(FLMPlaylistGeometry *g, int x, int y) {
    for (NSNumber *t in g.visibleTracks) {
        NSRect p = plusOf(g, t.intValue);
        if (NSIsEmptyRect(p)) continue;
        FLMPaintRect r = toPanel(p, g);
        if (x >= r.l - 2 && x < r.r + 2 && y >= r.t - 2 && y < r.b + 2) return t.intValue;
    }
    return 0;
}

static void repaintPlus(int track) {
    FLMPlaylistGeometry *g = track > 0 && gPanel ? FLMPlaylistGeometryRead() : nil;
    NSRect p = g ? plusOf(g, track) : NSZeroRect;
    if (!NSIsEmptyRect(p)) FLMPaintInvalidate(gPanel, toPanel(NSInsetRect(p, -2, -2), g));
}

// Inside FL's paint of the header column: a translucent dark disc (readable over a long name) and the + in the theme's
// text color, brighter under the mouse.
static void painted(void *panel) {
    gPanel = panel;
    void *dib = shown() ? FLMPaintDIB(panel) : NULL;
    FLMPlaylistGeometry *g = dib ? FLMPlaylistGeometryRead() : nil;
    if (!g) return;
    uint32_t ink = FLMThemeText() & 0xFFFFFF;
    // The disc under the + is the ink's opposite: dark under a light theme's text, light under a dark one's.
    int luma = (int)((ink >> 16 & 0xFF) * 299 + (ink >> 8 & 0xFF) * 587 + (ink & 0xFF) * 114) / 1000;
    uint32_t ground = luma > 127 ? 0x000000 : 0xFFFFFF;
    for (NSNumber *t in g.visibleTracks) {
        NSRect p = plusOf(g, t.intValue);
        if (NSIsEmptyRect(p)) continue;
        FLMPaintRect r = toPanel(p, g);
        int w = r.r - r.l, bar = MAX(1, (int)lround(w / 8.0)), len = (int)lround(w * 0.6);
        int cx = r.l + w / 2, cy = r.t + (r.b - r.t) / 2;
        BOOL hot = t.intValue == gHover || t.intValue == gPressed;
        FLMPaintDisc(dib, cx, cy, 0, w / 2.0f, (hot ? 0x60000000u : 0x40000000u) | ground);
        uint32_t c = (hot ? 0xFF000000u : 0xB3000000u) | ink;
        FLMPaintFill(dib, FLMPaintRectXYWH(cx - len / 2, cy - bar / 2, len, bar), c);
        FLMPaintFill(dib, FLMPaintRectXYWH(cx - bar / 2, cy - len / 2, bar, len), c);
    }
}

BOOL FLMHeaderPlusMouseDown(void *panel, int button, uint32_t shift, int x, int y) {
    gPanel = panel;
    FLMPlaylistGeometry *g = (button == 0 || button == 1) && shown() ? FLMPlaylistGeometryRead() : nil;
    int t = g ? plusAt(g, x, y) : 0;
    if (!t) return NO;
    if (button == 1) {  // right: the +'s own menu, as FL opens its menus on the press
        NSRect p = plusOf(g, t);
        NSPoint below = [g.window convertPointToScreen:NSMakePoint(NSMinX(p), NSMinY(p) - 2)];
        FLMPlaylistSelectRepaint([NSIndexSet indexSetWithIndex:(NSUInteger)t]);
        dispatch_async(dispatch_get_main_queue(), ^{  // once FL's handler has returned
            FLMCommandPopupShow(@[@[@"Add sync track", @"add_sync_track"], @[@"Add unsync track", @"add_unsync_track"], @[@"-"],
                                  @[@"Duplicate track with clips", @"duplicate_track"], @[@"Duplicate track (empty)", @"duplicate_track_empty"]],
                                t, below);
        });
        return YES;
    }
    gPressed = t;
    repaintPlus(t);
    return YES;
}

BOOL FLMHeaderPlusMouseUp(int button, uint32_t shift, int x, int y) {
    int t = gPressed;
    if (!t) return NO;
    gPressed = 0;
    repaintPlus(t);
    FLMPlaylistGeometry *g = FLMPlaylistGeometryRead();
    if (!g || plusAt(g, x, y) != t) return YES;  // let go off the +: nothing
    NSRect p = plusOf(g, t);
    NSPoint below = [g.window convertPointToScreen:NSMakePoint(NSMinX(p), NSMinY(p) - 2)];
    FLMPlaylistSelectRepaint([NSIndexSet indexSetWithIndex:(NSUInteger)t]);
    dispatch_async(dispatch_get_main_queue(), ^{ FLMInstrumentMenuShow(t, below); });  // once FL's handler has returned
    return YES;
}

void FLMHeaderPlusHover(int x, int y) {
    FLMPlaylistGeometry *g = shown() ? FLMPlaylistGeometryRead() : nil;
    int t = g ? plusAt(g, x, y) : 0;
    if (t == gHover) return;
    int old = gHover;
    gHover = t;
    repaintPlus(old);
    repaintPlus(t);
    if (t) FLMNativeHint(@"Add an instrument to this track (right-click: add or duplicate a track)");
}

void FLMHeaderPlusStart(void) {
    FLMPlaylistOnRepaint(^(void *panel) { painted(panel); });
    [NSNotificationCenter.defaultCenter addObserverForName:FLMSettingsChanged object:nil queue:NSOperationQueue.mainQueue
                                                usingBlock:^(NSNotification *n) {
        FLMPlaylistGeometry *g = [@[@"sync.add_button", @"ableton_mode"] containsObject:n.object] ? FLMPlaylistGeometryRead() : nil;
        if (g) FLMPlaylistRepaint(g.headers);
    }];
}

NSDictionary *FLMHeaderPlusState(void) {
    NSMutableDictionary *plus = [NSMutableDictionary dictionary];
    FLMPlaylistGeometry *g = shown() ? FLMPlaylistGeometryRead() : nil;
    for (NSNumber *t in g.visibleTracks) {
        NSRect p = plusOf(g, t.intValue);
        CGFloat top = NSHeight(g.window.contentView.bounds) - NSMaxY(p);  // top-left based, as pl_geometry's rects
        if (!NSIsEmptyRect(p)) plus[t.stringValue] = @[@(NSMinX(p)), @(top), @(NSWidth(p)), @(NSHeight(p))];
    }
    return @{@"plus": plus, @"hover": @(gHover), @"pressed": @(gPressed)};
}
