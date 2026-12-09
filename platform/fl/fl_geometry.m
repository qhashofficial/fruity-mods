// The Playlist's layout read from FL's form, controls and track records (fl_geometry.h), and the hook on FL's paint of
// its header column.
#import "fl_geometry.h"
#import <objc/message.h>
#import <objc/runtime.h>
#import "anchors.h"
#import "hooks.h"
#import "log.h"

typedef void *(*ArrangementFn)(void);

static NSView *gForm;   // FL's Playlist form view
static void *gHandle;   // the form's handle gForm was found for

NSView *FLMPlaylistFormView(void) {
    void **form = FLMAnchor(@"playlist_form");
    NSInteger off = FLMAnchorField(@"control_handle");
    void *handle = form && *form && off >= 0 ? *(void **)((uint8_t *)*form + off) : NULL;
    if (!handle) return nil;
    if (handle == gHandle && gForm) return gForm;  // the same handle: the same view (never read through a cached view)
    gForm = FLMControlView(*form);
    gHandle = gForm ? handle : NULL;
    if (gForm) FLMLogDebug(@"geometry: the Playlist is %@ in window %ld", FLMControlName(gForm), (long)gForm.window.windowNumber);
    return gForm;
}

NSRect FLMGeometryToWindow(NSRect r, CGFloat scale, NSRect form) {
    return NSMakeRect(NSMinX(form) + NSMinX(r) * scale, NSMaxY(form) - NSMaxY(r) * scale, NSWidth(r) * scale, NSHeight(r) * scale);
}

@interface FLMPlaylistGeometry ()
@property (readwrite) NSWindow *window;
@property (readwrite) NSRect headers, grid, ruler;
@property (readwrite) CGFloat strip;
@property (readwrite) double pointsPerTick;
@property (readwrite) CGFloat scale;
@property (readwrite) int ppq, songEnd;
@property CGFloat x0;                                         // the window x of tick 0
@property NSArray<NSNumber *> *order;                         // visible tracks, top down
@property NSDictionary<NSNumber *, NSValue *> *headerRects;   // visible track -> its header
@property NSDictionary<NSNumber *, NSValue *> *mutes;         // visible track -> its mute switch, when FL drew one
@property NSDictionary<NSNumber *, NSArray<NSValue *> *> *lines;  // visible track -> @[free lower line, the same with the icon's place]
@end

@implementation FLMPlaylistGeometry

- (NSRect)headerOfTrack:(int)track {
    NSValue *v = self.headerRects[@(track)];
    return v ? v.rectValue : NSZeroRect;
}

- (NSRect)rowOfTrack:(int)track {
    NSRect h = [self headerOfTrack:track];
    return NSIsEmptyRect(h) ? NSZeroRect : NSMakeRect(NSMinX(self.grid), NSMinY(h), NSWidth(self.grid), NSHeight(h));
}

- (NSRect)lineOfTrack:(int)track icons:(BOOL)icons {
    NSArray<NSValue *> *v = self.lines[@(track)];
    return v ? v[icons ? 0 : 1].rectValue : NSZeroRect;
}

- (NSRect)muteOfTrack:(int)track {
    NSValue *v = self.mutes[@(track)];
    return v ? v.rectValue : NSZeroRect;
}

- (int)trackAtY:(CGFloat)y {
    for (NSNumber *t in self.order) {
        NSRect h = self.headerRects[t].rectValue;
        if (y >= NSMinY(h) && y < NSMaxY(h)) return t.intValue;
    }
    return 0;
}

- (CGFloat)xOfTick:(double)tick { return self.x0 + tick * self.pointsPerTick; }
- (double)tickAtX:(CGFloat)x { return self.pointsPerTick > 0 ? (x - self.x0) / self.pointsPerTick : 0; }
- (NSArray<NSNumber *> *)visibleTracks { return self.order; }

@end

static int i32(const void *p, NSNumber *off) { return *(const int *)((const uint8_t *)p + off.integerValue); }
static void *ptr(const void *p, NSNumber *off) { return *(void *const *)((const uint8_t *)p + off.integerValue); }

// A panel's rectangle in the form (FL pixels, origin top left): its Left and Top and its parents' up to the form.
static BOOL panelRect(void *panel, void *form, NSDictionary<NSString *, NSNumber *> *f, NSRect *out) {
    CGFloat x = 0, y = 0;
    void *c = panel;
    for (int depth = 0; c && c != form; depth++) {
        if (depth > 8) return NO;
        x += i32(c, f[@"control_left"]);
        y += i32(c, f[@"control_top"]);
        c = ptr(c, f[@"control_parent"]);
    }
    if (!c) return NO;
    *out = NSMakeRect(x, y, i32(panel, f[@"control_width"]), i32(panel, f[@"control_height"]));
    return YES;
}

FLMPlaylistGeometry *FLMPlaylistGeometryRead(void) {
    NSDictionary<NSString *, NSNumber *> *f = FLMAnchorFields(@[
        @"control_left", @"control_top", @"control_parent", @"control_width", @"control_height", @"form_event_panel",
        @"form_tracks_panel", @"form_time_panel", @"form_mode", @"form_px_per_tick", @"form_scroll_x", @"form_song_end", @"form_header_strip",
        @"panel_scroll_y", @"track_record_base", @"playlist_track_stride", @"track_top", @"track_height", @"track_header_rect", @"track_mute_rect", @"track_icon", @"track_button_rect"]);
    void **formp = FLMAnchor(@"playlist_form");
    int *ppq = FLMAnchor(@"ppq");
    ArrangementFn arrangement = FLMAnchor(@"playlist_current_arrangement");
    NSView *view = FLMPlaylistFormView();
    void *form = formp ? *formp : NULL;
    if (!f || !form || !ppq || !arrangement || !view || i32(form, f[@"form_mode"]) != 2) return nil;
    NSWindow *window = view.window;
    if (!window.visible || window.miniaturized || view.hiddenOrHasHiddenAncestor) return nil;
    void *grid = ptr(form, f[@"form_event_panel"]), *heads = ptr(form, f[@"form_tracks_panel"]), *time = ptr(form, f[@"form_time_panel"]);
    uint8_t *arr = arrangement();
    int formWidth = i32(form, f[@"control_width"]);
    NSRect h, g, t;
    if (!grid || !heads || !time || !arr || formWidth <= 0 || !panelRect(heads, form, f, &h) || !panelRect(grid, form, f, &g) ||
        !panelRect(time, form, f, &t))
        return nil;
    NSRect inWindow = [view convertRect:view.bounds toView:nil];
    CGFloat scale = NSWidth(inWindow) / formWidth;  // the form's view spans the whole form
    FLMPlaylistGeometry *geo = [FLMPlaylistGeometry new];
    geo.window = window;
    geo.scale = scale;
    geo.headers = FLMGeometryToWindow(h, scale, inWindow);
    geo.grid = FLMGeometryToWindow(g, scale, inWindow);
    geo.ruler = FLMGeometryToWindow(t, scale, inWindow);
    geo.strip = i32(form, f[@"form_header_strip"]) * scale;
    geo.ppq = *ppq;
    geo.songEnd = i32(form, f[@"form_song_end"]);
    double pxPerTick = *(const double *)((const uint8_t *)form + f[@"form_px_per_tick"].integerValue);
    geo.pointsPerTick = pxPerTick * scale;
    geo.x0 = NSMinX(geo.grid) - i32(form, f[@"form_scroll_x"]) * scale;
    // Rows: FL draws track t at its cached top minus the grid's vertical scroll, in the header column's pixels.
    int scrollY = i32(grid, f[@"panel_scroll_y"]);
    NSInteger base = f[@"track_record_base"].integerValue, stride = f[@"playlist_track_stride"].integerValue;
    NSMutableArray *order = [NSMutableArray array];
    NSMutableDictionary *rects = [NSMutableDictionary dictionary], *mutes = [NSMutableDictionary dictionary], *lines = [NSMutableDictionary dictionary];
    for (int t = 1; t <= 500; t++) {
        const uint8_t *rec = arr + base + t * stride;
        int top = i32(rec, f[@"track_top"]) - scrollY, height = i32(rec, f[@"track_height"]);
        if (height <= 0 || top + height <= 0 || top >= NSHeight(h)) continue;
        rects[@(t)] = [NSValue valueWithRect:FLMGeometryToWindow(NSMakeRect(NSMinX(h), NSMinY(h) + top, NSWidth(h), height), scale, inWindow)];
        // FL's mute switch (left 0x7fffffff when FL didn't draw it): x in the column's pixels, y against the header's
        // own top as the same paint cached both.
        const int *mute = (const int *)(rec + f[@"track_mute_rect"].integerValue), *head = (const int *)(rec + f[@"track_header_rect"].integerValue);
        if (mute[0] > 0 && mute[0] < NSWidth(h) && mute[2] > mute[0] && mute[3] > mute[1]) {
            mutes[@(t)] = [NSValue valueWithRect:FLMGeometryToWindow(NSMakeRect(NSMinX(h) + mute[0], NSMinY(h) + top + mute[1] - head[1],
                                                                              mute[2] - mute[0], mute[3] - mute[1]), scale, inWindow)];
            // The lower line: FL's "…" ends 50 px right of the column's left edge on every row (36 and 80 pt rows
            // alike), a plain track, a group's parent and its children alike (a child's indentation moves only its body
            // and name); from the right its buttons in 35 px slots (the mute switch, a group's triangle), then its icon
            // 40 px wide. The "…" and the icon's width are constants of FL's default interface size, not read from FL;
            // a control keeps 4 px clear of each.
            const int *button = (const int *)(rec + f[@"track_button_rect"].integerValue);
            int slot = button[0] > 0 && button[0] < mute[0] ? button[0] : mute[0], icon = i32(rec, f[@"track_icon"]);
            CGFloat centre = top + (mute[1] + mute[3]) / 2.0 - head[1], half = 14 / scale / 2;
            if (centre > top + height / 2.0 && centre + half <= top + height) {
                CGFloat left = 50 + 4, right = slot - 4, iconRight = icon ? slot - 44 : right;
                NSRect (^span)(CGFloat) = ^NSRect(CGFloat r) {
                    return r > left ? FLMGeometryToWindow(NSMakeRect(NSMinX(h) + left, NSMinY(h) + centre - half, r - left, 2 * half), scale, inWindow)
                                    : NSZeroRect;
                };
                lines[@(t)] = @[[NSValue valueWithRect:span(iconRight)], [NSValue valueWithRect:span(right)]];
            }
        }
        [order addObject:@(t)];
    }
    geo.order = order;
    geo.headerRects = rects;
    geo.mutes = mutes;
    geo.lines = lines;
    return geo;
}

BOOL FLMPlaylistHitPoint(NSWindow *window, NSPoint point) {
    NSView *form = FLMPlaylistFormView(), *content = window.contentView;
    if (!form || !content || form.window != window) return NO;
    NSView *hit = [content hitTest:content.superview ? [content.superview convertPoint:point fromView:nil] : point];
    return hit && [hit isDescendantOf:form];
}

BOOL FLMPlaylistHit(NSEvent *event) { return FLMPlaylistHitPoint(event.window, event.locationInWindow); }

// ---- FL's repaints ----

static FLMEventHandler origHeadersPaint;
static NSMutableArray<void (^)(void *)> *gObservers;

// FL's TEventEditForm has three instances (Playlist, Piano roll, event editor): only the Playlist's counts. The
// observers run at once, inside FL's paint, with the header column FL paints (its bitmap: FLMPaintDIB), so what they
// draw is part of the frame FL shows.
static void headersPaint(void *self, void *sender) {
    origHeadersPaint(self, sender);
    void **playlist = FLMAnchor(@"playlist_form");
    if (!playlist || self != *playlist) return;
    FLMLogDebug(@"geometry: repaint");
    for (void (^block)(void *) in [gObservers copy]) block(sender);
}

static void startPlaylistGeometryStart(void);

// A second call returns at once (every service's Start is idempotent).
void FLMPlaylistGeometryStart(void) {
    static BOOL started;
    if (started) return;
    started = YES;
    startPlaylistGeometryStart();
}

static void startPlaylistGeometryStart(void) {
    gObservers = [NSMutableArray array];
    FLMHookMethod(@"AUTracksPanelPaint", @"TEventEditForm", (void *)headersPaint, (void **)&origHeadersPaint);
}

void FLMPlaylistOnRepaint(void (^block)(void *panel)) { [gObservers addObject:[block copy]]; }

void FLMPlaylistRepaint(NSRect rect) {
    NSView *view = FLMPlaylistFormView();
    SEL invalidate = NSSelectorFromString(@"invalidateRect:");  // MacVcl's D1NSView: FL pixels, the form's top left
    if (NSIsEmptyRect(rect) || ![view respondsToSelector:invalidate]) return;
    NSRect form = [view convertRect:view.bounds toView:nil];
    void **playlist = FLMAnchor(@"playlist_form");
    NSInteger width = FLMAnchorField(@"control_width");
    int pixels = playlist && *playlist && width >= 0 ? *(int *)((uint8_t *)*playlist + width) : 0;
    CGFloat k = pixels > 0 ? pixels / NSWidth(form) : view.window.backingScaleFactor;  // FL pixels per point
    NSRect px = NSIntegralRect(NSMakeRect((NSMinX(rect) - NSMinX(form)) * k, (NSMaxY(form) - NSMaxY(rect)) * k, NSWidth(rect) * k, NSHeight(rect) * k));
    ((void (*)(id, SEL, NSRect))objc_msgSend)(view, invalidate, px);
}
