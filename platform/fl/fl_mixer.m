// FL's own mixer operations and readers (fl_mixer.h): track records, selection, moves, inserts and deletes, names and
// colors, docking, the slot list and channels.
#import "fl_mixer.h"
#import <AppKit/AppKit.h>
#import <stdatomic.h>
#import "anchors.h"
#import "fl_native.h"
#import "fl_undo.h"
#import "fpc.h"
#import "hooks.h"
#import "inline_hook.h"
#import "log.h"

typedef uint64_t (*MoveFn)(int direction, int saveUndo, int refresh);
typedef void (*InsertFn)(void *form, int track, int a, int b);
typedef void (*DeleteSelectedFn)(void);
typedef int (*MessageBoxFn)(const unichar *text, int flags, void *callback);
typedef void (*SetNameFn)(int track, const void *name, int refresh);
typedef void (*SetColorFn)(void *record, uint32_t color);
typedef void (*ChangedFn)(int what, int arg);
typedef void *(*ChannelAtFn)(void *list, int index);
typedef int (*CountFn)(void);
typedef uint8_t *(*ArrangementAtFn)(int index);
typedef BOOL (*ChannelTestFn)(void *channel);

static const uint32_t kFLDefaultColor = 0x716c63;  // what FL's SetColor takes for "no custom color"

static uint8_t *trackRecord(int track) {
    uint8_t *base = FLMAnchor(@"mixer_tracks");
    NSInteger stride = FLMAnchorField(@"mixer_track_stride");
    return (base && stride > 0) ? base + (NSInteger)track * stride : NULL;
}

static int trackCount(void) {
    int *count = FLMAnchor(@"mixer_track_count");
    return count ? *count : -1;
}

int FLMMixerLastInsert(void) {
    int count = trackCount();
    return count < 0 ? -1 : count - 2;
}

static BOOL isInsert(int track) { return track >= 1 && track <= FLMMixerLastInsert(); }

BOOL FLMMixerPeaks(int track, float *left, float *right) {
    float **peaks = FLMAnchor(@"mixer_peaks");
    if (!peaks || !*peaks || track < 0 || track > FLMMixerLastInsert() + 1) return NO;
    *left = (*peaks)[track * 4];
    *right = (*peaks)[track * 4 + 1];
    return YES;
}

BOOL FLMMixerPeakHolds(int track, float *left, float *right) {
    float **peaks = FLMAnchor(@"mixer_peaks");
    if (!peaks || !*peaks || track < 0 || track > FLMMixerLastInsert() + 1) return NO;
    *left = (*peaks)[track * 4 + 2];
    *right = (*peaks)[track * 4 + 3];
    return YES;
}

BOOL FLMMixerSelectOnly(int track) {
    NSInteger selected = FLMAnchorField(@"mixer_track_selected");
    int *current = FLMAnchor(@"mixer_current_track");
    if (selected < 0 || !current || !trackRecord(0) || track < 0 || track > 500) return NO;
    for (int i = 0; i <= 500; i++) trackRecord(i)[selected] = (i == track);
    *current = track;
    return YES;
}

int FLMMixerCurrent(void) {
    int *current = FLMAnchor(@"mixer_current_track");
    return current ? *current : -1;
}

NSIndexSet *FLMMixerSelection(void) {
    NSInteger selected = FLMAnchorField(@"mixer_track_selected");
    int count = trackCount();
    if (selected < 0 || !trackRecord(0) || count < 0) return nil;
    NSMutableIndexSet *out = [NSMutableIndexSet indexSet];
    for (int i = 0; i < MIN(count, 502); i++)
        if (trackRecord(i)[selected]) [out addIndex:(NSUInteger)i];
    return out;
}

typedef void (*SetCurrentFn)(void *form, int track, int flags);
typedef void (*SelectFn)(void *form, int track, int selected);

BOOL FLMMixerSelectRepaint(int track, BOOL add) {
    SetCurrentFn setCurrent = FLMAnchor(@"mixer_set_current");
    SelectFn select = FLMAnchor(@"mixer_select");
    void *form = FLMFormInstance(@"TFXForm");
    if (!form || !isInsert(track) || (add ? !select : !setCurrent)) return NO;
    if (add) select(form, track, 1);
    else setCurrent(form, track, 1);  // flags 1: only it selected, scrolled to (FL's own Playlist click passes 1)
    return YES;
}

BOOL FLMMixerMoveQuiet(int from, int to) {
    MoveFn move = (MoveFn)FLMAnchorOriginal(@"mixer_move_selected");  // FL's own steps, never through a mod's hook
    NSInteger selected = FLMAnchorField(@"mixer_track_selected");
    int *current = FLMAnchor(@"mixer_current_track");
    if (!move || selected < 0 || !current || !trackRecord(0) || !isInsert(from) || !isInsert(to)) {
        FLMLog(@"mixer move %d -> %d: unavailable", from, to);
        return NO;
    }
    if (from == to) return YES;
    NSMutableIndexSet *selection = [NSMutableIndexSet indexSet];
    for (int i = 0; i <= 500; i++)
        if (trackRecord(i)[selected]) [selection addIndex:(NSUInteger)i];
    int currentBefore = *current;
    FLMMixerSelectOnly(from);
    // FL's MoveSelected moves the selected channel one step and keeps it selected: a step after which the
    // selection isn't one further was not taken. Then the steps taken are walked back and the move fails.
    int dir = to > from ? 1 : -1, at = from;
    while (at != to) {
        move(dir, 0, at + dir == to);  // 0: no history entry; FL refreshes after the last step only
        if (!trackRecord(at + dir)[selected]) break;
        at += dir;
    }
    while (at != to && at != from) {
        move(-dir, 0, at - dir == from);
        if (!trackRecord(at - dir)[selected]) break;
        at -= dir;
    }
    int moved = at;  // where the channel from `from` is now
    int (^after)(int) = ^int(int i) {  // where the channel at i ends up
        if (i == from) return moved;
        if (from < moved && i > from && i <= moved) return i - 1;
        if (moved < from && i >= moved && i < from) return i + 1;
        return i;
    };
    for (int i = 0; i <= 500; i++) trackRecord(i)[selected] = 0;
    [selection enumerateIndexesUsingBlock:^(NSUInteger i, BOOL *stop) { trackRecord(after((int)i))[selected] = 1; }];
    *current = after(currentBefore);
    if (moved != to) {
        FLMLog(@"mixer move %d -> %d: FL didn't take every step; the channel is at %d", from, to, moved);
        return NO;
    }
    FLMLog(@"mixer: moved track %d to %d", from, to);
    return YES;
}

typedef void (*DeleteListFn)(const int32_t *strips, long high, uint8_t flags);

int FLMMixerInsertAfter(int track) {
    InsertFn insert = FLMAnchor(@"mixer_insert_after");
    void *form = FLMFormInstance(@"TFXForm");
    if (!insert || !form || track < 0 || track > FLMMixerLastInsert()) {  // FL's insert takes the index: no selection needed
        FLMLog(@"mixer insert after %d: unavailable", track);
        return -1;
    }
    int before = trackCount();
    insert(form, track, 1, 1);
    if (trackCount() != before + 1) {
        FLMLog(@"mixer insert after %d: FL inserted nothing", track);
        return -1;
    }
    FLMLog(@"mixer: inserted a track after %d", track);
    return track + 1;
}

// ---- separators (FL's mixer track menu > Separator: a gap before the strip, nothing renamed) ----

int FLMMixerSeparator(int track) {
    NSInteger off = FLMAnchorField(@"mixer_track_separator");
    return off >= 0 && isInsert(track) ? trackRecord(track)[off] : -1;
}

BOOL FLMMixerSetSeparator(int track, BOOL on) {
    NSInteger off = FLMAnchorField(@"mixer_track_separator");
    void (*layout)(void *, int) = FLMAnchor(@"mixer_layout");
    void *form = FLMFormInstance(@"TFXForm");
    if (off < 0 || !layout || !form || !isInsert(track)) return NO;
    trackRecord(track)[off] = on ? 1 : 0;
    layout(form, 4);  // as SeparatorMenuClick
    return YES;
}

// ---- delete ----

BOOL FLMMixerLinked(int track) {
    CountFn arrangements = FLMAnchor(@"arrangement_count");
    ArrangementAtFn arrangementAt = FLMAnchor(@"arrangement_at");
    NSDictionary<NSString *, NSNumber *> *f = FLMAnchorFields(@[@"track_record_base", @"playlist_track_stride",
                                                                 @"playlist_track_mode", @"track_link_b8", @"track_link_bc"]);
    if (!arrangements || !arrangementAt || !f) return YES;  // can't tell: the answer that deletes nothing
    for (int a = 0; a < arrangements(); a++) {
        uint8_t *arr = arrangementAt(a);
        for (int i = 1; arr && i <= 500; i++) {
            uint8_t *rec = arr + f[@"track_record_base"].integerValue + i * f[@"playlist_track_stride"].integerValue;
            int mode = *(int *)(rec + f[@"playlist_track_mode"].integerValue);
            if (mode == 1 && *(int *)(rec + f[@"track_link_b8"].integerValue) == track) return YES;
            if (mode == 3 && FLMChannelMixer(*(int *)(rec + f[@"track_link_bc"].integerValue)) == track) return YES;
        }
    }
    return NO;
}

static MessageBoxFn origMessageBox;
static double gAnswerUntil;  // uptime until which FL's "Delete tracks|" question gets Yes (FLMMixerDelete), 0 = never

static NSString *fpcString(const unichar *s) {
    if (!s) return @"";
    int64_t len = *(const int64_t *)((const uint8_t *)s - 8);  // an FPC string keeps its length 8 bytes before its text
    return (len > 0 && len < 4096) ? [NSString stringWithCharacters:s length:(NSUInteger)len] : @"";
}

static int messageBoxHook(const unichar *text, int flags, void *callback) {
    if (gAnswerUntil > 0 && NSProcessInfo.processInfo.systemUptime < gAnswerUntil && [fpcString(text) hasPrefix:@"Delete tracks|"]) {
        gAnswerUntil = 0;  // one question per delete
        FLMLog(@"mixer: answered Yes to FL's \"Delete tracks\" question");
        return 6;  // Yes
    }
    return origMessageBox(text, flags, callback);
}

// Sync's start calls it; FL's message box is hooked only by the dev delete that answers it (FLMMixerDelete).
BOOL FLMMixerStart(void) { return YES; }

BOOL FLMMixerDelete(int track) {
    DeleteSelectedFn deleteSelected = FLMAnchor(@"mixer_delete_selected_prompt");
    int *recording = FLMAnchor(@"recording_count");
    if (!origMessageBox) FLMInlineHookAnchor(@"ui_message_box", (void *)messageBoxHook, (void **)&origMessageBox);
    if (!deleteSelected || !recording || *recording || !isInsert(track) || !origMessageBox) {
        FLMLog(@"mixer delete %d: unavailable", track);
        return NO;
    }
    if (FLMMixerLinked(track)) {  // FL would ask whether to unlink or delete the Playlist tracks too
        FLMLog(@"mixer delete %d: a Playlist track links to it; not deleted", track);
        return NO;
    }
    int before = trackCount();
    FLMMixerSelectOnly(track);
    gAnswerUntil = NSProcessInfo.processInfo.systemUptime + 2;  // FL asks first thing
    deleteSelected();
    gAnswerUntil = 0;
    BOOL ok = trackCount() == before - 1;
    FLMLog(@"mixer: delete track %d %@", track, ok ? @"done" : @"did nothing");
    return ok;
}

BOOL FLMMixerDeleteAt(int track) {
    DeleteListFn del = FLMAnchorOriginal(@"mixer_delete_list");
    int *recording = FLMAnchor(@"recording_count");
    if (!del || !recording || *recording || !isInsert(track) || FLMMixerLinked(track)) {
        FLMLog(@"mixer delete at %d: unavailable", track);
        return NO;
    }
    int before = trackCount();
    int32_t strips[1] = {track};
    del(strips, 0, 0x12);  // bit 1 delete, bit 4 with FL's compound entry (its plug-in states undone with it)
    BOOL ok = trackCount() == before - 1;
    FLMLog(@"mixer: deleted track %d %@", track, ok ? @"" : @"(FL deleted nothing)");
    return ok;
}

// ---- names and colors ----

NSString *FLMMixerName(int track) {
    NSInteger off = FLMAnchorField(@"mixer_track_name");
    if (off < 0 || !trackRecord(0) || track < 0 || track >= trackCount()) return nil;
    return fpcString(*(const unichar **)(trackRecord(track) + off));
}

uint32_t FLMMixerColor(int track) {
    NSInteger has = FLMAnchorField(@"mixer_track_has_color"), off = FLMAnchorField(@"mixer_track_color");
    if (has < 0 || off < 0 || !trackRecord(0) || track < 0 || track >= trackCount()) return FLMNoColor;
    uint8_t *rec = trackRecord(track);
    return rec[has] ? *(uint32_t *)(rec + off) & 0xFFFFFF : FLMNoColor;
}

BOOL FLMMixerSetNameColor(int track, NSString *name, NSNumber *color) {
    SetNameFn setName = FLMAnchor(@"mixer_set_name");
    SetColorFn setColor = FLMAnchor(@"mixer_set_color");
    ChangedFn changed = FLMAnchor(@"mixer_changed");
    if (!trackRecord(0) || track < 0 || track >= trackCount() || (name && !setName) || (color && (!setColor || !changed))) {
        FLMLog(@"mixer name/color %d: unavailable", track);
        return NO;
    }
    // FL hands the name and the strip's color as it is then on to an instrument track's channel playing through it.
    if (name) setName(track, name.length ? FLMFpcConstString(name) : NULL, 1);  // an FPC empty string is NULL
    if (color) {
        uint32_t c = color.unsignedIntValue;
        setColor(trackRecord(track), c == FLMNoColor ? kFLDefaultColor : (c & 0xFFFFFF) | 0xFF000000);  // as mixer.setTrackColor
        changed(0x18, 0);
    }
    return YES;
}

// FL's own name of mixer track `track`, as FL shows it without mods (FL's mixer_display_name, never a hook's answer).
NSString *FLMMixerStripName(int track) {
    void (*displayName)(void **, int, int) = FLMAnchorOriginal(@"mixer_display_name");
    void (*release)(void **) = FLMAnchor(@"fpc_unicodestr_release");
    if (!displayName || !release || track < 0 || track > 501) return nil;
    void *s = NULL;
    displayName(&s, track, 0);
    NSString *name = fpcString(s);
    release(&s);
    return name;
}

// ---- docking ----

static void *dockItem(NSString *side) {  // FL's own Dock to item of the mixer form for that side
    void *form = FLMFormInstance(@"TFXForm");
    NSInteger off = FLMAnchorField([NSString stringWithFormat:@"fx_dock_%@_item", side]);
    return form && off >= 0 ? *(void **)((uint8_t *)form + off) : NULL;
}

static NSInteger itemTag(void *item) {  // TComponent.Tag: the side FL writes
    NSInteger off = FLMAnchorField(@"menu_item_tag");
    return item && off >= 0 ? *(NSInteger *)((uint8_t *)item + off) : -1;
}

NSString *FLMMixerDockSide(int track) {
    NSInteger off = FLMAnchorField(@"mixer_track_dock");
    uint8_t *rec = off >= 0 && track >= 0 && track < trackCount() ? trackRecord(track) : NULL;
    for (NSString *side in rec ? @[@"left", @"middle", @"right"] : @[]) {
        void *item = dockItem(side);
        if (item && itemTag(item) == rec[off]) return side;
    }
    return nil;
}

// ---- FL's slot list (the right side of its mixer), for any strip ----

typedef void (*PopupFn)(void *menu, int x, int y);
typedef void (*MouseDownFn)(void *self, void *sender, int button, uint32_t shift, int x, int y);

int FLMMixerSlotCount(int track) {
    NSInteger off = FLMAnchorField(@"mixer_track_slot_count");
    uint8_t *rec = off >= 0 && track >= 0 && track <= FLMMixerLastInsert() ? trackRecord(track) : NULL;
    int n = rec ? *(int *)(rec + off) : -1;
    return n >= 1 && n <= 25 ? n : -1;
}

// FL's slot list, its "+" and its menus act on FL's current mixer track: the strip is made current first, as a click on
// it in FL's mixer does (FL's own function; Master too).
static BOOL makeCurrent(int track) {
    SetCurrentFn setCurrent = FLMAnchor(@"mixer_set_current");
    void *form = FLMFormInstance(@"TFXForm");
    if (!setCurrent || !form || track < 0 || track > FLMMixerLastInsert()) return NO;
    if (FLMMixerCurrent() != track) setCurrent(form, track, 1);
    return FLMMixerCurrent() == track;
}

void *FLMMixerFormField(NSString *cls, NSString *anchor) {
    void *form = FLMFormInstance(cls);
    NSInteger off = FLMAnchorField(anchor);
    return form && off >= 0 ? *(void **)((uint8_t *)form + off) : NULL;
}

// One of FL's popup menus at a screen point (Cocoa's, bottom left origin), with `component` as the control it pops for,
// as FL's buttons pop theirs. Modal: returns once the menu is closed.
BOOL FLMMenuPopup(void *menu, void *component, NSPoint at) {
    NSInteger comp = FLMAnchorField(@"popup_component"), slot = FLMAnchorField(@"popup_vmt_popup");
    if (!menu || !component || comp < 0 || slot < 0) return NO;
    *(void **)((uint8_t *)menu + comp) = component;
    PopupFn show = *(PopupFn *)(*(uint8_t **)menu + slot);
    NSScreen *screen = NSScreen.screens.firstObject;  // FL's screen pixels run down from the main screen's top
    CGFloat top = NSMaxY(screen.frame), scale = screen.backingScaleFactor;
    show(menu, (int)round(at.x * scale), (int)round((top - at.y) * scale));
    return YES;
}

static uint8_t *slotObject(int track, int slot) {
    NSInteger slots = FLMAnchorField(@"mixer_track_slots");
    uint8_t *record = track >= 0 && track <= FLMMixerLastInsert() ? trackRecord(track) : NULL;
    return record && slots >= 0 && slot >= 0 && slot < 25 ? *(uint8_t **)(record + slots + slot * 8) : NULL;
}

void *FLMMixerSlotObject(int track, int slot) { return slotObject(track, slot); }

BOOL FLMMixerMakeCurrent(int track) { return makeCurrent(track); }

static void stayPut(double x, double y) {}

BOOL FLMMixerAddSlotClick(int track, int button, BOOL shift, NSPoint at) {
    MouseDownFn down = (MouseDownFn)FLMResolve(@"AddFxButtonMouseDown", @"TFXForm");
    void *form = FLMFormInstance(@"TFXForm"), *plus = FLMMixerFormField(@"TFXForm", @"fx_add_slot_button");
    NSInteger menuOff = FLMAnchorField(@"control_popup_menu");
    if (!down || !form || !plus || menuOff < 0 || !FLMAnchor(@"set_cursor_pos") || !makeCurrent(track)) {
        FLMLog(@"slot list +: mixer %d unavailable", track);
        return NO;
    }
    int before = FLMMixerSlotCount(track);
    // FL's handler: Shift adds a slot, right the picker, middle FL's menu. Its Shift path also moves the mouse onto
    // FL's own + (pushed down a row); that + isn't the one pressed here, so the mouse stays.
    void **warp = FLMAnchor(@"set_cursor_pos"), *own = warp ? *warp : NULL;
    if (warp) *warp = (void *)stayPut;
    down(form, plus, button, shift ? 1 : 0, 0, 0);
    if (warp) *warp = own;
    void *menu = *(void **)((uint8_t *)plus + menuOff);
    FLMLog(@"slot list +: mixer %d button %d%@, %d slots before, %@", track, button, shift ? @" Shift" : @"", before,
           menu ? @"FL's menu for the next slot" : @"no menu");
    // A plain click leaves FL's slot menu on the button, pointed at the next slot, for the button's own popup to show.
    if (button == 0 && !shift && menu) FLMMenuPopup(menu, plus, at);
    return YES;
}

BOOL FLMMixerLatencyMenu(int track, NSPoint at) {
    void *clock = FLMMixerFormField(@"TFXForm", @"fx_input_latency_button"), *menu = FLMMixerFormField(@"TFXForm", @"fx_delay_menu");
    if (!clock || !menu || !makeCurrent(track)) {
        FLMLog(@"latency menu for mixer %d: unavailable", track);
        return NO;
    }
    return FLMMenuPopup(menu, clock, at);
}

// Dev (checks): a plug-in into a slot by its name in FL's plug-in database, the way FL's assistant (ilmcp.addEffect)
// does it: FL's entry "insert effect plugin", then the slot's own load.
NSString *FLMMixerInsertEffect(int track, int slot, NSString *name) {
    void (*presetPath)(void **, const void *, int32_t) = FLMAnchor(@"plugin_db_preset_path");
    void (*saveInsert)(void *, const void *, int32_t, int32_t) = FLMAnchor(@"undo_save_insert_effect");
    void (*release)(void **) = FLMAnchor(@"fpc_unicodestr_release");
    void **undo = FLMAnchor(@"undo_manager");
    NSInteger load = FLMAnchorField(@"rack_load_preset");
    uint8_t *rack = slotObject(track, slot);
    if (!presetPath || !saveInsert || !release || !undo || !*undo || load < 0 || !rack) return @"unavailable";
    void *path = NULL;
    if (![name hasPrefix:@"/"]) presetPath(&path, FLMFpcConstString(name), 1);  // a full path: that preset file itself
    int64_t length = path ? *(int64_t *)((uint8_t *)path - 8) : 0;  // the FPC string's length, 8 bytes before its text
    NSString *file = length > 0 && length < 4096 ? [NSString stringWithCharacters:path length:(NSUInteger)length] : nil;
    if (path) release(&path);
    if ([name hasPrefix:@"/"] && [NSFileManager.defaultManager fileExistsAtPath:name]) file = name;
    if (!file) return [name stringByAppendingString:@" isn't in FL's plug-in database"];
    saveInsert(*undo, FLMFpcConstString(@"insert effect plugin"), track, slot);
    ((void (*)(void *, int32_t, const void *, int32_t, int32_t, int32_t))(*(void ***)rack)[load / 8])(rack, -2, FLMFpcConstString(file), 0, 1, 1);
    FLMLog(@"inserted %@ into mixer track %d slot %d", file, track, slot);
    return nil;
}

// ---- channels ----

static uint8_t *channel(int index) {
    void **list = FLMAnchor(@"channels_object");
    ChannelAtFn at = FLMAnchor(@"channel_at");
    return (list && *list && at) ? at(*list, index) : NULL;
}

int FLMChannelCount(void) {
    void **list = FLMAnchor(@"channels_object");
    NSInteger off = FLMAnchorField(@"channels_count");
    return (list && *list && off >= 0) ? *(int *)((uint8_t *)*list + off) : -1;
}

BOOL FLMChannelControlled(int index) {
    ChannelTestFn controlled = FLMAnchor(@"channel_is_controlled");
    uint8_t *ch = channel(index);
    return !controlled || !ch || controlled(ch);
}

int FLMChannelMixer(int index) {
    NSInteger off = FLMAnchorField(@"channel_target_mixer");
    uint8_t *ch = off < 0 ? NULL : channel(index);
    return ch ? *(int *)(ch + off) : -1;
}

BOOL FLMChannelSetMixer(int index, int mixer) {
    int32_t (*rec)(uint32_t event, int32_t value, uint32_t flags) = FLMAnchor(@"process_rec_event");
    NSInteger base = FLMAnchorField(@"channel_rec_base");
    uint8_t *ch = base < 0 ? NULL : channel(index);
    BOOL (*hasTrack)(void *) = FLMAnchor(@"channel_has_track");
    NSDictionary<NSString *, NSNumber *> *f = FLMAnchorFields(@[@"channel_target_mixer", @"engine_lock_enter", @"engine_lock_leave",
                                                                 @"channel_ui_view", @"channel_ui_refresh_slot"]);
    void **lock = FLMAnchor(@"engine_lock"), **ui = FLMAnchor(@"channel_ui");
    if (!rec || !ch || !hasTrack || !f || !lock || !*lock || !ui || !*ui || mixer < 0 || mixer > FLMMixerLastInsert()) return NO;
    if (!hasTrack(ch)) {
        // Its target mixer track event (base + 8), written as channels.setTargetFxTrack writes it:
        // REC_Control | REC_NoSaveUndo.
        rec((uint32_t)(*(int *)(ch + base) + 8), mixer, 0x83DD);
    } else {
        // FL's event would move an instrument track's mixer track to `mixer` (one entry per step, the strips between
        // shifted): FL's own write for every other channel instead, under its lock, then its refresh.
        void *l = *lock;
        ((void (*)(void *))(*(void ***)l)[f[@"engine_lock_enter"].integerValue / 8])(l);
        *(int *)(ch + f[@"channel_target_mixer"].integerValue) = mixer;
        ((void (*)(void *))(*(void ***)l)[f[@"engine_lock_leave"].integerValue / 8])(l);
        // The view FL refreshes after that write.
        void *view = *(void **)((uint8_t *)*ui + f[@"channel_ui_view"].integerValue);
        if (view) ((void (*)(void *, int, int))(*(void ***)view)[f[@"channel_ui_refresh_slot"].integerValue / 8])(view, -1, 1);
    }
    return FLMChannelMixer(index) == mixer;
}

int FLMChannelType(int index) {
    NSInteger off = FLMAnchorField(@"channel_type");
    uint8_t *ch = off < 0 ? NULL : channel(index);
    return ch ? *(int *)(ch + off) : -1;
}

uint32_t FLMChannelColor(int index) {
    NSInteger off = FLMAnchorField(@"channel_color");
    uint8_t *ch = off < 0 ? NULL : channel(index);
    return ch ? *(uint32_t *)(ch + off) & 0xFFFFFF : FLMNoColor;
}

BOOL FLMMixerDock(int track, NSString *side) { return FLMNativeDock(track, side); }  // DockToLMenuClick's steps, no menu item

// ---- FL's own strip inserts and deletes ----

typedef void (*InsertAtFn)(int at, int n, int flags);
static InsertAtFn origInsertAt;
static DeleteListFn origDeleteList;
static NSMutableArray<NSArray *> *gMixerStructure;

static BOOL recordable(void) { return NSThread.isMainThread && !FLMUndoBusy(); }

static void insertAtHook(int at, int n, int flags) {
    int before = FLMMixerLastInsert();
    BOOL record = recordable();
    origInsertAt(at, n, flags);
    for (int k = 0; record && k < FLMMixerLastInsert() - before; k++) [gMixerStructure addObject:@[@"+", @(at + k)]];
}

static NSString *_Nullable (^gVeto)(NSIndexSet *strips);

void FLMMixerStructureVeto(NSString *_Nullable (^veto)(NSIndexSet *strips)) { gVeto = [veto copy]; }

static void deleteListHook(const int32_t *strips, long high, uint8_t flags) {
    NSMutableIndexSet *gone = [NSMutableIndexSet indexSet];
    for (long i = 0; strips && i <= high && i < 502; i++)
        if (strips[i] >= 1 && strips[i] <= 500) [gone addIndex:(NSUInteger)strips[i]];
    int before = FLMMixerLastInsert();
    BOOL record = recordable();
    NSString *refused = record && gVeto && gone.count ? gVeto(gone) : nil;
    if (refused) {  // before FL's compound entry: nothing deleted, nothing recorded
        FLMLog(@"mixer: FL's delete of %lu strips refused: %@", (unsigned long)gone.count, refused);
        return;
    }
    origDeleteList(strips, high, flags);
    if (!record || FLMMixerLastInsert() >= before) return;
    [gone enumerateIndexesWithOptions:NSEnumerationReverse usingBlock:^(NSUInteger s, BOOL *stop) {  // the highest first
        [gMixerStructure addObject:@[@"-", @(s)]];
    }];
}

BOOL FLMMixerStructureStart(void) {
    static BOOL started, ok;
    if (started) return ok;
    started = YES;
    gMixerStructure = [NSMutableArray array];
    ok = FLMInlineHookAnchor(@"mixer_insert_at", (void *)insertAtHook, (void **)&origInsertAt) &&
         FLMInlineHookAnchor(@"mixer_delete_list", (void *)deleteListHook, (void **)&origDeleteList);
    return ok;
}

NSArray<NSArray *> *FLMMixerStructure(BOOL clear) {
    NSArray *out = [gMixerStructure copy] ?: @[];
    if (clear) [gMixerStructure removeAllObjects];
    return out;
}
