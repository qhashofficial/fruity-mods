// FL's own ways into the step (instr_hooks.h).
#import "instr_hooks.h"
#import <Cocoa/Cocoa.h>
#import <pthread.h>
#import "fl_geometry.h"
#import "actions.h"
#import "fl_mixer.h"
#import "fl_undo.h"
#import "menu.h"
#import "anchors.h"
#import "fl_playlist.h"
#import "fpc.h"
#import "hooks.h"
#import "inline_hook.h"
#import "instrument.h"
#import "log.h"
#import "model.h"
#import "settings.h"

typedef uint32_t (*AddFileFn)(void *form, uint32_t track, const void *path, int32_t insertTrack, uint32_t flags, int32_t mixer);
static AddFileFn gAddFile;

// A generator preset (a .fst that is neither an effect preset nor a mixer state, by FL's own test), on any track: a
// drop does what the + does, so a track that can't take it gets a new track right below, in its group.
static BOOL takes(uint32_t track, const void *path) {
    NSDictionary *s = FLMSettings.shared.all;
    char (*kind)(const void *, int32_t, int32_t) = FLMAnchor(@"preset_is_kind");
    if (![s[@"ableton_mode"] boolValue] || ![s[@"sync.fl_instrument_tracks"] boolValue] || !kind || track < 1 || track > 500) return NO;
    return [FLMFpcString(path).pathExtension.lowercaseString isEqual:@"fst"] && !kind(path, 0x32, 1) && !kind(path, 0x40, 0);
}

// FL's calls of one action become one step: its Add instrument and Track mode call it once per selected free track, its
// drop of several files once per file with the next track each time.
static NSMutableArray<NSArray *> *gPending;  // @[track, file]

static uint32_t addFileHook(void *form, uint32_t track, const void *path, int32_t insertTrack, uint32_t flags, int32_t mixer) {
    if (!pthread_main_np() || FLMInstrumentRunning() || !takes(track, path)) return gAddFile(form, track, path, insertTrack, flags, mixer);
    NSString *file = FLMFpcString(path);
    FLMLog(@"instrument: FL's creation of %@ on track %u taken by the step", file.lastPathComponent, track);
    if (!gPending) gPending = [NSMutableArray array];
    if (!gPending.count)
        dispatch_async(dispatch_get_main_queue(), ^{  // once FL's caller has returned
            NSArray *pairs = [gPending copy];
            [gPending removeAllObjects];
            FLMInstrumentAddPresets(pairs, nil);
        });
    for (NSArray *pair in gPending)
        if ([pair[0] isEqual:@(track)]) return 1;  // one instrument per track
    [gPending addObject:@[@(track), file]];
    return 1;
}

void FLMInstrumentHooksStart(void) {
    FLMHooksOnEngineLoaded(^{
        if (!FLMInlineHookAnchor(@"sync_playlist_add_file", (void *)addFileHook, (void **)&gAddFile))
            FLMLog(@"instrument: FL's instrument track creation not hooked: drops and FL's own + stay FL's");
    });
}

uint32_t FLMInstrumentDropDev(int track, NSString *path) {
    AddFileFn add = FLMAnchor(@"sync_playlist_add_file");  // the hooked entry, as FL's drop calls it
    void **form = FLMAnchor(@"playlist_form");
    return add && form && *form ? add(*form, (uint32_t)track, FLMFpcConstString(path), 1, 0, -1) : 0;
}

// ---- F8 on a track: FL's plugin picker opened from the Playlist for the first selected track ----

typedef void (*PickerToggleFn)(int32_t a, int32_t mode, int64_t target);
typedef void (*PickFn)(void *form, uint8_t how);
static PickerToggleFn gToggle;
static PickFn gPick;
static int gPickerTrack;  // the track the open picker is for; 0: FL's own

// The Playlist has the keyboard: the key window's first responder is inside FL's Playlist form or, FL's docked windows
// sharing its main window, the main form's active control is.
BOOL FLMPlaylistHasKeyboard(void) {
    NSView *playlist = FLMPlaylistFormView();
    if (!playlist || NSApp.modalWindow) return NO;
    id responder = NSApp.keyWindow.firstResponder;
    if ([responder isKindOfClass:NSView.class] && [(NSView *)responder isDescendantOf:playlist]) return YES;
    void **main = FLMAnchor(@"main_form");
    NSInteger off = FLMAnchorField(@"form_active_control");
    void *active = main && *main && off >= 0 ? *(void **)((uint8_t *)*main + off) : NULL;
    NSView *view = active ? FLMControlView(active) : nil;
    return view && [view isDescendantOf:playlist];
}

// The track a picker that opens now is for: the first selected track, when F8 came from the Playlist and the track is a
// sync track (an unsync track has no mixer track: the picker is FL's).
static int pickerTrack(void) {
    NSDictionary *s = FLMSettings.shared.all;
    if (![s[@"ableton_mode"] boolValue] || ![s[@"sync.picker_on_track"] boolValue] || !FLMPlaylistHasKeyboard()) return 0;
    NSIndexSet *selected = FLMPlaylistSelection();
    FLMModel *m = selected.count ? FLMModelRead() : nil;
    int track = (int)selected.firstIndex;
    return m && FLMSyncRank(m, track) >= 1 && FLMSyncRank(m, track) < 500 ? track : 0;
}

// The picker's items (an FPC TList: its array and count) and one item's kind (0 generator, 1 effect, ...) and file.
static NSDictionary *pickerFields(void) {
    return FLMAnchorFields(@[@"sync_picker_items", @"sync_picker_index", @"sync_tlist_items", @"sync_tlist_count", @"sync_picker_item_kind",
                             @"sync_picker_item_path"]);
}

static void *_Nullable pickerItem(void *form, int i, NSDictionary *f) {
    uint8_t *list = f && form ? *(uint8_t **)((uint8_t *)form + [f[@"sync_picker_items"] integerValue]) : NULL;
    void **items = list ? *(void ***)(list + [f[@"sync_tlist_items"] integerValue]) : NULL;
    return items && i >= 0 && i < *(int32_t *)(list + [f[@"sync_tlist_count"] integerValue]) ? items[i] : NULL;
}

// The kind of the item a pick loads (0 generator, 1 effect, ...), -1 when none.
static int pickedKind(void *form) {
    NSDictionary *f = pickerFields();
    uint8_t *item = f ? pickerItem(form, *(int32_t *)((uint8_t *)form + [f[@"sync_picker_index"] integerValue]), f) : NULL;
    return item ? *(int32_t *)(item + [f[@"sync_picker_item_kind"] integerValue]) : -1;
}

static void toggleHook(int32_t a, int32_t mode, int64_t target) {
    void **form = FLMAnchor(@"sync_plugin_picker_form");
    if (form && !*form) gPickerTrack = target < 0 ? pickerTrack() : 0;  // it opens now (FL creates it only then)
    if (form && !*form && gPickerTrack) FLMLog(@"picker: opened from the Playlist for track %d", gPickerTrack);
    gToggle(a, mode, target);
}

// A pick with the picker open for a track: its effect goes to the track's own mixer track (FL's current one, made so
// first), its generator, which FL adds as a new channel in its own entry, onto the track through the step.
static void pickHook(void *form, uint8_t how) {
    int track = gPickerTrack;
    NSInteger target = FLMAnchorField(@"sync_picker_target");
    if (track <= 0 || !form || target < 0 || *(int64_t *)((uint8_t *)form + target) >= 0 || FLMInstrumentRunning()) {
        gPick(form, how);
        return;
    }
    gPickerTrack = 0;
    FLMModel *m = FLMModelRead();
    int strip = m ? FLMOwnStrip(m, track) : -1, channels = FLMChannelCount();
    int *recording = FLMAnchor(@"recording_count");
    if (strip < 1 && m && pickedKind(form) == 1) {  // an effect for a track past the mixer: its strip first, one step
        if (recording && *recording) {
            FLMHint(@"Not while recording");
            return;
        }
        if (FLMUndoBusy() || !FLMUndoBegin(@"Add effect", FLMUndoAreaPlaylist)) {
            FLMHint(@"FL's undo history is not available: nothing changed");
            return;
        }
        NSMutableArray *ops = [NSMutableArray array];
        for (int x = m.mixerLast; x < FLMSyncRank(m, track); x++) [ops addObject:@{@"op": @"mx_insert_after", @"track": @(x)}];
        FLMOpsRun(ops, ^(NSString *e) {
            if (!e && FLMMixerSelectRepaint(FLMSyncRank(m, track), NO)) gPick(form, how);
            else FLMHint(e ?: @"The mixer is full");
            FLMUndoEnd();
        });
        return;
    }
    if (strip >= 1 && FLMMixerCurrent() != strip) FLMMixerSelectRepaint(strip, NO);
    gPick(form, how);
    if (channels < 0 || FLMChannelCount() != channels + 1) return;  // an effect (or nothing): FL's own result stands
    FLMLog(@"picker: channel %d picked for track %d", channels, track);
    dispatch_async(dispatch_get_main_queue(), ^{ FLMInstrumentAdopt(track, channels, nil); });  // FL's entry is the newest
}

void FLMPickerHooksStart(void) {
    FLMHooksOnEngineLoaded(^{
        if (!FLMInlineHookAnchor(@"plugin_picker_toggle", (void *)toggleHook, (void **)&gToggle) ||
            !FLMInlineHookAnchor(@"sync_plugin_picker_pick", (void *)pickHook, (void **)&gPick))
            FLMLog(@"picker: FL's plugin picker not hooked: F8 stays FL's");
    });
}

NSDictionary *FLMPickerState(void) {
    void **form = FLMAnchor(@"sync_plugin_picker_form");
    id responder = NSApp.keyWindow.firstResponder;
    return @{@"track": @(gPickerTrack), @"open": @(form && *form), @"focused": @(FLMPlaylistHasKeyboard()),
             @"responder": responder ? NSStringFromClass([responder class]) : @"none"};
}

NSString *FLMPickerPickDev(int kind, NSString *name) {
    void **form = FLMAnchor(@"sync_plugin_picker_form");
    NSDictionary *f = pickerFields();
    PickFn pick = FLMAnchor(@"sync_plugin_picker_pick");  // the hooked entry, as FL's mouse calls it
    if (!form || !*form || !f || !pick) return @"the picker isn't open";
    int i = 0;
    for (uint8_t *item; (item = pickerItem(*form, i, f)); i++) {
        NSString *file = FLMFpcString(*(void **)(item + [f[@"sync_picker_item_path"] integerValue])).lastPathComponent.stringByDeletingPathExtension;
        if (*(int32_t *)(item + [f[@"sync_picker_item_kind"] integerValue]) != kind || (name.length && ![file isEqual:name])) continue;
        *(int32_t *)((uint8_t *)*form + [f[@"sync_picker_index"] integerValue]) = i;
        pick(*form, 0);
        return nil;
    }
    return [NSString stringWithFormat:@"no item of kind %d named %@ among %d", kind, name, i];
}
