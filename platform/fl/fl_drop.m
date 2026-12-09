// Drop zones on FL's Playlist form (fl_drop.h): FL's file drag and drop handlers hooked.
#import "fl_drop.h"
#import <Cocoa/Cocoa.h>
#import "anchors.h"
#import "fpc.h"
#import "hooks.h"
#import "inline_hook.h"
#import "log.h"

// FL's main form routes a file drag (its DropFileTarget, anchor main_drop_target) to the control under it: DragOver
// hands the point to the Playlist form's CheckDragOver, Leave the point (-1, -1), Drop the file list to the form's drop
// of files (a TEventEditForm virtual method, anchor eventedit_drop_files), whose answer says it took them. DragOver is
// the drop target's OnDragOver (Sender, ShiftState, Point, var Effect: Longint): the effect it leaves is the drag's
// cursor.

typedef void (*DragOverFn)(void *self, void *sender, uint64_t state, uint64_t point, int32_t *effect);
typedef uint8_t (*DropFn)(void *form, void *files, uint64_t point, int32_t *effect);
typedef int32_t (*CountFn)(void *list);
typedef void (*GetFn)(void *list, void **text, int32_t index);
typedef BOOL (^HitBlock)(NSPoint);
typedef BOOL (^EventBlock)(FLMDropPhase, NSPoint, NSArray<NSString *> *);

static DragOverFn origOver;
static FLMEventHandler origLeave;
static DropFn origDrop;
static NSMutableArray<NSArray *> *gZones;  // @[hit, event] each
static NSUInteger gActive = NSNotFound;    // the zone the drag is over
static NSArray<NSString *> *gFiles;        // its files, read when it came onto the zone

static void *playlistForm(void) {
    void **form = FLMAnchor(@"playlist_form");
    return form ? *form : NULL;
}

// The control FL's drop target has the drag over now.
static void *dragTarget(void *main) {
    NSInteger target = FLMAnchorField(@"main_drop_target"), current = FLMAnchorField(@"drop_target_current");
    void *t = main && target >= 0 ? *(void **)((uint8_t *)main + target) : NULL;
    return t && current >= 0 ? *(void **)((uint8_t *)t + current) : NULL;
}

static NSUInteger zoneAt(NSPoint p) {
    for (NSUInteger i = 0; i < gZones.count; i++)
        if (((HitBlock)gZones[i][0])(p)) return i;
    return NSNotFound;
}

static BOOL zoneSend(NSUInteger zone, FLMDropPhase phase, NSPoint p, NSArray<NSString *> *files) {
    return zone < gZones.count && ((EventBlock)gZones[zone][1])(phase, p, files);
}

static void leave(void) {
    NSUInteger z = gActive;
    gActive = NSNotFound;
    gFiles = nil;
    if (z != NSNotFound) zoneSend(z, FLMDropLeave, NSEvent.mouseLocation, nil);
}

// The paths in FL's string list (TStrings: Count, Get).
static NSArray<NSString *> *paths(void *list) {
    NSInteger count = FLMAnchorField(@"strings_vmt_count"), get = FLMAnchorField(@"strings_vmt_get");
    void (*release)(void **) = FLMAnchor(@"fpc_unicodestr_release");
    if (!list || count < 0 || get < 0 || !release) return @[];
    NSMutableArray *out = [NSMutableArray array];
    int32_t n = (*(CountFn *)(*(uint8_t **)list + count))(list);
    for (int32_t i = 0; i < n && i < 256; i++) {
        void *text = NULL;
        (*(GetFn *)(*(uint8_t **)list + get))(list, &text, i);
        NSString *path = FLMFpcString(text);
        release(&text);
        if (path.length) [out addObject:path];
    }
    return out;
}

// The files of the drag FL's drop target holds now: its data object's list, as FL's DropFileTargetGetDropEffect reads
// it during a drag.
static NSArray<NSString *> *dragFiles(void *main) {
    NSInteger target = FLMAnchorField(@"main_drop_target"), data = FLMAnchorField(@"drop_target_data"), list = FLMAnchorField(@"drop_data_files");
    uint8_t *t = main && target >= 0 ? *(uint8_t **)((uint8_t *)main + target) : NULL, *d = t && data >= 0 ? *(uint8_t **)(t + data) : NULL;
    return d && list >= 0 ? paths(*(void **)(d + list)) : @[];
}

static void overHook(void *self, void *sender, uint64_t state, uint64_t point, int32_t *effect) {
    NSPoint p = NSEvent.mouseLocation;
    void *form = playlistForm();
    NSUInteger z = form && dragTarget(self) == form ? zoneAt(p) : NSNotFound;
    if (z != gActive) leave();
    BOOL takes = NO;
    if (z != NSNotFound) {
        if (!gFiles) gFiles = dragFiles(self);
        gActive = z;
        takes = zoneSend(z, FLMDropOver, p, gFiles);
        // FL's Playlist as when the drag left it (its Leave passes -1, -1): it shows no drop place of its own.
        point = 0xFFFFFFFFFFFFFFFFull;
    }
    origOver(self, sender, state, point, effect);
    // The drop target's "none": FL's no-drop cursor where the zone refuses.
    if (z != NSNotFound && !takes && effect) *effect = 0;
}

static void leaveHook(void *self, void *sender) {
    leave();
    origLeave(self, sender);
}

static uint8_t dropHook(void *form, void *files, uint64_t point, int32_t *effect) {
    NSPoint p = NSEvent.mouseLocation;
    NSUInteger z = form && form == playlistForm() ? zoneAt(p) : NSNotFound;
    if (z != gActive) leave();  // a zone the drag was over gets its Leave when the drop lands elsewhere
    gActive = NSNotFound;
    gFiles = nil;
    if (z == NSNotFound) return origDrop(form, files, point, effect);
    BOOL took = zoneSend(z, FLMDropDone, p, paths(files));
    FLMLog(@"drop: files %@ by a zone of the Playlist", took ? @"taken" : @"refused");
    if (took && effect) *effect = 1;  // a copy: FL's main form treats a moved .fst as gone from its place
    return took;  // refused: FL's main form reports no drop; FL's Playlist gets nothing either way
}

void FLMDropZoneAdd(BOOL (^hit)(NSPoint), BOOL (^event)(FLMDropPhase, NSPoint, NSArray<NSString *> *)) {
    if (!gZones) gZones = [NSMutableArray array];
    [gZones addObject:@[[hit copy], [event copy]]];
}

void FLMDropStart(void) {
    static BOOL started;
    if (started) return;
    started = YES;
    if (!FLMHookMethod(@"DropFileTargetDragOver", @"TFruityLoopsMainForm", (void *)overHook, (void **)&origOver) ||
        !FLMHookMethod(@"DropFileTargetLeave", @"TFruityLoopsMainForm", (void *)leaveHook, (void **)&origLeave))
        FLMLog(@"drop: FL's drag handlers not hooked");
    FLMHooksOnEngineLoaded(^{
        if (!FLMInlineHookAnchor(@"eventedit_drop_files", (void *)dropHook, (void **)&origDrop)) FLMLog(@"drop: FL's Playlist drop not hooked");
    });
}
