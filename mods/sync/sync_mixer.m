// Sync's side of FL's mixer: strip N shows Playlist track N's name, a strip's move is its track's move, the Shift move.
#import "sync_mixer.h"
#import <AppKit/AppKit.h>
#import <stdatomic.h>
#import "actions.h"
#import "anchors.h"
#import "fl_mixer.h"
#import "fl_undo.h"
#import "hooks.h"
#import "inline_hook.h"
#import "log.h"
#import "menu.h"
#import "sync_core.h"
#import "unsync.h"

static uint8_t *trackRecord(int track) {
    uint8_t *base = FLMAnchor(@"mixer_tracks");
    NSInteger stride = FLMAnchorField(@"mixer_track_stride");
    return (base && stride > 0) ? base + (NSInteger)track * stride : NULL;
}

static NSString *fpcString(const unichar *s) {
    if (!s) return @"";
    int64_t len = *(const int64_t *)((const uint8_t *)s - 8);
    return (len > 0 && len < 4096) ? [NSString stringWithCharacters:s length:(NSUInteger)len] : @"";
}

static volatile BOOL gPlaylistNames;  // Sync on

typedef uint64_t (*MoveFn)(int direction, int saveUndo, int refresh);
static MoveFn origMoveSelected;
static int gShiftFrom, gShiftAt;  // a Shift move under way: where the strip was, where it is now (0: none)
static BOOL gDevShift;            // dev: Shift held (posted input can't hold the keyboard's Shift)

// Shift on the input FL is handling (its wheel or drag event, posted ones included), else the keyboard's.
static BOOL shiftHeld(void) {
    NSEvent *e = NSApp.currentEvent;
    return gDevShift || ((e ? e.modifierFlags : NSEvent.modifierFlags) & NSEventModifierFlagShift);
}

// Shift released (or the window left): the strip goes back quietly and the track's move runs once, as one step.
static void shiftDone(BOOL cancel) {
    int from = gShiftFrom, at = gShiftAt;
    gShiftFrom = gShiftAt = 0;
    if (!from || !at || at == from) return;
    int32_t map[502];  // the strip back where it was: FL's permutation once (sync_core.h), no entry
    FLMRotationMap(at, 1, from, map);
    FLMMixerPermute(map);
    if (!cancel) FLMMoveStrip(from, at, nil);
}

BOOL FLMMixerShiftPending(void) { return gShiftFrom != 0; }

void FLMMixerShiftRelease(BOOL hold) {  // dev: Shift down / up as the user's hand would
    gDevShift = hold;
    if (!hold) shiftDone(NO);
}

static void shiftMovesStart(void) {
    [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskFlagsChanged handler:^NSEvent *(NSEvent *e) {
        if (gShiftFrom && !gDevShift && !(e.modifierFlags & NSEventModifierFlagShift)) shiftDone(NO);
        return e;
    }];
    [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown handler:^NSEvent *(NSEvent *e) {
        if (!gShiftFrom || e.keyCode != 53) return e;
        shiftDone(YES);  // Esc: the strip back where it was, nothing else
        gDevShift = NO;
        return nil;
    }];
    [NSNotificationCenter.defaultCenter addObserverForName:NSApplicationDidResignActiveNotification object:nil queue:nil
                                                usingBlock:^(NSNotification *n) { shiftDone(YES); }];
}

// The strip FL's MoveSelected moves now (selected or current), 0 when none or several (count says how many).
static int movingStrip(int *count) {
    NSInteger selected = FLMAnchorField(@"mixer_track_selected");
    int *current = FLMAnchor(@"mixer_current_track"), last = FLMMixerLastInsert(), moving = 0;
    *count = 0;
    for (int i = 1; selected >= 0 && i <= last; i++)
        if (trackRecord(i)[selected] || (current && *current == i)) {
            moving = i;
            (*count)++;
        }
    return *count == 1 ? moving : 0;
}

// FL's MoveSelected (its mixer's Move left/right, menu, keys and wheel; saveUndo 1) in Sync mode is the moving strip's
// track's move (the header drag's). Refused with a hint, nothing moved: a move past the last or first strip (FL would
// wrap it around, which Sync would mirror onto every track) and several strips at once (the Playlist side moves one
// track or one group at a time). FL's own undo replays a move with saveUndo 0: always FL's.
static uint64_t moveSelectedHook(int direction, int saveUndo, int refresh) {
    if (!gPlaylistNames || !saveUndo || FLMUndoBusy()) return origMoveSelected(direction, saveUndo, refresh);
    int count, moving = movingStrip(&count), last = FLMMixerLastInsert();
    if (!count) return origMoveSelected(direction, saveUndo, refresh);
    if (count > 1 || (direction > 0 && moving == last) || (direction < 0 && moving == 1)) {
        FLMLog(@"mixer: a move %@ refused (Sync)", count > 1 ? @"of several strips" : direction > 0 ? @"past the last strip" : @"past the first strip");
        FLMHint(count > 1 ? @"Sync: move one mixer track at a time" : @"Sync: a mixer track can't wrap around");
        return 0;
    }
    if (shiftHeld()) {
        // Shift held (FL's step-by-step move): the strip only follows, without an entry; the move itself, both views
        // and the group rules, happens once when Shift is released. Another strip moved meanwhile ends the gesture
        // before (its move runs) and is itself not moved: one strip per gesture.
        if (gShiftFrom && moving != gShiftAt) {
            shiftDone(NO);
            return 0;
        }
        if (!gShiftFrom) gShiftFrom = gShiftAt = moving;
        uint64_t r = origMoveSelected(direction, 0, refresh);
        int after = movingStrip(&count);
        if (count == 1 && after) gShiftAt = after;  // where FL put it (FL may have moved nothing)
        return r;
    }
    dispatch_async(dispatch_get_main_queue(), ^{ FLMMoveStripBy(moving, direction > 0 ? 1 : -1, NO, nil); });
    return 0;
}

// ---- names FL's mixer shows ----
//
// FL's mixer_display_name(var result, track, defaultOnly) makes every mixer track name FL shows or hands on. Its
// callers also save mixer states, answer the script API and plugins, name automation clips and stem files, and
// copy the name into the project (the Playlist's audio-track mode). The hook gives the Playlist's name only to
// the calls that draw or show it (FL's strips are TMixerTrackBtn); every other call, and every call while Sync
// is off, is FL's own. FL's project saver writes the stored name, never this function's.

typedef void (*DisplayNameFn)(void **result, int track, int defaultOnly);
typedef BOOL (*PlaylistNameFn)(void *arr, int track, void **result);
typedef void (*ReleaseFn)(void **s);
typedef void *(*ArrangementFn)(void);

static NSString *const kNameSites[] = {@"mixer_name_site_strip", @"mixer_name_site_strip_hint", @"mixer_name_site_caption",
                                       @"mixer_name_site_menu", @"mixer_name_site_send_from", @"mixer_name_site_send_to",
                                       @"mixer_name_site_width"};
enum { kNameSiteCount = sizeof kNameSites / sizeof kNameSites[0] };

// where each of those calls returns to (its bl + 4); 0 without its anchor
static uintptr_t gSiteReturn[kNameSiteCount];
static DisplayNameFn origDisplayName;
static PlaylistNameFn gPlaylistName;
static ReleaseFn gRelease;
static ArrangementFn gArrangement;
static uint8_t *gRecords;
static NSInteger gStride, gKindOff, gNameOff;
static int *gCount;
static NSUInteger gStripPaints[502];      // per track: strip paints that got the Playlist's name (dev)

BOOL FLMMixerShowsPlaylistName(BOOL sync, int track, int kind, BOOL customName, int lastInsert) {
    return sync && kind == 1 && !customName && track >= 1 && track <= lastInsert && track <= 500;
}

// The name of the Playlist track whose strip insert `track` is (FL's own Playlist function: the custom name, else
// "Track N"; it assigns as FL does: the old value released, the new one referenced) when the mixer shows that name for
// insert `track`; NO and `result` untouched otherwise. Unsync tracks have no strip: the pairs come from FL's records
// (unsync.h).
static BOOL playlistName(void **result, int track) {
    if (!gPlaylistNames || track < 1 || track > 500) return NO;
    uint8_t *record = gRecords + (NSInteger)track * gStride;
    BOOL custom = *(void **)(record + gNameOff) != NULL;  // an FPC empty string is NULL
    if (!FLMMixerShowsPlaylistName(YES, track, *(int *)(record + gKindOff), custom, *gCount - 2)) return NO;
    void *arr = gArrangement();
    int row = FLMUnsyncLiveTrack(track);
    if (!arr || !row) return NO;
    gPlaylistName(arr, row, result);
    return YES;
}

// In place of FL's mixer_display_name, on any thread. The caller is told by its return address: the inline hook's
// jump leaves the link register as FL's bl set it.
static _Atomic uintptr_t gOtherSites[32];  // dev: other callers seen while Sync is on (their return addresses)
static _Atomic uint32_t gOtherCounts[32];

static void displayNameHook(void **result, int track, int defaultOnly) {
    uintptr_t from = (uintptr_t)__builtin_return_address(0);
    int site = 0;
    while (site < kNameSiteCount && gSiteReturn[site] != from) site++;
    if (site == kNameSiteCount && gPlaylistNames)
        for (int k = 0; k < 32; k++) {
            uintptr_t seen = atomic_load(&gOtherSites[k]);
            if (seen == from || (!seen && atomic_compare_exchange_strong(&gOtherSites[k], &seen, from)) || seen == from) {
                atomic_fetch_add(&gOtherCounts[k], 1);
                break;
            }
        }
    if (site == kNameSiteCount || defaultOnly || !playlistName(result, track)) {
        origDisplayName(result, track, defaultOnly);
        return;
    }
    if (site == 0) gStripPaints[track]++;
}

static BOOL startNames(void) {
    gRecords = FLMAnchor(@"mixer_tracks");
    gStride = FLMAnchorField(@"mixer_track_stride");
    gKindOff = FLMAnchorField(@"mixer_track_kind");
    gNameOff = FLMAnchorField(@"mixer_track_name");
    gCount = FLMAnchor(@"mixer_track_count");
    gArrangement = FLMAnchor(@"playlist_current_arrangement");
    gPlaylistName = FLMAnchor(@"playlist_display_name");
    gRelease = FLMAnchor(@"fpc_unicodestr_release");
    for (int i = 0; i < kNameSiteCount; i++) {
        uint8_t *call = FLMAnchor(kNameSites[i]);
        gSiteReturn[i] = call ? (uintptr_t)call + 4 : 0;
    }
    if (!gRecords || gStride <= 0 || gKindOff < 0 || gNameOff < 0 || !gCount || !gArrangement || !gPlaylistName || !gRelease ||
        !gSiteReturn[0]) {
        FLMLog(@"mixer names: unavailable (anchors missing)");
        return NO;
    }
    return FLMInlineHookAnchor(@"mixer_display_name", (void *)displayNameHook, (void **)&origDisplayName);
}

NSArray<NSDictionary *> *FLMMixerNameOtherSites(void) {  // dev: {"offset" in FL's engine, "calls"}
    NSMutableArray *out = [NSMutableArray array];
    const uint8_t *base = FLMEngineBase();
    for (int k = 0; k < 32; k++) {
        uintptr_t at = atomic_load(&gOtherSites[k]);
        if (at && base) [out addObject:@{@"offset": [NSString stringWithFormat:@"0x%lx", (unsigned long)(at - 4 - (uintptr_t)base)],
                                        @"calls": @(atomic_load(&gOtherCounts[k]))}];
    }
    return out;
}

// A flag only: FL shows the change at its next paint of a strip. FL's own refresh if that's ever too late.
void FLMMixerSetPlaylistNames(BOOL on) { gPlaylistNames = on; }

NSString *FLMSyncStripShownName(int track) {
    if (!origDisplayName || track < 0 || track > 501) return FLMMixerStripName(track);
    void *s = NULL;
    if (!playlistName(&s, track)) origDisplayName(&s, track, 0);
    NSString *name = fpcString(s);
    gRelease(&s);
    return name;
}

NSUInteger FLMMixerPlaylistNamePaints(int track) { return track >= 0 && track < 502 ? gStripPaints[track] : 0; }

BOOL FLMSyncMixerStart(void) {
    static BOOL started, ok;
    if (started) return ok;
    started = YES;
    ok = startNames();
    FLMInlineHookAnchor(@"mixer_move_selected", (void *)moveSelectedHook, (void **)&origMoveSelected);
    shiftMovesStart();
    return ok;
}
