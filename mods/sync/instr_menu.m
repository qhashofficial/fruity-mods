// FL's Add instrument menu for a track (instr_menu.h).
#import "instr_menu.h"
#import "anchors.h"
#import "commands.h"
#import "fl_mixer.h"
#import "fl_playlist.h"
#import "fpc.h"
#import "hooks.h"
#import "inline_hook.h"
#import "instr_rules.h"
#import "instrument.h"
#import "log.h"
#import "menu.h"
#import "settings.h"
#import "track_menu.h"

typedef void *(*AddItemFn)(void *parent, int32_t index, const void *caption, void *code, void *data);

static int gTrack;                  // the track the menu was shown for; 0: FL's own popup
static BOOL gInPopup;               // inside our popup call
static uint64_t gShown;             // counts our popups (a pick's expiry knows its popup)
static NSMutableArray<NSValue *> *gItems;           // our top-level items in FL's menu (children go with them)
static NSMutableArray<dispatch_block_t> *gActions;  // an item's data is its index here
static NSMutableArray<NSString *> *gCaptions;       // dev
static NSString *gLastPick = @"none";               // dev: "inside" / "after" the popup call, or "none"
static FLMEventHandler gOrigPopup, gOrigMore;
static BOOL gMore;  // FL's "More plugins…" list is up (its pick comes when it closes)
static int32_t (*gOrigAdd)(void *arr, const void *path, uint32_t flags);

static NSDictionary *setting(void) { return FLMSettings.shared.all; }

static void *menuOf(void) {
    void **form = FLMAnchor(@"main_form");
    NSInteger field = FLMAnchorField(@"sync_form_add_instrument_menu");
    return form && *form && field >= 0 ? *(void **)((uint8_t *)*form + field) : NULL;
}

// FPC TNotifyEvent as code(data, sender): data is the action's index. Runs once FL's menu is done with the click.
static void clicked(void *data, void *sender) {
    long i = (long)data;
    if (i < 0 || i >= (long)gActions.count) return;
    gTrack = 0;  // a pick of our sections: no later call of FL's is this menu's
    dispatch_async(dispatch_get_main_queue(), gActions[(NSUInteger)i]);
}

// An item: with an action a row; without one a section's heading, FL's own ("-" and its text, as FL makes its category
// headings), "-" alone a separator; `submenu`: a row whose children are added to it, no action of its own.
static void *addItemAs(void *parent, int index, NSString *caption, dispatch_block_t _Nullable action, BOOL submenu) {
    AddItemFn add = FLMAnchor(@"menu_add_item");
    if (!add || !parent) return NULL;
    long k = action ? (long)gActions.count : -1;
    if (action) [gActions addObject:[action copy]];
    NSString *shown = [caption stringByReplacingOccurrencesOfString:@"&" withString:@"&&"];
    if (!action && !submenu && ![caption isEqual:@"-"]) shown = [@"-" stringByAppendingString:shown];
    void *item = add(parent, index, FLMFpcConstString(shown), action ? (void *)clicked : NULL, (void *)k);
    [gCaptions addObject:caption];
    return item;
}

static void *addItem(void *parent, int index, NSString *caption, dispatch_block_t _Nullable action) {
    return addItemAs(parent, index, caption, action, NO);
}

static void removeOurs(void) {
    void (*freeObject)(void *) = FLMAnchor(@"sync_object_free");
    for (NSValue *v in gItems)
        if (freeObject && v.pointerValue) freeObject(v.pointerValue);
    [gItems removeAllObjects];
}

// "Last used" (existing files, setting sync.recent_shown) and "Copy with preset" (every instrument channel) at the top.
static void insertSections(void *root, int track) {
    int at = 0, shown = [setting()[@"sync.recent_shown"] intValue];
    NSArray *recent = [setting()[@"sync.recent_instruments"] isKindOfClass:NSArray.class] ? setting()[@"sync.recent_instruments"] : @[];
    NSMutableArray<NSString *> *files = [NSMutableArray array];
    for (id p in recent)
        if ([p isKindOfClass:NSString.class] && (int)files.count < shown && [NSFileManager.defaultManager fileExistsAtPath:p]) [files addObject:p];
    void (^top)(void *) = ^(void *item) {
        if (item) [gItems addObject:[NSValue valueWithPointer:item]];
    };
    if (files.count) {
        top(addItem(root, at++, @"Last used", nil));
        for (NSString *path in files) top(addItem(root, at++, FLMInstrumentTitle(path), ^{ FLMInstrumentAddPreset(track, path, nil); }));
    }
    NSArray<NSDictionary *> *channels = [setting()[@"sync.copy_with_preset"] boolValue] ? FLMInstrumentChannels() : @[];
    if (channels.count) {
        void *copy = addItemAs(root, at++, @"Copy with preset", nil, YES);
        top(copy);
        int k = 0;
        for (NSDictionary *c in channels) {
            int channel = [c[@"channel"] intValue], on = [c[@"track"] intValue];
            NSString *caption = on > 0 ? [NSString stringWithFormat:@"%@ · track %d", c[@"name"], on] : c[@"name"];
            addItem(copy, k++, caption, ^{ FLMInstrumentAddCopy(track, channel, nil); });
        }
    }
    if (at) top(addItem(root, at, @"-", nil));
}

// FL fills its menu from index 5 on when it pops (AddInstrumentMenuPopup): our items are gone before FL's fill and come
// back above FL's items only for our own popup.
static void popupHook(void *self, void *sender) {
    removeOurs();
    if (!gInPopup) gTrack = 0;  // FL's own +: FL's own Add instrument
    gOrigPopup(self, sender);
    void *menu = menuOf();
    NSInteger items = FLMAnchorField(@"sync_menu_items");
    if (gInPopup && gTrack > 0 && menu && items >= 0) insertSections(*(void **)((uint8_t *)menu + items), gTrack);
}

// FL's Add instrument (its favorites and "More plugins…" both end here): the menu shown for a track gives the pick to
// the step for that track instead of FL's first free track.
static int32_t addHook(void *arr, const void *path, uint32_t flags) {
    int track = gTrack;
    if (track <= 0 || FLMInstrumentRunning()) return gOrigAdd(arr, path, flags);
    gTrack = 0;
    gLastPick = gInPopup ? @"inside" : @"after";
    NSString *file = FLMFpcString(path);
    FLMLog(@"instrument menu: %@ picked for track %d (%@ the popup call)", file.lastPathComponent, track, gLastPick);
    dispatch_async(dispatch_get_main_queue(), ^{ FLMInstrumentAddPreset(track, file, nil); });
    return -1;
}

static int gWaitingTrack;  // a menu asked for while one of ours was up: shown once that one's call returned
static NSPoint gWaitingAt;

static void showWaiting(void) {
    int track = gWaitingTrack;
    gWaitingTrack = 0;
    if (track > 0) dispatch_async(dispatch_get_main_queue(), ^{ FLMInstrumentMenuShow(track, gWaitingAt); });
}

void FLMInstrumentMenuShow(int track, NSPoint screen) {
    void *menu = menuOf();
    void **form = FLMAnchor(@"playlist_form");
    if (gInPopup) {
        gWaitingTrack = track, gWaitingAt = screen;
        return;
    }
    if (!menu || !form || !*form || !gOrigAdd) {
        FLMInstrumentSetClipSpot(0, 0, 0);
        FLMHint(@"The instrument menu isn't available in this FL");
        return;
    }
    if (!gItems) gItems = [NSMutableArray array], gActions = [NSMutableArray array], gCaptions = [NSMutableArray array];
    [gActions removeAllObjects];
    [gCaptions removeAllObjects];
    gTrack = track;
    gInPopup = YES;
    uint64_t shown = ++gShown;
    FLMMenuPopup(menu, *form, screen);
    gInPopup = NO;
    showWaiting();
    // FL hands a pick over right after its popup returned: the track waits for it a moment, and while FL's "More
    // plugins…" list is up; then FL's Add instrument is FL's own again (FL calls it from elsewhere too).
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 2), dispatch_get_main_queue(), ^{
        if (gShown != shown || gMore) return;
        if (gTrack) FLMInstrumentSetClipSpot(0, 0, 0);  // closed without a pick: a ghost's place goes too
        gTrack = 0;
    });
}

static int targetTrack(int clicked) {
    if (clicked > 0) return clicked;
    NSIndexSet *selected = FLMPlaylistSelection();
    return selected.count ? (int)selected.firstIndex : 0;
}

// FL's "Add audio track" item: in the menu shown for a track, that track becomes the audio track (the + rules); else
// FL's.
static FLMEventHandler gOrigAudio;
static void audioHook(void *self, void *sender) {
    int track = gTrack;
    if (track <= 0) return gOrigAudio(self, sender);
    gTrack = 0;
    FLMInstrumentSetClipSpot(0, 0, 0);
    dispatch_async(dispatch_get_main_queue(), ^{ FLMInstrumentAudioTrack(track, nil); });
}

void FLMInstrumentMenuAudioDev(int track) {  // as FL's click on "Add audio track" in the menu shown for `track`
    gTrack = track;
    audioHook(NULL, NULL);
}

// FL's "More plugins…" item: its searchable list, then its pick (FL's Add instrument) once the list is closed.
static void moreHook(void *self, void *sender) {
    gMore = YES;
    gOrigMore(self, sender);
    gMore = NO;
    if (gTrack) FLMInstrumentSetClipSpot(0, 0, 0);  // the list closed without a pick
    gTrack = 0;  // a pick from the list came inside: no later call is this menu's
}

void FLMInstrumentMenuStart(void) {
    FLMHookMethod(@"AddInstrumentMenuPopup", @"TFruityLoopsMainForm", (void *)popupHook, (void **)&gOrigPopup);
    FLMHookMethod(@"AddInstrMoreMenuClick", @"TFruityLoopsMainForm", (void *)moreHook, (void **)&gOrigMore);
    if (!FLMHookMethod(@"AddAudioTrackMenuClick", @"TFruityLoopsMainForm", (void *)audioHook, (void **)&gOrigAudio))
        FLMLog(@"instrument menu: FL's Add audio track not hooked: in the menu for a track it stays FL's");
    FLMHooksOnEngineLoaded(^{
        if (!FLMInlineHookAnchor(@"sync_add_instrument", (void *)addHook, (void **)&gOrigAdd))
            FLMLog(@"instrument menu: FL's Add instrument not hooked: the menu for a track is off");
    });
    FLMCommandRegister(@"add_instrument", @"Add an instrument to the selected track", ^(int clicked) {
        int track = targetTrack(clicked);
        if (![setting()[@"ableton_mode"] boolValue]) FLMHint(@"Turn on Sync mode to add an instrument to a track");
        else if (track < 1) FLMHint(@"Select a track first");
        else dispatch_async(dispatch_get_main_queue(), ^{ FLMInstrumentMenuShow(track, NSEvent.mouseLocation); });
    });
    FLMTrackMenuAddVisible(@"add_instrument", @"Add &instrument…", ^BOOL(int track) { return [setting()[@"ableton_mode"] boolValue]; },
                           ^(int track) { FLMCommandRun(@"add_instrument", track); });
}

NSDictionary *FLMInstrumentMenuState(void) {
    return @{@"captions": gCaptions ?: @[], @"track": @(gTrack), @"last_pick": gLastPick, @"items": @(gItems.count)};
}

// ---- the mod's own popup menu (the + right-click) ----

static void *gOwnMenu;                    // one TQuickPopupMenu, owned by FL's main form
static NSMutableArray<NSValue *> *gOwnItems;

static void *ownMenu(void) {
    if (gOwnMenu) return gOwnMenu;
    uint8_t *vmt = FLMAnchor(@"sync_quick_popup_menu_vmt");
    void **main = FLMAnchor(@"main_form");
    if (!vmt || !main || !*main) return NULL;
    NSInteger slot = FLMAnchorField(@"sync_class_create");
    void *(*create)(void *, long, void *) = slot >= 0 ? *(void **)(vmt + slot) : NULL;  // TComponent.Create(AOwner), as FL's own
    gOwnMenu = create ? create(vmt, 1, *main) : NULL;
    return gOwnMenu;
}

void FLMCommandPopupShow(NSArray<NSArray<NSString *> *> *rows, int track, NSPoint screen) {
    void *menu = ownMenu();
    void **form = FLMAnchor(@"playlist_form");
    void (*freeObject)(void *) = FLMAnchor(@"sync_object_free");
    NSInteger items = FLMAnchorField(@"sync_menu_items");
    if (!menu || !form || !*form || !freeObject || items < 0 || gInPopup) return;
    if (!gOwnItems) gOwnItems = [NSMutableArray array];
    if (!gActions) gActions = [NSMutableArray array], gCaptions = [NSMutableArray array], gItems = [NSMutableArray array];
    for (NSValue *v in gOwnItems) freeObject(v.pointerValue);  // the last popup's rows (its clicks ran long ago)
    [gOwnItems removeAllObjects];
    [gActions removeAllObjects];
    [gCaptions removeAllObjects];
    void *root = *(void **)((uint8_t *)menu + items);
    int at = 0;
    for (NSArray<NSString *> *row in rows) {
        NSString *command = row.count > 1 ? row[1] : nil;
        void *item = addItem(root, at++, row[0], command ? ^{ FLMCommandRun(command, track); } : nil);
        if (item) [gOwnItems addObject:[NSValue valueWithPointer:item]];
    }
    gInPopup = YES;
    FLMMenuPopup(menu, *form, screen);
    gInPopup = NO;
    showWaiting();
}
