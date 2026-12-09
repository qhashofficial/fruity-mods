// FL's own functions of an effect slot, for any strip (fl_slots.h).
#import "fl_slots.h"
#import <Cocoa/Cocoa.h>
#import "anchors.h"
#import "fl_events.h"
#import "fl_mixer.h"
#import "fl_native.h"
#import "fpc.h"
#import "hooks.h"
#import "log.h"

// FL's handlers of its slot list call FL's slot functions on its current mixer track and its current slot (anchor
// mixer_current_slot); so does this file.

typedef void (*RackIntFn)(void *rack, int value);
typedef uint8_t (*VisibleFn)(void *control);
typedef void (*RackRenameFn)(void *rack, int x, int y, int zero);
typedef void (*SlotFn)(uint32_t track, uint32_t slot);
typedef uint64_t (*SwapFn)(int index, int undo);
typedef void (*PickerFn)(int zero, int mode, int64_t target);
typedef void (*ItemFn)(void *item);
typedef int64_t (*RecFn)(uint32_t event, int64_t value, uint32_t flags);
typedef uint8_t (*KindFn)(const void *file, int kind, int flag);
typedef void (*SaveSlotFn)(void *undo, const void *name, int32_t track, int32_t slot);
typedef void (*SaveTrackFn)(void *undo, const void *name, int32_t track);
typedef int32_t (*FirstFreeFn)(int32_t track);
typedef void (*LoadFileFn)(int32_t track, const void *file);
typedef void (*LoadPresetFn)(void *rack, int32_t kind, const void *file, int32_t zero, int32_t a, int32_t b);

#define AT(obj, off, type) (*(type *)((uint8_t *)(obj) + (off)))
#define VMT_FN(obj, off, type) (*(type *)(*(uint8_t **)(obj) + (off)))

static NSInteger field(NSString *name) { return FLMAnchorField(name); }

// The slot's object once its strip is FL's current track and it is FL's current slot; NULL when that can't be.
static uint8_t *current(int track, int slot) {
    uint8_t *rack = slot >= 0 && slot < 25 ? FLMMixerSlotObject(track, slot) : NULL;
    void **cur = FLMAnchor(@"mixer_current_slot");
    if (!rack || !cur || !FLMNativeSafe() || !FLMMixerMakeCurrent(track)) return NULL;
    *cur = rack;
    return rack;
}

// FL's screen pixels (down from the main screen's top) of a Cocoa screen point, as FLMMenuPopup converts it.
static void flPixels(NSPoint at, int *x, int *y) {
    NSScreen *screen = NSScreen.screens.firstObject;
    CGFloat scale = screen.backingScaleFactor;
    *x = (int)round(at.x * scale);
    *y = (int)round((NSMaxY(screen.frame) - at.y) * scale);
}

BOOL FLMSlotLoaded(int track, int slot) { return FLMNativeSlotLoaded(track, slot); }

BOOL FLMSlotMenu(int track, int slot, NSPoint at, BOOL list) {
    uint8_t **arrows = FLMAnchor(@"mixer_slot_arrow_button");
    void *menu = FLMMixerFormField(@"TFruityLoopsMainForm", @"main_plugin_menu"), *fx = FLMFormInstance(@"TFXForm");
    NSInteger tag = field(@"menu_item_tag"), flag = field(@"fx_menu_list_flag");
    uint8_t *rack = arrows && menu && fx && tag >= 0 && flag >= 0 ? current(track, slot) : NULL;
    uint8_t *arrow = rack ? *(uint8_t **)((uint8_t *)arrows + slot * 0x20) : NULL;  // FL's arrow of that row (stride 0x20)
    if (!arrow) {
        FLMLog(@"slot menu for mixer %d slot %d: unavailable", track, slot);
        return NO;
    }
    AT(arrow, tag, void *) = rack;  // FL's arrows carry their slot in Tag (PluginMenuPopup reads it)
    AT(fx, flag, uint8_t) = list ? 1 : 0;
    FLMLog(@"slot menu for mixer %d slot %d%@", track, slot, list ? @" (its plug-in list)" : @"");
    return FLMMenuPopup(menu, arrow, at);
}

BOOL FLMSlotPicker(int track, int slot) {
    PickerFn open = FLMAnchor(@"plugin_picker_toggle");
    NSInteger target = field(@"fx_slot_target");
    uint8_t *rack = open && target >= 0 ? current(track, slot) : NULL;
    if (!rack) return NO;
    open(0, 1, AT(rack, target, int));  // as the arrow's OnMouseDown (right button) and AddFxButtonMouseDown open it
    FLMLog(@"plug-in picker for mixer %d slot %d", track, slot);
    return YES;
}

BOOL FLMSlotMore(int track, int slot) {
    void *item = FLMMixerFormField(@"TFruityLoopsMainForm", @"main_fx_more_menu");
    NSInteger click = field(@"menu_item_vmt_click");
    if (!item || click < 0 || !current(track, slot)) return NO;
    VMT_FN(item, click, ItemFn)(item);  // as the arrow's OnMouseDown does for the middle button
    return YES;
}

BOOL FLMSlotToggleEditor(int track, int slot) {
    NSInteger toggle = field(@"rack_vmt_toggle_editor");
    uint8_t *rack = toggle >= 0 && FLMSlotLoaded(track, slot) ? current(track, slot) : NULL;
    if (!rack) return NO;
    VMT_FN(rack, toggle, RackIntFn)(rack, -1);  // as FL's release on the slot's name
    return YES;
}

int FLMSlotEditorShown(int track, int slot) {
    NSInteger holder = field(@"rack_editor_holder"), formAt = field(@"plugin_wrapper_form"), visible = field(@"control_vmt_visible");
    uint8_t *rack = holder >= 0 && formAt >= 0 && visible >= 0 && FLMSlotLoaded(track, slot) ? FLMMixerSlotObject(track, slot) : NULL;
    uint8_t *wrapper = rack ? AT(rack, holder, uint8_t *) : NULL, *form = wrapper ? AT(wrapper, formAt, uint8_t *) : NULL;
    if (!rack || !wrapper) return -1;
    return form && (VMT_FN(form, visible, VisibleFn)(form) & 1);  // FL's own test of a shown editor
}

BOOL FLMSlotRename(int track, int slot, NSPoint at) {
    NSInteger rename = field(@"rack_vmt_rename");
    uint8_t *rack = rename >= 0 && FLMSlotLoaded(track, slot) ? current(track, slot) : NULL;
    if (!rack) return NO;
    int x, y;
    flPixels(at, &x, &y);
    VMT_FN(rack, rename, RackRenameFn)(rack, x, y, 0);  // as FL's Shift or middle release on the slot's name
    return YES;
}

BOOL FLMSlotEnable(int track, int slot, BOOL on) {
    RecFn rec = FLMAnchor(@"process_rec_event");
    if (!rec || slot < 0 || slot >= FLMMixerSlotCount(track) || !FLMMixerSlotObject(track, slot) || !FLMNativeSafe()) return NO;
    // As the switch's OnClick (TFXForm.MixSend1WheelChange): FL's "knob tweak" entry; the event names its strip.
    rec(FLMEventSlotOn(track, slot), on ? 1 : 0, 0x3DD);
    return YES;
}

static BOOL slotCall(NSString *anchor, int track, int slot) {
    SlotFn fn = FLMAnchor(anchor);
    if (!fn || !current(track, slot)) return NO;
    fn((uint32_t)track, (uint32_t)slot);
    return YES;
}

// The switch's OnMouseDown with Command.
BOOL FLMSlotSolo(int track, int slot) { return slotCall(@"fx_slot_solo", track, slot); }
BOOL FLMSlotLock(int track, int slot) { return slotCall(@"fx_slot_lock", track, slot); }  // the same, Shift

BOOL FLMSlotLocked(int track, int slot) {
    NSInteger off = field(@"rack_solo_locked");
    uint8_t *rack = off >= 0 ? FLMMixerSlotObject(track, slot) : NULL;
    return rack && AT(rack, off, uint8_t);
}

BOOL FLMSlotMove(int track, int from, int to) {
    SlotFn move = FLMAnchor(@"fx_slot_move");
    int count = FLMMixerSlotCount(track);
    if (!move || from < 0 || from >= count || to < 0 || to > count || to == from || to == from + 1 || !current(track, from)) return NO;
    move((uint32_t)from, (uint32_t)to);  // FL's drop of a slot on its list: "move effect slot"
    FLMLog(@"slot of mixer %d moved from %d to before %d", track, from, to);
    return YES;
}

int FLMSlotSwap(int track, int slot, int with) {
    SwapFn swap = FLMAnchor(@"fx_slot_swap");
    NSInteger at = field(@"rack_slot");
    int count = FLMMixerSlotCount(track);
    uint8_t *rack = swap && at >= 0 && count > 1 && slot < count && with >= -1 && with <= count && with != slot ? current(track, slot) : NULL;
    if (!rack) return -1;
    // FormMouseWheel with Shift: the current slot swapped with `with` (modulo the count), FL's own entry.
    swap(with, 1);
    return AT(rack, at, int);  // FL moved the slot objects: this one is where the plug-in is now
}

void *FLMSlotListControl(int slot, BOOL led) {
    uint8_t **controls = FLMAnchor(led ? @"mixer_slot_switch" : @"mixer_slot_mix_wheel");
    return controls && slot >= 0 && slot < 25 ? *(uint8_t **)((uint8_t *)controls + slot * 0x20) : NULL;  // FL's rows, stride 0x20
}

BOOL FLMSlotControlMenu(int track, int slot, BOOL led, NSPoint at) {
    void *menu = FLMMixerFormField(@"TFruityLoopsMainForm", @"main_wheel_menu");
    void *control = menu && current(track, slot) ? FLMSlotListControl(slot, led) : NULL;
    if (!control) {
        FLMLog(@"knob menu for mixer %d slot %d: unavailable", track, slot);
        return NO;
    }
    return FLMMenuPopup(menu, control, at);
}

// ---- files dropped on a slot (TFXForm's drop) ----

NSString *const FLMSlotNotEffect = @"not an effect", *const FLMSlotFull = @"no free slot", *const FLMSlotUnavailable = @"unavailable";

BOOL FLMSlotFileIsEffect(NSString *path) {
    KindFn kind = FLMAnchor(@"preset_is_kind");
    return kind && path.length && (kind(FLMFpcConstString(path), 0x32, 1) & 1);
}

NSString *FLMSlotDropFile(int track, int slot, NSString *path) {
    void **undo = FLMAnchor(@"undo_manager");
    if (!undo || !*undo || !FLMNativeSafe()) return FLMSlotUnavailable;
    if (!FLMSlotFileIsEffect(path)) return FLMSlotNotEffect;
    const void *file = FLMFpcConstString(path);
    // The strip, in the order of TFXForm's drop: its entry (a snapshot of the whole strip), the first free slot, then
    // the load.
    if (slot < 0) {
        SaveTrackFn save = FLMAnchor(@"undo_save_track_effect");
        FirstFreeFn free = FLMAnchor(@"fx_first_free_slot");
        LoadFileFn load = FLMAnchor(@"fx_load_file");
        int count = FLMMixerSlotCount(track);
        BOOL room = count < 25;  // one more slot can be added, or one is empty
        for (int k = 0; k < count && !room; k++) room = !FLMSlotLoaded(track, k);
        if (!save || !free || !load || count < 1 || !FLMMixerMakeCurrent(track)) return FLMSlotUnavailable;
        if (!room) return FLMSlotFull;  // checked first: FL's first-free adds a slot, which the entry must hold
        save(*undo, FLMFpcConstString(@"insert effect plugin"), track);
        free(track);
        load(track, file);
        FLMLog(@"dropped %@ on mixer %d", path.lastPathComponent, track);
        return nil;
    }
    NSInteger loadPreset = field(@"rack_load_preset");
    BOOL loaded = FLMSlotLoaded(track, slot);
    SaveSlotFn save = FLMAnchor(loaded ? @"undo_save_replace_effect" : @"undo_save_insert_effect");
    uint8_t *rack = save && loadPreset >= 0 && slot < FLMMixerSlotCount(track) ? current(track, slot) : NULL;
    if (!rack) return FLMSlotUnavailable;
    save(*undo, FLMFpcConstString(loaded ? @"replace effect plugin" : @"insert effect plugin"), track, slot);
    VMT_FN(rack, loadPreset, LoadPresetFn)(rack, -1, file, 0, 1, 1);  // FL's kind for a file dropped on a slot
    FLMLog(@"dropped %@ on mixer %d slot %d%@", path.lastPathComponent, track, slot, loaded ? @" (replaced)" : @"");
    return nil;
}
