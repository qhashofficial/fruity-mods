// The registered items in FL's Playlist track menu (track_menu.h): added through FL's own AddItem from a hook on
// PLTrackMenuPopup, then enabled or shown on every popup.
#import "track_menu.h"
#import "anchors.h"
#import "dev.h"
#import "fpc.h"
#import "hooks.h"
#import "log.h"

typedef void *(*AddItemFn)(void *menu, int index, const void *caption, void *code, void *data);
typedef int (*CountFn)(void *menu);
typedef void *(*ItemsFn)(void *menu, int index);
typedef void (*SetEnabledFn)(void *item, BOOL enabled);
typedef void (*SetVisibleFn)(void *item, BOOL visible);

// The registered items, in menu order (FLMTrackMenuAdd).
enum { kMaxItems = 16 };
static NSString *gNames[kMaxItems], *gCaptions[kMaxItems];
static BOOL (^gEnabled[kMaxItems])(int track);
static BOOL gHides[kMaxItems];  // gEnabled decides whether the item is shown, not whether it is greyed
static void (^gActions[kMaxItems])(int track);
static int gCount;

static FLMEventHandler origPopup;
static void *gItems[kMaxItems];
static int gAdded;  // items in FL's menu (it keeps them between popups)

static int targetTrack(void) {
    int *t = FLMAnchor(@"playlist_target_track");
    return t ? *t : -1;
}

// FPC TNotifyEvent called as code(data, sender): data = the item's index, passed to FL's AddItem.
static void itemClicked(void *data, void *sender) {
    (void)sender;
    long index = (long)data;
    int track = targetTrack();
    FLMLog(@"menu %@ track=%d", index >= 0 && index < gAdded ? gNames[index] : @"?", track);
    if (index >= 0 && index < gAdded && track > 0) gActions[index](track);
}

static BOOL addItems(void *form) {
    AddItemFn add = FLMAnchor(@"menu_add_item");
    CountFn count = FLMAnchor(@"menu_count");
    ItemsFn items = FLMAnchor(@"menu_items");
    NSInteger linkField = FLMAnchorField(@"form_link_menu_item");
    NSInteger parentField = FLMAnchorField(@"menu_item_parent");
    if (!add || !count || !items || linkField < 0 || parentField < 0) {
        FLMLog(@"track menu: native actions unavailable (%@)", FLMAnchorsProblem() ?: @"anchors missing");
        return NO;
    }
    void *link = *(void **)((uint8_t *)form + linkField);
    void *root = link ? *(void **)((uint8_t *)link + parentField) : NULL;
    // The parent must be a menu item of the link's own class: an FPC object's first word is its class's VMT.
    if (!root || *(void **)root != *(void **)link) {
        FLMLog(@"track menu: menu root not found (link=%p root=%p)", link, root);
        return NO;
    }
    int n = count(root), at = -1;
    for (int i = 0; i < n; i++)
        if (items(root, i) == link) at = i;
    if (at < 0) {
        FLMLog(@"track menu: Group item not in its parent; not adding");
        return NO;
    }
    for (long k = gAdded; k < gCount; k++) gItems[k] = add(root, at + (int)(k - gAdded), FLMFpcConstString(gCaptions[k]), (void *)itemClicked, (void *)k);
    FLMLog(@"track menu: added %d items at %d of %d", gCount - gAdded, at, n);
    gAdded = gCount;
    return YES;
}

static NSMutableArray<void (^)(int)> *gOnPopup;

void FLMTrackMenuOnPopup(void (^observer)(int track)) {
    if (!gOnPopup) gOnPopup = [NSMutableArray array];
    [gOnPopup addObject:[observer copy]];
}

static void popupHook(void *self, void *sender) {
    origPopup(self, sender);
    if (gAdded < gCount && !addItems(self)) return;
    int track = targetTrack();
    SetEnabledFn setEnabled = FLMAnchor(@"menu_set_enabled");
    SetVisibleFn setVisible = FLMAnchor(@"menu_set_visible");
    for (int k = 0; setEnabled && k < gAdded; k++) {
        BOOL yes = !gEnabled[k] || gEnabled[k](track);
        if (gHides[k] && setVisible) setVisible(gItems[k], yes);
        else setEnabled(gItems[k], yes);
    }
    for (void (^observer)(int) in [gOnPopup copy]) observer(track);
}

void FLMTrackMenuAdd(NSString *name, NSString *caption, BOOL (^enabled)(int track), void (^action)(int track)) {
    if (gCount == kMaxItems) {
        FLMLog(@"track menu: no room for %@", name);
        return;
    }
    gNames[gCount] = name;
    gCaptions[gCount] = caption;
    gEnabled[gCount] = enabled;
    gActions[gCount++] = action;
}

void FLMTrackMenuAddVisible(NSString *name, NSString *caption, BOOL (^visible)(int track), void (^action)(int track)) {
    int k = gCount;
    FLMTrackMenuAdd(name, caption, visible, action);
    if (gCount > k) gHides[k] = YES;
}

void FLMTrackMenuStart(void) {
    static BOOL started;
    if (started) return;
    started = YES;
    FLMHookMethod(@"PLTrackMenuPopup", @"TFruityLoopsMainForm", (void *)popupHook, (void **)&origPopup);
    FLMDevRegister(@"track_menu_state", ^(NSDictionary *a, FLMReply reply) {
        NSMutableDictionary *state = [NSMutableDictionary dictionary];
        for (int k = 0; k < gCount; k++)
            if (gEnabled[k]) state[gNames[k]] = @(gEnabled[k]([a[@"track"] intValue]));
        reply(state, nil);
    });
}
