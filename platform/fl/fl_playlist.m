// FL's own Playlist operations (fl_playlist.h): track records, modes, selection and looks, FL's track menu hooked, and
// the clip and pattern readers.
#import "fl_playlist.h"
#import "inline_hook.h"
#import "anchors.h"
#import "fl_mixer.h"
#import "fl_native.h"
#import "fl_undo.h"
#import "fpc.h"
#import "hooks.h"
#import "log.h"

typedef void *(*ArrangementFn)(void);
typedef void (*SaveUndoFn)(void *mgr, const void *name, uint64_t areas, int mode);
typedef void (*DeleteTrackFn)(uint8_t *arr, int track, int a, int b);
typedef void (*FormFn)(void *form);
typedef void (*FillMenuFn)(void *item, void *code, void *data);
typedef void (*MenuClickFn)(void *data, void *sender);  // an FPC "of object" OnClick: code(data, sender)
typedef int (*MenuCountFn)(void *menu);
typedef void *(*MenuItemsFn)(void *menu, int index);
typedef int (*UseChannelFn)(uint8_t *arr, int track, int channel, int refresh, int flags);

static void *mainForm(void) {
    void **global = FLMAnchor(@"main_form");
    return global ? *global : NULL;
}

static uint8_t *currentArrangement(void) {
    ArrangementFn arrangement = FLMAnchor(@"playlist_current_arrangement");
    return arrangement ? arrangement() : NULL;
}

const void *FLMPlaylistArrangement(void) { return currentArrangement(); }

static NSDictionary<NSString *, NSNumber *> *trackFields(void) {
    return FLMAnchorFields(@[@"track_record_base", @"playlist_track_stride", @"playlist_track_mode", @"track_link_b8",
                             @"track_link_bc", @"playlist_track_selected"]);
}

// A track record's int field (mode, link fields).
static int trackInt(uint8_t *arr, NSDictionary<NSString *, NSNumber *> *f, int track, NSString *field) {
    return *(int *)(arr + f[@"track_record_base"].integerValue + track * f[@"playlist_track_stride"].integerValue +
                    f[field].integerValue);
}

// Exactly tracks first..last selected (FL's handlers act on the selection) and the menu target set.
static void selectTracks(uint8_t *arr, NSDictionary<NSString *, NSNumber *> *f, int first, int last) {
    NSInteger selected = f[@"playlist_track_selected"].integerValue, stride = f[@"playlist_track_stride"].integerValue;
    for (int t = 1; t <= 500; t++) arr[selected + t * stride] = (t >= first && t <= last);
    int *target = FLMAnchor(@"playlist_target_track");
    if (target) *target = first;
}

static void *formItem(NSString *field) {
    NSInteger off = FLMAnchorField(field);
    void *form = mainForm();
    return (form && off >= 0) ? *(void **)((uint8_t *)form + off) : NULL;
}

static int64_t itemTag(void *item) {
    NSInteger off = FLMAnchorField(@"menu_item_tag");
    return (item && off >= 0) ? *(int64_t *)((uint8_t *)item + off) : INT64_MIN;
}

BOOL FLMPlaylistDelete(int track) {
    NSDictionary *f = trackFields();
    SaveUndoFn save = FLMAnchor(@"undo_save");
    void **mgr = FLMAnchor(@"undo_manager");
    uint64_t *areas = FLMAnchor(@"playlist_delete_areas");
    DeleteTrackFn deleteTrack = FLMAnchor(@"playlist_delete_track");
    FormFn refresh = FLMAnchor(@"playlist_refresh"), update = FLMAnchor(@"playlist_update");
    void **form = FLMAnchor(@"playlist_form");
    uint8_t *arr = currentArrangement();
    if (!f || !save || !mgr || !*mgr || !areas || !deleteTrack || !refresh || !update || !form || !*form || !arr ||
        track < 1 || track > 500 || trackInt(arr, f, track, @"playlist_track_mode") == 3) {
        FLMLog(@"playlist delete %d: unavailable", track);
        return NO;
    }
    // EEPLTrackDelMenuClick's own steps for one free or audio track, after its question.
    save(*mgr, FLMFpcConstString(@"delete playlist track(s)"), *areas, 1);
    deleteTrack(arr, track, 1, 2);
    refresh(*form);
    update(*form);
    FLMLog(@"playlist: deleted track %d", track);
    return YES;
}

// ---- FL's own track inserts and deletes (Sync mode's strips follow only these) ----

typedef uint8_t (*InsertTrackFn)(uint8_t *arr, int track, int flags);
static InsertTrackFn origInsertTrack;
static DeleteTrackFn origDeleteTrack;
static NSMutableArray<NSArray *> *gStructure;

static uint8_t insertTrackHook(uint8_t *arr, int track, int flags) {
    uint8_t refused = origInsertTrack(arr, track, flags);
    if (!refused && NSThread.isMainThread && arr == currentArrangement()) [gStructure addObject:@[@"+", @(track)]];
    return refused;
}

static void deleteTrackHook(uint8_t *arr, int track, int a, int b) {
    origDeleteTrack(arr, track, a, b);
    if (NSThread.isMainThread && arr == currentArrangement()) [gStructure addObject:@[@"-", @(track)]];
}

static BOOL startPlaylistStructureStart(void);

// A second call returns at once (every service's Start is idempotent).
BOOL FLMPlaylistStructureStart(void) {
    static BOOL started, ok;
    if (!started) {
        started = YES;
        ok = startPlaylistStructureStart();
    }
    return ok;
}

static BOOL startPlaylistStructureStart(void) {
    gStructure = [NSMutableArray array];
    BOOL ins = FLMInlineHookAnchor(@"playlist_insert_track", (void *)insertTrackHook, (void **)&origInsertTrack);
    BOOL del = FLMInlineHookAnchor(@"playlist_delete_track", (void *)deleteTrackHook, (void **)&origDeleteTrack);
    return ins && del;
}

BOOL FLMPlaylistStructureHooked(void) { return origInsertTrack && origDeleteTrack; }

NSArray<NSArray *> *FLMPlaylistStructure(BOOL clear) {
    NSArray *out = [gStructure copy] ?: @[];
    if (clear) [gStructure removeAllObjects];
    return out;
}

NSDictionary<NSNumber *, NSNumber *> *FLMPlaylistAudioLinks(void) {
    NSDictionary *f = trackFields();
    uint8_t *arr = currentArrangement();
    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    for (int t = 1; f && arr && t <= 500; t++)
        if (trackInt(arr, f, t, @"playlist_track_mode") == 1) out[@(t)] = @(trackInt(arr, f, t, @"track_link_b8"));
    return out;
}

void FLMPlaylistSetAudioLinks(NSDictionary<NSNumber *, NSNumber *> *links) {
    NSDictionary<NSString *, NSNumber *> *f = trackFields();
    uint8_t *arr = currentArrangement();
    if (!f || !arr) return;
    [links enumerateKeysAndObjectsUsingBlock:^(NSNumber *t, NSNumber *x, BOOL *stop) {
        uint8_t *rec = arr + f[@"track_record_base"].integerValue + t.intValue * f[@"playlist_track_stride"].integerValue;
        if (*(int *)(rec + f[@"playlist_track_mode"].integerValue) == 1) *(int *)(rec + f[@"track_link_b8"].integerValue) = x.intValue;
    }];
}

BOOL FLMPlaylistSetFreeLink(int track, int mixer) {
    NSDictionary<NSString *, NSNumber *> *f = trackFields();
    uint8_t *arr = currentArrangement();
    if (!f || !arr || track < 1 || track > 500 || trackInt(arr, f, track, @"playlist_track_mode") != 0) return NO;
    *(int *)(arr + f[@"track_record_base"].integerValue + track * f[@"playlist_track_stride"].integerValue +
             f[@"track_link_b8"].integerValue) = mixer;
    return YES;
}

int FLMPlaylistGrouped(int track) {
    NSDictionary<NSString *, NSNumber *> *f = FLMAnchorFields(@[@"track_grouped", @"playlist_track_stride"]);
    uint8_t *arr = currentArrangement();
    return f && arr && track >= 1 && track <= 500 ? arr[f[@"track_grouped"].integerValue + track * f[@"playlist_track_stride"].integerValue] : 0;
}

BOOL FLMPlaylistSetGrouped(int track, BOOL grouped) {
    NSDictionary<NSString *, NSNumber *> *f = FLMAnchorFields(@[@"track_grouped", @"playlist_track_stride"]);
    uint8_t *arr = currentArrangement();
    if (!f || !arr || track < 1 || track > 500) return NO;
    arr[f[@"track_grouped"].integerValue + track * f[@"playlist_track_stride"].integerValue] = grouped ? 1 : 0;
    return YES;
}

int FLMPlaylistScrollBy(double dy) {
    typedef void (*SetFn)(double position, void *scrollbar, int32_t a, int32_t b);
    typedef int32_t (*GetFn)(void *scrollbar);
    SetFn set = FLMAnchor(@"scrollbar_set_position");
    GetFn get = FLMAnchor(@"scrollbar_position");
    void **form = FLMAnchor(@"playlist_form");
    NSInteger gridOff = FLMAnchorField(@"form_event_panel"), barOff = FLMAnchorField(@"panel_vscrollbar");
    void *grid = form && *form && gridOff >= 0 ? *(void **)((uint8_t *)*form + gridOff) : NULL;
    void *bar = grid && barOff >= 0 ? *(void **)((uint8_t *)grid + barOff) : NULL;
    if (!set || !get || !bar) return INT_MIN;
    if (dy) set(get(bar) + dy, bar, 1, 1);  // FL's own scrollbar setter: FL clamps it and scrolls the list
    return get(bar);
}

BOOL FLMPlaylistSetModeAudio(int track, int mixer) {
    NSDictionary *f = trackFields();
    FillMenuFn fill = FLMAnchor(@"playlist_audio_menu_fill");
    MenuClickFn click = FLMAnchor(@"playlist_mode_audio_click");
    MenuCountFn count = FLMAnchor(@"menu_count");
    MenuItemsFn items = FLMAnchor(@"menu_items");
    void *menu = formItem(@"form_audio_menu_item");
    uint8_t *arr = currentArrangement();
    if (!f || !fill || !click || !count || !items || !menu || !arr || track < 1 || track > 500 || mixer < 1 ||
        mixer > FLMMixerLastInsert()) {
        FLMLog(@"playlist audio mode %d -> mixer %d: unavailable", track, mixer);
        return NO;
    }
    // What FL would refuse with a message box, or offer disabled, is refused here first.
    NSString *refusal = trackInt(arr, f, track, @"playlist_track_mode") == 3 ? @"an instrument track" : nil;
    for (int t = 1; !refusal && t <= 500; t++)
        if (t != track && trackInt(arr, f, t, @"playlist_track_mode") == 1 && trackInt(arr, f, t, @"track_link_b8") == mixer)
            refusal = [NSString stringWithFormat:@"track %d already uses that mixer track", t];
    for (int c = 0; !refusal && c < FLMChannelCount(); c++)
        if (FLMChannelMixer(c) == mixer && FLMChannelControlled(c))
            refusal = [NSString stringWithFormat:@"channel %d on that mixer track is controlled", c];
    if (refusal) {
        FLMLog(@"playlist audio mode %d -> mixer %d refused: %@", track, mixer, refusal);
        return NO;
    }
    selectTracks(arr, f, track, track);
    fill(menu, (void *)click, mainForm());  // as PLTrackMenuPopup does: one item per mixer track, Tag = its index
    void *item = NULL;
    for (int i = 0; i < count(menu); i++)
        if (itemTag(items(menu, i)) == mixer) item = items(menu, i);
    if (!item) {
        FLMLog(@"playlist audio mode %d -> mixer %d: no menu item for it", track, mixer);
        return NO;
    }
    click(mainForm(), item);
    BOOL ok = trackInt(arr, f, track, @"playlist_track_mode") == 1 && trackInt(arr, f, track, @"track_link_b8") == mixer;
    FLMLog(@"playlist audio mode %d -> mixer %d: %@", track, mixer, ok ? @"done" : @"FL did not change it");
    return ok;
}

BOOL FLMPlaylistSetModeInstrument(int track, int channel) {
    NSDictionary *f = trackFields();
    UseChannelFn use = FLMAnchor(@"playlist_mode_instrument");
    uint8_t *arr = currentArrangement();
    if (!f || !use || !arr || track < 1 || track > 500 || FLMChannelType(channel) < 0) {
        FLMLog(@"playlist instrument mode %d -> channel %d: unavailable", track, channel);
        return NO;
    }
    NSString *refusal = FLMChannelControlled(channel) ? @"the channel is controlled" : nil;
    for (int t = 1; !refusal && t <= 500; t++)
        if (t != track && trackInt(arr, f, t, @"playlist_track_mode") == 3 && trackInt(arr, f, t, @"track_link_bc") == channel)
            refusal = [NSString stringWithFormat:@"track %d already plays that channel", t];
    if (refusal) {
        FLMLog(@"playlist instrument mode %d -> channel %d refused: %@", track, channel, refusal);
        return NO;
    }
    use(arr, track, channel, 1, 1);  // flags bit 0: no "Reroute channel?" question
    BOOL ok = trackInt(arr, f, track, @"playlist_track_mode") == 3 && trackInt(arr, f, track, @"track_link_bc") == channel;
    FLMLog(@"playlist instrument mode %d -> channel %d: %@", track, channel, ok ? @"done" : @"FL did not change it");
    return ok;
}

BOOL FLMPlaylistSetModeFree(int track) {
    NSDictionary *f = trackFields();
    FormFn setFree = FLMAnchor(@"playlist_set_mode_free_selected");  // takes the arrangement
    uint8_t *arr = currentArrangement();
    int mode = (f && arr && track >= 1 && track <= 500) ? trackInt(arr, f, track, @"playlist_track_mode") : -1;
    if (!setFree || mode < 0) {
        FLMLog(@"playlist free mode %d: unavailable (mode %d)", track, mode);
        return NO;
    }
    if (mode == 0) return YES;
    if (mode == 3) {  // an instrument track: FL's own steps of Track mode > free, without its "Unlink channel?" question
        void (*unassign)(uint8_t *, int, int) = FLMAnchor(@"playlist_track_unassign");
        SaveUndoFn save = FLMAnchor(@"undo_save");
        void **mgr = FLMAnchor(@"undo_manager");
        uint64_t *areas = FLMAnchor(@"playlist_delete_areas");  // the areas FL's Track mode > free saves too
        if (!unassign || !save || !mgr || !*mgr || !areas) return NO;
        save(*mgr, FLMFpcConstString(@"unassign track(s) mode"), *areas, 1);
        unassign(arr, track, 1);
        BOOL ok = trackInt(arr, f, track, @"playlist_track_mode") == 0;
        FLMLog(@"playlist free mode %d (was an instrument track): %@", track, ok ? @"done" : @"FL did not change it");
        return ok;
    }
    selectTracks(arr, f, track, track);
    setFree(arr);
    BOOL ok = trackInt(arr, f, track, @"playlist_track_mode") == 0;
    FLMLog(@"playlist free mode %d: %@", track, ok ? @"done" : @"FL did not change it");
    return ok;
}

typedef uint64_t (*SplitFn)(int pattern, int one, uint32_t options);

BOOL FLMPatternSplitByChannel(int pattern, uint32_t options) {
    SplitFn split = FLMAnchor(@"pattern_split_by_channel");
    if (!split || pattern < 1 || pattern > 999) {
        FLMLog(@"split pattern %d: unavailable", pattern);
        return NO;
    }
    uint64_t result = split(pattern, 1, options) & 0xffffffff;
    FLMLog(@"split pattern %d by channel (options %u): %llu (0 = split)", pattern, options, result);
    return result == 0;
}

// ---- FL's own Group, Ungroup and Delete, hooked ----

static FLMEventHandler origLinkClick, origDelClick;
static void (^gAround)(NSString *kind, dispatch_block_t fl);

static void linkClickHook(void *self, void *sender) {
    if (!gAround) {
        origLinkClick(self, sender);
        return;
    }
    gAround(itemTag(sender) == 0 ? @"group" : @"ungroup", ^{ origLinkClick(self, sender); });  // Tag 0: Group with above track
}

static void delClickHook(void *self, void *sender) {
    if (!gAround) {
        origDelClick(self, sender);
        return;
    }
    gAround(@"delete", ^{ origDelClick(self, sender); });
}

void FLMPlaylistHookMenu(void (^around)(NSString *kind, dispatch_block_t fl)) {
    gAround = [around copy];
    FLMHookMethod(@"EEPLTrackLinkMenuClick", @"TFruityLoopsMainForm", (void *)linkClickHook, (void **)&origLinkClick);
    FLMHookMethod(@"EEPLTrackDelMenuClick", @"TFruityLoopsMainForm", (void *)delClickHook, (void **)&origDelClick);
}

BOOL FLMPlaylistMenuItem(NSString *kind, int first, int last) {
    NSDictionary *f = trackFields();
    BOOL ungroup = [kind isEqual:@"ungroup"], group = [kind isEqual:@"group"], link = ungroup || group;
    void *item = formItem(ungroup ? @"form_unlink_menu_item" : group ? @"form_link_menu_item" : @"form_del_menu_item");
    uint8_t *arr = currentArrangement();
    if (!f || !item || !arr || !mainForm() || !(link ? origLinkClick : origDelClick) || (link && (itemTag(item) == 0) != group) ||
        first < 1 || last < first || last > 500) {
        FLMLog(@"playlist menu %@ %d-%d: unavailable", kind, first, last);
        return NO;
    }
    selectTracks(arr, f, first, last);
    (link ? linkClickHook : delClickHook)(mainForm(), item);  // what FL's menu item calls
    return YES;
}

NSIndexSet *FLMPlaylistSelection(void) {
    NSDictionary<NSString *, NSNumber *> *f = trackFields();
    uint8_t *arr = currentArrangement();
    if (!f || !arr) return nil;
    NSInteger selected = f[@"playlist_track_selected"].integerValue, stride = f[@"playlist_track_stride"].integerValue;
    NSMutableIndexSet *out = [NSMutableIndexSet indexSet];
    for (int t = 1; t <= 500; t++)
        if (arr[selected + t * stride]) [out addIndex:(NSUInteger)t];
    return out;
}

NSIndexSet *FLMPlaylistMuted(void) {
    NSDictionary<NSString *, NSNumber *> *f = FLMAnchorFields(@[@"track_record_base", @"playlist_track_stride", @"track_enabled"]);
    uint8_t *arr = currentArrangement();
    if (!f || !arr) return nil;
    NSInteger enabled = f[@"track_record_base"].integerValue + f[@"track_enabled"].integerValue, stride = f[@"playlist_track_stride"].integerValue;
    NSMutableIndexSet *out = [NSMutableIndexSet indexSet];
    for (int t = 1; t <= 500; t++)
        if (!arr[enabled + t * stride]) [out addIndex:(NSUInteger)t];
    return out;
}

BOOL FLMPlaylistSelect(int first, int last) {
    NSDictionary *f = trackFields();
    uint8_t *arr = currentArrangement();
    if (!f || !arr || first < 0 || last > 500) return NO;
    selectTracks(arr, f, first, last);
    return YES;
}

BOOL FLMPlaylistSetSelection(NSIndexSet *tracks) {
    NSDictionary<NSString *, NSNumber *> *f = trackFields();
    uint8_t *arr = currentArrangement();
    if (!f || !arr) return NO;
    NSInteger selected = f[@"playlist_track_selected"].integerValue, stride = f[@"playlist_track_stride"].integerValue;
    for (int t = 1; t <= 500; t++) arr[selected + t * stride] = [tracks containsIndex:(NSUInteger)t];
    return YES;
}

typedef void (*SelectFn)(uint8_t *arr, int track, int mode);
typedef void (*SetNameColorFn)(uint8_t *arr, int track, const void *name, uint32_t color);

BOOL FLMPlaylistSelectRepaint(NSIndexSet *tracks) {
    SelectFn select = FLMAnchor(@"playlist_select");
    uint8_t *arr = currentArrangement();
    if (!select || !arr) return NO;
    select(arr, 1, 6);  // none (FL's modes: 0 add, 6 none; 1, a click, would also move the channel and mixer selection)
    [tracks enumerateIndexesUsingBlock:^(NSUInteger t, BOOL *stop) {
        if (t >= 1 && t <= 500) select(arr, (int)t, 0);
    }];
    return YES;
}

BOOL FLMPlaylistLooks(const void **names, uint32_t *colors) {
    NSDictionary<NSString *, NSNumber *> *f = FLMAnchorFields(@[@"track_record_base", @"playlist_track_stride", @"track_name", @"track_color"]);
    uint8_t *arr = currentArrangement();
    if (!f || !arr) return NO;
    NSInteger stride = f[@"playlist_track_stride"].integerValue, name = f[@"track_record_base"].integerValue + f[@"track_name"].integerValue;
    names[0] = NULL;
    colors[0] = 0;
    for (int i = 1; i <= 500; i++) {
        names[i] = *(const void **)(arr + name + i * stride);
        colors[i] = *(uint32_t *)(arr + f[@"track_color"].integerValue + i * stride) & 0xFFFFFF;
    }
    return YES;
}

BOOL FLMPlaylistSetNameColor(int track, NSString *name, NSNumber *color) {
    SetNameColorFn set = FLMAnchor(@"playlist_set_name_color");
    const void *names[501];
    uint32_t colors[501];
    uint8_t *arr = currentArrangement();
    if (!set || !arr || track < 1 || track > 500 || !FLMPlaylistLooks(names, colors)) return NO;
    const void *n = !name ? names[track] : name.length ? FLMFpcConstString(name) : NULL;  // FL keeps its own string when unchanged
    set(arr, track, n, ((color ? color.unsignedIntValue : colors[track]) & 0xFFFFFF) | 0xFF000000);  // as playlist.setTrackColor
    return YES;
}

uint32_t FLMPlaylistDefaultColor(void) {
    uint32_t *c = FLMAnchor(@"playlist_default_color");
    return c ? *c & 0xFFFFFF : FLMNoColor;
}

BOOL FLMPlaylistSetExpanded(int parent, BOOL expanded) {
    NSDictionary<NSString *, NSNumber *> *f = FLMAnchorFields(@[@"track_record_base", @"playlist_track_stride", @"track_grouped",
        @"track_expanded", @"playlist_track_selected", @"track_collapse_zero_a", @"track_collapse_zero_b"]);
    uint8_t *hide = FLMAnchor(@"playlist_hide_collapsed");
    FormFn update = FLMAnchor(@"playlist_update");
    void **form = FLMAnchor(@"playlist_form");
    uint8_t *arr = currentArrangement();
    if (!f || !hide || !update || !form || !*form || !arr || parent < 1 || parent >= 500) {
        FLMLog(@"playlist expand %d: unavailable", parent);
        return NO;
    }
    NSInteger stride = f[@"playlist_track_stride"].integerValue, grouped = f[@"track_grouped"].integerValue;
    if (arr[grouped + parent * stride] || !arr[grouped + (parent + 1) * stride]) return NO;  // FL's own parent test
    uint8_t *rec = arr + f[@"track_record_base"].integerValue + parent * stride;
    uint8_t *byte = rec + f[@"track_expanded"].integerValue;
    if ((*byte != 0) == expanded) return YES;  // as FL: nothing to do, no update
    *byte = expanded;
    if (*hide) {  // FL's option "Hide collapsed tracks"
        *(uint32_t *)(rec + f[@"track_collapse_zero_a"].integerValue) = 0;
        *(uint32_t *)(rec + f[@"track_collapse_zero_b"].integerValue) = 0;
        arr[f[@"playlist_track_selected"].integerValue + parent * stride] = 0;
    }
    update(*form);
    return YES;
}

// ---- reading the Playlist ----

static NSString *fpcString(const unichar *s) {
    if (!s) return @"";
    int64_t len = *(const int64_t *)((const uint8_t *)s - 8);  // an FPC string keeps its length 8 bytes before its text
    return (len > 0 && len < 1024) ? [NSString stringWithCharacters:s length:(NSUInteger)len] : @"";
}

NSArray<NSDictionary *> *FLMPlaylistTracks(int count) {
    ArrangementFn arrangement = FLMAnchor(@"playlist_current_arrangement");
    NSDictionary<NSString *, NSNumber *> *f = FLMAnchorFields(@[@"track_record_base", @"playlist_track_stride", @"track_name",
        @"playlist_track_mode", @"track_link_b8", @"track_link_bc", @"track_color", @"track_grouped", @"playlist_track_selected",
        @"track_expanded"]);
    if (!arrangement || !f || count < 1 || count > 500) return nil;
    uint8_t *arr = arrangement();
    NSInteger stride = f[@"playlist_track_stride"].integerValue;
    NSMutableArray *out = [NSMutableArray arrayWithCapacity:(NSUInteger)count];
    int parent = -1;
    for (int i = 1; i <= count; i++) {
        uint8_t *rec = arr + f[@"track_record_base"].integerValue + i * stride;
        BOOL grouped = arr[f[@"track_grouped"].integerValue + i * stride] != 0;
        if (!grouped) parent = i;
        [out addObject:@{
            @"index": @(i),
            @"name": fpcString(*(const unichar **)(rec + f[@"track_name"].integerValue)),
            @"mode": @(*(int *)(rec + f[@"playlist_track_mode"].integerValue)),
            @"b8": @(*(int *)(rec + f[@"track_link_b8"].integerValue)),
            @"bc": @(*(int *)(rec + f[@"track_link_bc"].integerValue)),
            @"color": @(*(uint32_t *)(arr + f[@"track_color"].integerValue + i * stride)),
            @"group_parent": @(grouped ? parent : -1),
            @"selected": @(arr[f[@"playlist_track_selected"].integerValue + i * stride] != 0),
            @"expanded": @(rec[f[@"track_expanded"].integerValue] != 0),
        }];
    }
    return out;
}

typedef struct { uint8_t *data; uint32_t size, count; BOOL odd; } FLList;

// An FL list, or none (NULL). `odd` when the header isn't plausible for items of at least `need`
// bytes: then the layout isn't what the anchors say, and the readers give up instead of guessing.
static FLList readList(uint8_t *list, NSDictionary<NSString *, NSNumber *> *f, uint32_t need) {
    FLList l = {0};
    if (!list) return l;
    l.data = *(uint8_t **)(list + f[@"list_data"].integerValue);
    l.size = *(uint32_t *)(list + f[@"list_item_size"].integerValue);
    l.count = *(uint32_t *)(list + f[@"list_count"].integerValue);
    l.odd = l.count && (!l.data || l.size < need || l.size > 4096 || l.count > 200000);
    if (l.odd) l.count = 0;
    return l;
}

static NSDictionary<NSString *, NSNumber *> *laneFields(void) {
    return FLMAnchorFields(@[@"arr_clips", @"list_data", @"list_item_size", @"list_count", @"clip_source", @"clip_track_reversed",
                             @"clip_position", @"clip_length", @"pattern_stride", @"pattern_notes", @"note_channel"]);
}

// The channels that have notes in `pattern` (1…999); nil when its note list is odd.
static NSSet<NSNumber *> *patternNotes(uint8_t *patterns, NSDictionary<NSString *, NSNumber *> *f, int pattern, uint32_t *count) {
    uint8_t *rec = patterns + pattern * f[@"pattern_stride"].integerValue;
    NSInteger channel = f[@"note_channel"].integerValue;
    FLList notes = readList(*(uint8_t **)(rec + f[@"pattern_notes"].integerValue), f, (uint32_t)channel + 2);
    if (notes.odd) return nil;
    NSMutableSet *set = [NSMutableSet set];
    for (uint32_t n = 0; n < notes.count; n++) [set addObject:@(*(uint16_t *)(notes.data + (size_t)n * notes.size + channel))];
    if (count) *count = notes.count;
    return set;
}

BOOL FLMPlaylistReadLanes(NSArray<NSMutableSet<NSNumber *> *> *channels, NSArray<NSMutableSet<NSNumber *> *> *patternsOf,
                          NSArray<NSMutableArray *> *clipsOf, NSArray<NSMutableSet<NSNumber *> *> *clipChannelsOf) {
    ArrangementFn arrangement = FLMAnchor(@"playlist_current_arrangement");
    uint8_t *patterns = FLMAnchor(@"patterns");
    NSDictionary<NSString *, NSNumber *> *f = laneFields();
    if (!arrangement || !patterns || !f) return NO;
    uint8_t *arr = arrangement();
    NSInteger sourceOff = f[@"clip_source"].integerValue, trackOff = f[@"clip_track_reversed"].integerValue;
    uint32_t need = (uint32_t)MAX(MAX(sourceOff, trackOff) + 2, MAX(f[@"clip_position"].integerValue, f[@"clip_length"].integerValue) + 4);
    FLList clips = readList(*(uint8_t **)(arr + f[@"arr_clips"].integerValue), f, need);
    if (clips.odd) return NO;
    NSMutableDictionary<NSNumber *, NSSet *> *byPattern = [NSMutableDictionary dictionary];
    for (uint32_t i = 0; i < clips.count; i++) {
        uint8_t *clip = clips.data + (size_t)i * clips.size;
        int track = 500 - *(uint16_t *)(clip + trackOff);
        uint16_t source = *(uint16_t *)(clip + sourceOff);
        if (track < 1 || track > 500) return NO;
        [clipsOf[track] addObject:@[@(*(uint32_t *)(clip + f[@"clip_position"].integerValue)),
                                    @(*(uint32_t *)(clip + f[@"clip_length"].integerValue)), @(source)]];
        if (source < 0x5000) {  // an audio or automation clip: its channel
            [channels[track] addObject:@(source)];
            [clipChannelsOf[track] addObject:@(source)];
            continue;
        }
        if (source >= 0x6000) continue;  // other item kinds (0x6000 and up), not instruments
        int pattern = source - 0x5000;
        if (pattern < 1 || pattern > 999) return NO;
        NSSet *notes = byPattern[@(pattern)] ?: patternNotes(patterns, f, pattern, NULL);
        if (!notes) return NO;
        byPattern[@(pattern)] = notes;
        [channels[track] unionSet:notes];
        [patternsOf[track] addObject:@(pattern)];
    }
    return YES;
}

static NSArray *lanesOf(Class cls) {
    NSMutableArray *a = [NSMutableArray arrayWithCapacity:501];
    for (int i = 0; i <= 500; i++) [a addObject:[cls new]];
    return a;
}

NSArray<NSSet<NSNumber *> *> *FLMLaneChannels(int count) {
    NSArray *channels = lanesOf(NSMutableSet.class);
    if (count < 1 || count > 500 || !FLMPlaylistReadLanes(channels, lanesOf(NSMutableSet.class), lanesOf(NSMutableArray.class), nil)) return nil;
    return [channels subarrayWithRange:NSMakeRange(0, (NSUInteger)count + 1)];
}

NSArray<NSArray<NSArray<NSNumber *> *> *> *FLMLaneClips(int count) {
    NSArray *clips = lanesOf(NSMutableArray.class);
    if (count < 1 || count > 500 || !FLMPlaylistReadLanes(lanesOf(NSMutableSet.class), lanesOf(NSMutableSet.class), clips, nil)) return nil;
    NSMutableArray *out = [NSMutableArray array];
    for (int i = 0; i <= count; i++)
        [out addObject:[clips[(NSUInteger)i] sortedArrayUsingComparator:^NSComparisonResult(NSArray *a, NSArray *b) {
                 NSComparisonResult r = [a[0] compare:b[0]];
                 return r != NSOrderedSame ? r : [a[2] compare:b[2]];
             }]];
    return out;
}

NSArray<NSDictionary *> *FLMPatternList(void) {
    uint8_t *patterns = FLMAnchor(@"patterns");
    NSDictionary<NSString *, NSNumber *> *f = laneFields();
    if (!patterns || !f) return nil;
    NSMutableArray *out = [NSMutableArray array];
    for (int p = 1; p <= 999; p++) {
        uint32_t n = 0;
        NSSet *channels = patternNotes(patterns, f, p, &n);
        if (!channels) return nil;
        if (n) [out addObject:@{@"i": @(p), @"notes": @(n), @"channels": [channels.allObjects sortedArrayUsingSelector:@selector(compare:)]}];
    }
    return out;
}

// The mod's own track ops call FL's functions behind the track menu's handlers, without a menu item (fl_native.m).
BOOL FLMPlaylistInsertAbove(int track) {
    int *target = FLMAnchor(@"playlist_target_track");
    if (target && track >= 1 && track <= 500) *target = track;  // as the handler path left it
    return FLMNativeInsertTrack(track);
}
BOOL FLMPlaylistGroupUnder(int first, int last) { return FLMNativeGroup(first, last, YES); }
BOOL FLMPlaylistMove(int track, int direction) { return FLMNativeMoveTrack(track, direction); }
