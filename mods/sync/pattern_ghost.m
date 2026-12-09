// Control + Option on the Playlist (pattern_ghost.h).
#import "pattern_ghost.h"
#import <Cocoa/Cocoa.h>
#import "anchors.h"
#import "fl_geometry.h"
#import "fl_paint.h"
#import "fl_playlist.h"
#import "fl_theme.h"
#import "fl_undo.h"
#import "hooks.h"
#import "inline_hook.h"
#import "instr_menu.h"
#import "instr_rules.h"
#import "instrument.h"
#import "log.h"
#import "menu.h"
#import "model.h"
#import "pattern_sync.h"
#import "settings.h"

FLMGhost FLMGhostAt(int track, double tick, int beatTicks) {
    int beat = MAX(beatTicks, 1);
    return (FLMGhost){track, MAX(0, (int)floor(tick / beat) * beat), beat};
}

FLMGhost FLMGhostWheel(FLMGhost ghost, int notches, int beatTicks) {
    ghost.length = MAX(MAX(beatTicks, 1), ghost.length + notches * MAX(beatTicks, 1));
    return ghost;
}

static BOOL gActive;
static FLMGhost gGhost;
static BOOL gBoth;                 // Control and Option were held at the last modifier change (only they)
static CFTimeInterval gSince;      // the ghost came up (system uptime, as CGEventSource counts)
static double gWheel;              // a trackpad's scroll since the last beat
static NSRect gShown;  // the ghost's rectangle as last drawn (window points)
static void (*gGridPaint)(void *grid);

static int beatTicks(void) {
    int *step = FLMAnchor(@"sync_ticks_per_step"), *beat = FLMAnchor(@"sync_steps_per_beat");
    return step && beat && *step > 0 && *beat > 0 ? *step * *beat : 0;
}

static NSRect ghostRect(FLMPlaylistGeometry *g, FLMGhost h) {
    NSRect row = [g rowOfTrack:h.track];
    CGFloat x0 = [g xOfTick:h.tick], x1 = [g xOfTick:h.tick + h.length];
    return NSIsEmptyRect(row) ? NSZeroRect : NSIntersectionRect(NSMakeRect(x0, NSMinY(row), x1 - x0, NSHeight(row)), g.grid);
}

static void repaint(void) {
    FLMPlaylistGeometry *g = FLMPlaylistGeometryRead();
    NSRect now = gActive && g ? ghostRect(g, gGhost) : NSZeroRect;
    NSRect both = NSIsEmptyRect(gShown) ? now : NSIsEmptyRect(now) ? gShown : NSUnionRect(gShown, now);
    if (!NSIsEmptyRect(both)) FLMPlaylistRepaint(NSInsetRect(both, -2, -2));
    gShown = now;
}

// Inside FL's paint of the grid, after FL drew it: the ghost as a translucent block of the theme's selection color.
static void gridPaintHook(void *grid) {
    gGridPaint(grid);
    void *dib = gActive && grid ? FLMPaintDIB(grid) : NULL;
    FLMPlaylistGeometry *g = dib ? FLMPlaylistGeometryRead() : nil;
    NSRect r = g ? ghostRect(g, gGhost) : NSZeroRect;
    if (NSIsEmptyRect(r)) return;
    CGFloat k = 1 / g.scale;
    FLMPaintRect p = {(int)floor((NSMinX(r) - NSMinX(g.grid)) * k), (int)floor((NSMaxY(g.grid) - NSMaxY(r)) * k),
                      (int)ceil((NSMaxX(r) - NSMinX(g.grid)) * k), (int)ceil((NSMaxY(g.grid) - NSMinY(r)) * k)};
    uint32_t color = FLMThemeSelectedColor() & 0xFFFFFF;
    FLMPaintFill(dib, p, 0x59000000u | color);
    FLMPaintFrame(dib, p, 0xFF000000u | color, MAX(1, (int)lround(k)));
}

static BOOL allowed(void) {
    NSDictionary *s = FLMSettings.shared.all;
    int *recording = FLMAnchor(@"recording_count");
    return [s[@"ableton_mode"] boolValue] && [s[@"sync.ghost"] boolValue] && !NSApp.modalWindow && !(recording && *recording) &&
           beatTicks() > 0 && gGridPaint;
}

// The ghost at a screen point: on the Playlist's grid, nothing over it; NO elsewhere. (The key window may be another of
// FL's windows: the point is the Playlist window's own.)
static BOOL ghostAt(NSPoint screen) {
    FLMPlaylistGeometry *g = FLMPlaylistGeometryRead();
    NSPoint p = g.window ? [g.window convertPointFromScreen:screen] : NSZeroPoint;
    int track = g.window ? [g trackAtY:p.y] : 0;
    if (!g || track < 1 || !NSPointInRect(p, g.grid) || !FLMPlaylistHitPoint(g.window, p)) return NO;
    FLMGhost h = FLMGhostAt(track, [g tickAtX:p.x], beatTicks());
    if (gActive && h.track == gGhost.track && h.tick == gGhost.tick) return YES;
    h.length = gActive ? gGhost.length : h.length;  // the wheel's length stays while the mouse moves
    if (!gActive) gSince = NSProcessInfo.processInfo.systemUptime, gWheel = 0;
    gGhost = h;
    gActive = YES;
    repaint();
    return YES;
}

static void drop(void) {
    if (!gActive) return;
    gActive = NO;
    repaint();
}

// A new sync pattern of an instrument track's instrument at the ghost, as one step: FL's own pattern and clip for the
// track (as FL makes them for an instrument track: named and colored like its channel), the flag, the clip at the
// ghost.
static void newPatternOn(FLMTrack *t, FLMGhost h) {
    void (*patternClip)(void *, uint32_t, uint32_t) = FLMAnchor(@"sync_instrument_pattern_clip");
    int *current = FLMAnchor(@"sync_pattern_current");
    if (!patternClip || !current || FLMUndoBusy() || !FLMUndoBegin(@"New sync pattern", FLMUndoAreaPlaylist | (1ull << 11))) {
        FLMHint(@"Fruity Mods is still busy with the previous action");
        return;
    }
    FLMInstrumentKeepNamesOnUndo();
    int before = *current;
    patternClip((void *)FLMPlaylistArrangement(), (uint32_t)h.track, (uint32_t)t.linkChannel);
    int pattern = *current;
    if (pattern != before && pattern >= 1) {
        FLMPatternSetSyncRaw(pattern, YES);
        FLMInstrumentPlaceClip(h.track, pattern, h.tick, h.length);
    }
    FLMUndoEnd();
    FLMHint(pattern != before ? [NSString stringWithFormat:@"New sync pattern on track %d", h.track] : @"No free pattern");
}

static void releaseKeys(void) {
    if (!gActive) return;
    FLMGhost h = gGhost;
    drop();
    // Another key pressed while the two were held (a shortcut of FL's or of another app, which FL may never see) or a
    // mouse button down: that was no ghost gesture.
    double keyAgo = CGEventSourceSecondsSinceLastEventType(kCGEventSourceStateHIDSystemState, kCGEventKeyDown);
    if (keyAgo < NSProcessInfo.processInfo.systemUptime - gSince || NSEvent.pressedMouseButtons) return;
    FLMModel *m = FLMModelRead();
    FLMTrack *t = [m track:h.track];
    NSString *why = nil;
    if (t.mode == 3 && t.linkChannel >= 0) return newPatternOn(t, h);
    if (m && FLMInstrumentPlace(m, h.track, YES, &why) == FLMInstrHere) {
        FLMInstrumentSetClipSpot(h.track, h.tick, h.length);
        NSPoint mouse = NSEvent.mouseLocation;
        dispatch_async(dispatch_get_main_queue(), ^{ FLMInstrumentMenuShow(h.track, mouse); });
        return;
    }
    FLMHint(@"This track already plays something: use an empty track");
}

static NSEventModifierFlags heldKeys(NSEvent *e) {
    return e.modifierFlags & (NSEventModifierFlagControl | NSEventModifierFlagOption | NSEventModifierFlagCommand | NSEventModifierFlagShift);
}

static NSEvent *_Nullable onEvent(NSEvent *e) {
    if (FLMQuitting()) return e;
    BOOL both = heldKeys(e) == (NSEventModifierFlagControl | NSEventModifierFlagOption);
    switch (e.type) {
        case NSEventTypeFlagsChanged: {
            BOOL was = gBoth;
            gBoth = both;
            if (both) {
                if (allowed()) ghostAt(NSEvent.mouseLocation);
            } else if (was && gActive && !(heldKeys(e) & ~(NSEventModifierFlagControl | NSEventModifierFlagOption)))
                releaseKeys();  // one of the two let go, nothing else held
            else
                drop();  // another key joined: no ghost
            return e;
        }
        case NSEventTypeMouseMoved:
            if (!both) return e;
            if (!gActive) {
                if (allowed()) ghostAt(NSEvent.mouseLocation);  // the keys held first, the mouse brought in after
            } else if (!ghostAt(NSEvent.mouseLocation))
                drop();  // left the grid
            return e;
        case NSEventTypeScrollWheel: {
            if (!gActive || !both) return e;
            if (e.momentumPhase != NSEventPhaseNone) return nil;  // a trackpad's coasting: no beats
            int notches = 0;
            if (e.hasPreciseScrollingDeltas) {  // a trackpad or Magic Mouse: one beat per 20 points of scrolling
                gWheel += e.scrollingDeltaY;
                notches = (int)(gWheel / 20);
                gWheel -= notches * 20;
            } else
                notches = e.scrollingDeltaY > 0 ? 1 : e.scrollingDeltaY < 0 ? -1 : 0;
            if (notches) {
                gGhost = FLMGhostWheel(gGhost, notches, beatTicks());
                repaint();
            }
            return nil;  // FL's Option + wheel zoom doesn't run while the ghost is up
        }
        case NSEventTypeKeyDown:
            if (!gActive) return e;
            drop();  // Escape, or a shortcut with the two keys: no ghost
            return e.keyCode == 53 ? nil : e;
        case NSEventTypeLeftMouseDown:
        case NSEventTypeRightMouseDown:
        case NSEventTypeOtherMouseDown:
            drop();
            return e;
        default:
            return e;
    }
}

void FLMPatternGhostStart(void) {
    [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskFlagsChanged | NSEventMaskMouseMoved | NSEventMaskScrollWheel | NSEventMaskKeyDown |
                                                  NSEventMaskLeftMouseDown | NSEventMaskRightMouseDown | NSEventMaskOtherMouseDown
                                          handler:^NSEvent *(NSEvent *e) { return onEvent(e); }];
    // FL never hears the keys go up once it isn't the active app: the ghost goes, and a later key alone starts nothing.
    [NSNotificationCenter.defaultCenter addObserverForName:NSApplicationDidResignActiveNotification object:nil
                                                     queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) {
        gBoth = NO;
        drop();
    }];
    FLMHooksOnEngineLoaded(^{
        if (!FLMInlineHookAnchor(@"sync_playlist_grid_paint", (void *)gridPaintHook, (void **)&gGridPaint))
            FLMLog(@"ghost: FL's grid paint not hooked: Control + Option is off");
    });
}

NSDictionary *FLMPatternGhostState(void) {
    return @{@"active": @(gActive), @"track": @(gGhost.track), @"tick": @(gGhost.tick), @"length": @(gGhost.length), @"beat": @(beatTicks())};
}

void FLMPatternGhostDevHold(NSPoint p) {
    NSWindow *w = FLMPlaylistGeometryRead().window;
    if (allowed() && w) ghostAt([w convertPointToScreen:p]);
}

BOOL FLMPatternGhostDevHoldAt(int track, double tick) {
    FLMPlaylistGeometry *g = FLMPlaylistGeometryRead();
    NSRect row = g ? [g rowOfTrack:track] : NSZeroRect;
    if (NSIsEmptyRect(row)) return NO;
    FLMPatternGhostDevHold(NSMakePoint([g xOfTick:tick] + 1, NSMidY(row)));
    return gActive;
}

void FLMPatternGhostDevWheel(int notches) {
    if (!gActive) return;
    gGhost = FLMGhostWheel(gGhost, notches, beatTicks());
    repaint();
}

void FLMPatternGhostDevRelease(void) {
    gSince = NSProcessInfo.processInfo.systemUptime;  // a dev run's own key presses came before: none during the hold
    releaseKeys();
}

void FLMPatternGhostDevDrop(void) { drop(); }
