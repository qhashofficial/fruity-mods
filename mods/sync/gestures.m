// FL's own track moves in Sync mode: the track menu's Move up / Move down (EEPLTrackUpMenuClick, the item's Tag is the
// direction) and Shift+wheel over a track header (AUTracksPanelMouseWheel) move the track, its strip with it, as the
// mod's move (FLMMoveTrackBy: the header drag's rules), never FL's Playlist-only move. One Shift+wheel gesture is one
// undo step. Sync mode off: FL's own.
#import <Cocoa/Cocoa.h>
#import "actions.h"
#import "anchors.h"
#import "fl_geometry.h"
#import "fl_playlist.h"
#import "hooks.h"
#import "log.h"
#import "menu.h"
#import "settings.h"

typedef void (*ClickFn)(void *self, void *sender);
typedef void (*WheelFn)(void *self, void *sender, uint32_t shift, int delta, uint64_t pos, uint8_t *handled);
static ClickFn origMoveClick;
static WheelFn origWheel;

static BOOL syncOn(void) { return [FLMSettings.shared.all[@"ableton_mode"] boolValue]; }

// One track, or a group track with its tracks, the way FL's move takes them: refused (hint) for several other tracks.
static BOOL single(int track) {
    NSIndexSet *sel = FLMPlaylistSelection();
    if (![sel containsIndex:(NSUInteger)track] || sel.count < 2) return YES;
    FLMHint(@"Sync: move one track or one group at a time");
    return NO;
}

static void moveClickHook(void *self, void *sender) {
    int *target = FLMAnchor(@"playlist_target_track");
    NSInteger tagOff = FLMAnchorField(@"menu_item_tag");
    if (!syncOn() || !target || tagOff < 0 || !sender) {
        origMoveClick(self, sender);
        return;
    }
    int track = *target, direction = *(int64_t *)((uint8_t *)sender + tagOff) < 0 ? -1 : 1;
    FLMLog(@"track menu: Move %@ on track %d (Sync)", direction < 0 ? @"up" : @"down", track);
    if (track >= 1 && track <= 500 && single(track)) FLMMoveTrackBy(track, direction, NO, nil);
}

// The track whose header holds the pointer (the wheel event FL is handling, else where the mouse is), 0 when none.
static int headerUnderPointer(void) {
    FLMPlaylistGeometry *g = FLMPlaylistGeometryRead();
    NSEvent *e = NSApp.currentEvent;
    NSPoint p = !g ? NSZeroPoint : e.type == NSEventTypeScrollWheel && e.window == g.window ? e.locationInWindow
                                                                                          : [g.window mouseLocationOutsideOfEventStream];
    for (NSNumber *t in g.visibleTracks)
        if (NSPointInRect(p, [g headerOfTrack:t.intValue])) return t.intValue;
    return 0;
}

static void wheelHook(void *self, void *sender, uint32_t shift, int delta, uint64_t pos, uint8_t *handled) {
    void **playlist = FLMAnchor(@"playlist_form");
    int track = syncOn() && (shift & 1) && delta && playlist && self == *playlist ? headerUnderPointer() : 0;
    if (!track) {
        origWheel(self, sender, shift, delta, pos, handled);
        return;
    }
    if (handled) *handled = 1;
    FLMGestureWheel(track, delta, nil);
}

void FLMGestureWheel(int track, int delta, FLMDone done) {
    if (!single(track)) {
        if (done) done(@"several tracks selected");
        return;
    }
    // Every step of one gesture joins the step before (a notch within 0.6 s of the last one's end).
    static CFAbsoluteTime last;
    BOOL join = CFAbsoluteTimeGetCurrent() - last < 0.6;
    FLMMoveTrackBy(track, delta > 0 ? -1 : 1, join, ^(NSString *error) {
        last = error ? 0 : CFAbsoluteTimeGetCurrent();
        if (done) done(error);
    });
}

void FLMGestureMenuMove(int track, int direction) {  // dev: FL's Move up/down item with that Tag on `track`
    int *target = FLMAnchor(@"playlist_target_track");
    NSInteger tagOff = FLMAnchorField(@"menu_item_tag");
    if (!target || tagOff < 0) return;
    uint8_t sender[64] = {0};
    *(int64_t *)(sender + tagOff) = direction;
    *target = track;
    moveClickHook(NULL, sender);
}

void FLMGestureHooksStart(void) {
    FLMHookMethod(@"EEPLTrackUpMenuClick", @"TFruityLoopsMainForm", (void *)moveClickHook, (void **)&origMoveClick);
    FLMHookMethod(@"AUTracksPanelMouseWheel", @"TEventEditForm", (void *)wheelHook, (void **)&origWheel);
}
