// FL's own functions behind its script API calls and its track and mixer menu handlers (fl_native.h), and FL's
// mixer-changed broadcast hooked.
#import "fl_native.h"
#import <math.h>
#import <time.h>
#import "anchors.h"
#import "bridge.h"
#import "dev.h"
#import "fl_events.h"
#import "fl_mixer.h"
#import "fl_playlist.h"
#import "fpc.h"
#import "hooks.h"
#import "inline_hook.h"
#import "log.h"

typedef int32_t (*RecFn)(uint32_t event, int32_t value, uint32_t flags);
typedef void (*ReleaseFn)(void **s);

enum { RecGetValue = 0x2, RecControl = 0x3DD, RecControlNoUndo = 0x83DD };

static void *global(NSString *name) {  // the value of a global_pointer anchor
    void **g = FLMAnchor(name);
    return g ? *g : NULL;
}

static void *field(void *object, NSString *name) {  // the pointer an object keeps at a field anchor
    NSInteger off = FLMAnchorField(name);
    return object && off >= 0 ? *(void **)((uint8_t *)object + off) : NULL;
}

static void *vmtSlot(void *object, NSString *name) {  // an object's virtual method at a field anchor (a VMT offset)
    NSInteger off = FLMAnchorField(name);
    return object && off >= 0 ? *(void **)(*(uint8_t **)object + off) : NULL;
}

// What the script API's callbacks check before they act (the script's "Operation unsafe at current time").
static BOOL flSafe(void) {
    void *state = field(global(@"fl_app"), @"fl_app_state");
    uint8_t (*safe)(void *) = vmtSlot(state, @"fl_state_safe");
    return safe && (safe(state) & 1);
}

// An FPC UnicodeString FL gave back (a var parameter): its text, then released.
static NSString *take(void **s) {
    ReleaseFn release = FLMAnchor(@"fpc_unicodestr_release");
    NSString *text = FLMFpcString(*s);
    if (release) release(s);
    return text;
}

// A refcounted FPC UnicodeString made by FL's own runtime, as the script API makes its string arguments (FL's default
// code page); the caller releases it. NO when unavailable.
static BOOL newString(NSString *text, void **out) {
    void (*toAnsi)(void **, const char *, uint32_t) = FLMAnchor(@"fpc_pchar_to_ansistr");
    void (*toUnicode)(void **, void *) = FLMAnchor(@"fpc_ansistr_to_unicodestr");
    void (*releaseAnsi)(void **) = FLMAnchor(@"fpc_ansistr_release");
    if (!toAnsi || !toUnicode || !releaseAnsi || !FLMAnchor(@"fpc_unicodestr_release")) return NO;
    void *ansi = NULL;
    *out = NULL;
    toAnsi(&ansi, text.UTF8String, 0);
    toUnicode(out, ansi);
    releaseAnsi(&ansi);
    return YES;
}

// ---- mixer ----

static int trackCount(void) { return FLMMixerLastInsert() + 2; }  // FL's mixer.trackCount(): Master, inserts, "Current"

static uint8_t *mixerRecord(int track) {
    uint8_t *base = FLMAnchor(@"mixer_tracks");
    NSInteger stride = FLMAnchorField(@"mixer_track_stride");
    return base && stride > 0 && track >= 0 && track < trackCount() ? base + (NSInteger)track * stride : NULL;
}

BOOL FLMNativeRouteActive(int src, int dst) {
    uint8_t *rec = mixerRecord(src);
    NSInteger off = FLMAnchorField(@"mixer_route_active");
    return rec && off >= 0 && dst >= 0 && dst < trackCount() && rec[off + dst * 8];  // a byte per destination, 8 apart
}

static NSArray<NSNumber *> *routes(int track, BOOL from) {
    if (!mixerRecord(track) || FLMAnchorField(@"mixer_route_active") < 0) return nil;
    NSMutableArray *out = [NSMutableArray array];
    for (int other = 0; other < trackCount(); other++)
        if (other != track && (from ? FLMNativeRouteActive(track, other) : FLMNativeRouteActive(other, track))) [out addObject:@(other)];
    return out;
}

NSArray<NSNumber *> *FLMNativeRoutes(int src) { return routes(src, YES); }
NSArray<NSNumber *> *FLMNativeInputs(int dst) { return routes(dst, NO); }

typedef int32_t (*RouteFn)(void *form, int32_t src, int32_t dst, int32_t flags, int32_t saveUndo);

BOOL FLMNativeRoute(int src, int dst, BOOL on, BOOL refresh) {
    RouteFn route = FLMAnchor(@"mixer_route_set");
    void *form = FLMFormInstance(@"TFXForm");
    if (!route || !form || !flSafe() || !mixerRecord(src) || !mixerRecord(dst)) return NO;
    // flags: bit 0 the new state, bit 1 no refresh; saveUndo 1 as the script API: FL's own routing entry
    int32_t state = route(form, src, dst, (on ? 1 : 0) | (refresh ? 0 : 2), 1);
    return state == (on ? 1 : 0);  // -1: FL refused the route; the old state: the user said no to FL's question
}

void FLMNativeRoutingChanged(void) {
    void (*changed)(void *) = FLMAnchor(@"mixer_routing_changed");
    void *form = FLMFormInstance(@"TFXForm");
    if (changed && form) changed(form);
}

NSArray<NSNumber *> *FLMNativeReroute(NSArray<NSNumber *> *children, int from, int to) {
    if (!FLMAnchor(@"mixer_route_set") || !mixerRecord(from) || !mixerRecord(to)) return nil;
    NSMutableArray *skipped = [NSMutableArray array];
    BOOL ok = YES;
    for (NSNumber *child in children) {
        int c = child.intValue;
        if (!FLMNativeRouteActive(c, from)) {
            [skipped addObject:child];
            continue;
        }
        ok = FLMNativeRoute(c, to, YES, NO) && FLMNativeRoute(c, from, NO, NO);
        if (!ok) break;
    }
    FLMNativeRoutingChanged();  // once for all of them (the script's afterRoutingChanged)
    return ok ? skipped : nil;
}

// ---- channels and patterns ----

static uint8_t *channelAt(int channel) {
    void *(*at)(void *, int) = FLMAnchor(@"channel_at");
    void *list = global(@"channels_object");
    return at && list && channel >= 0 && channel < FLMChannelCount() ? at(list, channel) : NULL;
}

BOOL FLMNativeChannelRoute(int channel, int mixer) {
    RecFn rec = FLMAnchor(@"process_rec_event");
    uint8_t (*restricted)(void *) = FLMAnchor(@"channel_route_restricted");
    NSInteger base = FLMAnchorField(@"channel_event_base");
    uint8_t *chan = channelAt(channel);
    if (!rec || !restricted || base < 0 || !chan || !flSafe() || mixer < 0 || mixer > 500) return NO;
    uint32_t event = (uint32_t)*(int32_t *)(chan + base) + 8;  // the channel's target mixer track event
    // As FL's setTargetFxTrack: an instrument track's channel is set without an entry and never to Master.
    if (restricted(chan) & 1) rec(event, MAX(mixer, 1), RecControlNoUndo);
    else rec(event, mixer, RecControl);
    return YES;
}

NSDictionary *FLMNativeChannelInfo(int channel) {
    uint8_t *chan = channelAt(channel);
    void (*name)(void *, void **, int) = vmtSlot(chan, @"channel_vmt_name");
    NSInteger color = FLMAnchorField(@"channel_color");
    if (!name || color < 0 || !FLMAnchor(@"fpc_unicodestr_release")) return nil;
    void *s = NULL;
    name(chan, &s, 0);
    return @{@"name": take(&s), @"color": @(*(uint32_t *)(chan + color) & 0xFFFFFF), @"mixer": @(FLMChannelMixer(channel))};
}

NSString *FLMNativePatternName(int pattern) {
    void (*name)(int, void **, int) = FLMAnchor(@"pattern_name");
    if (!name || !FLMAnchor(@"fpc_unicodestr_release") || pattern < 0 || pattern > 999) return nil;
    void *s = NULL;
    name(pattern, &s, 0);
    return take(&s);
}

// ---- mixer tracks and effect slots ----

static uint8_t *slotObject(int track, int slot) {
    uint8_t *rec = mixerRecord(track);
    NSInteger slots = FLMAnchorField(@"mixer_track_slots"), count = FLMAnchorField(@"mixer_slot_count");
    if (!rec || slots < 0 || count < 0 || slot < 0 || slot >= *(int32_t *)(rec + count)) return NULL;
    return *(uint8_t **)(rec + slots + slot * 8);
}

static BOOL slotLoaded(uint8_t *obj) {
    uint8_t (*valid)(void *) = FLMAnchor(@"slot_valid");
    return obj && valid && (valid(obj) & 1);
}

NSString *FLMNativeSlotName(int track, int slot) {
    uint8_t *obj = slotObject(track, slot);
    NSInteger nameOff = FLMAnchorField(@"slot_name"), infoOff = FLMAnchorField(@"plug_info"), longName = FLMAnchorField(@"plug_info_long_name");
    NSInteger intfOff = FLMAnchorField(@"holder_intf");
    if (!mixerRecord(track) || nameOff < 0 || infoOff < 0 || longName < 0 || intfOff < 0) return nil;
    if (!slotLoaded(obj)) return @"";
    // plugins.getPluginName: the plugin's info record's long name, else the slot's own name.
    uint8_t *holder = field(obj, @"slot_holder");
    void *intf = holder ? holder + intfOff : NULL;
    void *(*getPlug)(void *) = vmtSlot(intf, @"intf_get_plug");
    uint8_t *plug = getPlug ? getPlug(intf) : NULL;
    uint8_t *info = plug ? *(uint8_t **)(plug + infoOff) : NULL;
    if (info) {
        const char *name;
        memcpy(&name, info + longName, sizeof name);  // a packed record: the pointer isn't aligned
        if (!name) return @"";
        return [NSString stringWithUTF8String:name] ?: [NSString stringWithCString:name encoding:NSISOLatin1StringEncoding];
    }
    return FLMFpcString(*(void **)(obj + nameOff));
}

// The name FL's mixer shows on a slot: its own (plugins.getPluginName with userName), else the plugin's.
static NSString *slotShownName(int track, int slot) {
    uint8_t *obj = slotObject(track, slot);
    void (*userName)(void *, void **, int) = slotLoaded(obj) ? vmtSlot(obj, @"slot_vmt_name") : NULL;
    void *s = NULL;
    if (userName && FLMAnchor(@"fpc_unicodestr_release")) userName(obj, &s, 0);
    NSString *own = userName ? take(&s) : @"";
    return own.length ? own : FLMNativeSlotName(track, slot);
}

BOOL FLMNativeSlotLoaded(int track, int slot) { return slotLoaded(slotObject(track, slot)); }

BOOL FLMNativeSafe(void) { return flSafe(); }

static int slotOn(int track, int slot) {
    RecFn rec = FLMAnchor(@"process_rec_event");
    uint8_t *obj = slotObject(track, slot);
    return rec && slotLoaded(obj) ? rec(FLMEventSlotOn(track, slot), 0, RecGetValue) != 0 : -1;
}

BOOL FLMNativeSlotEnable(int track, int slot, BOOL on) {
    RecFn rec = FLMAnchor(@"process_rec_event");
    if (!rec || !flSafe() || !slotLoaded(slotObject(track, slot))) return NO;
    rec(FLMEventSlotOn(track, slot), on ? 1 : 0, RecControl);  // 1 = on, as FLMNativeMixerTrack reads it
    return YES;
}

BOOL FLMNativeSlotOpen(int track, int slot) {
    void (*show)(void *) = FLMAnchor(@"slot_show_editor");
    uint8_t *obj = slotObject(track, slot);
    if (!show || !flSafe() || !slotLoaded(obj)) return NO;
    show(obj);
    return YES;
}

BOOL FLMNativeShowMixer(int track) {
    void (*setCurrent)(void *, int, int) = FLMAnchor(@"mixer_set_current");
    void *form = FLMFormInstance(@"TFXForm");
    void *wm = field(global(@"fl_app"), @"fl_app_wm");
    void (*show)(void *, uint8_t, uint8_t) = vmtSlot(wm, @"fl_wm_show_window");
    if (!setCurrent || !form || !show || !flSafe() || track < 0 || track > FLMMixerLastInsert()) return NO;
    setCurrent(form, track, 0);  // mixer.setTrackNumber(track): no flags
    show(wm, 0, 1);              // ui.showWindow(widMixer)
    return YES;
}

static id dbOf(double volume) {
    float *k = FLMAnchor(@"mixer_volume_db_k");
    if (!k) return NSNull.null;
    float x = (float)(volume * 1.25), y = x == 1.0f ? 1.0f : (float)((exp((double)(x * *k)) - 1.0) * (double)0.1f);
    return y > 0 ? @((double)(float)(log10((double)y) * 20.0)) : NSNull.null;  // -inf isn't JSON: null
}

NSDictionary *FLMNativeMixerTrack(int track, int count) {
    uint8_t *rec = mixerRecord(track);
    uint32_t (*color)(void *) = FLMAnchor(@"mixer_track_shown_color");
    int32_t (*volume)(uint32_t, int32_t, int32_t) = FLMAnchor(@"mixer_volume_get");
    NSInteger dock = FLMAnchorField(@"mixer_track_dock");
    NSString *name = FLMMixerStripName(track);
    NSArray *to = FLMNativeRoutes(track);
    if (!rec || !color || !volume || dock < 0 || !name || !to || track > FLMMixerLastInsert()) return nil;
    double vol = volume(FLMEventMixer(track, FLMMixerVolume), 0x7fffffff, 1) / 1073741824.0;  // as mixer.getTrackVolume
    NSMutableArray *slots = [NSMutableArray array];
    for (int s = 0; s < (count > 0 ? count : 10); s++) {
        NSString *slotName = slotShownName(track, s);
        int on = slotOn(track, s);
        [slots addObject:on < 0 || !slotName ? NSNull.null : @{@"name": slotName, @"on": @(on == 1)}];
    }
    return @{@"i": @(track), @"name": name, @"color": @(color(rec) & 0xFFFFFF), @"vol": @(vol),
             @"pan": @(FLMEventGet(FLMEventMixer(track, FLMMixerPan)) * 2 - 1),
             @"ss": @(FLMEventGet(FLMEventMixer(track, FLMMixerStereo)) * 2 - 1), @"db": dbOf(vol), @"dock": @(rec[dock]),
             @"routes": to, @"slots": slots};
}

// ---- events, hint bar, transport ----

NSDictionary *FLMNativeEventText(uint32_t event) {
    RecFn rec = FLMAnchor(@"process_rec_event");
    void (*name)(void **, uint32_t, void **, int) = FLMAnchor(@"event_name");
    void (*text)(void **, uint32_t, int32_t) = FLMAnchor(@"event_value_text");
    if (!rec || !name || !text || !FLMAnchor(@"fpc_unicodestr_release")) return nil;
    void *a = NULL, *n = NULL, *t = NULL;
    name(&a, event, &n, 0);
    text(&t, event, rec(event, 0, RecGetValue));
    take(&a);
    return @{@"name": take(&n), @"text": take(&t)};
}

BOOL FLMNativeHint(NSString *text) {
    int32_t (*set)(void *, void *, int32_t) = FLMAnchor(@"hint_set");
    void *form = global(@"main_form"), *s;
    if (!set || !form || !newString(text, &s)) return NO;
    set(form, s, 0);
    take(&s);
    return YES;
}

NSString *FLMNativeHintText(void) {
    void (*hintText)(void **, void *) = FLMAnchor(@"hint_text");
    void *bar = field(global(@"fl_ui_holder"), @"fl_ui_hint_bar");
    NSInteger textOff = FLMAnchorField(@"hint_bar_text");
    if (!hintText || !bar || textOff < 0 || !FLMAnchor(@"fpc_unicodestr_release")) return nil;
    void *out = NULL;
    hintText(&out, *(void **)((uint8_t *)bar + textOff));
    return take(&out);
}

int FLMNativePlaying(void) {
    int32_t *playing = FLMAnchor(@"transport_playing");
    return playing ? *playing != 0 : -1;
}

BOOL FLMNativeTransport(NSString *action, double seconds) {
    int32_t (*transport)(uint32_t, int32_t, uint32_t, uint64_t, int32_t) = FLMAnchor(@"transport_global");
    uint8_t (*pme)(void) = FLMAnchor(@"transport_pme_flags");
    double (*toTicks)(double) = FLMAnchor(@"song_ms_to_ticks");
    void (*setPos)(double, uint32_t) = FLMAnchor(@"song_set_pos");
    int playing = FLMNativePlaying();
    if (!transport || !pme || !toTicks || !setPos || playing < 0 || !flSafe()) return NO;
    // The script API's transport.start / stop: FL's global transport commands FPT_Play (10) and FPT_Stop (11).
    if ([action isEqual:@"start"] && !playing) transport(10, 2, pme(), 8, 0);
    else if ([action isEqual:@"stop"] && playing) transport(11, 1, pme(), 8, 0);
    else if ([action isEqual:@"locate"]) setPos(toTicks((double)(long)(seconds * 1000)), 0);  // setSongPos(ms, SONGLENGTH_MS)
    else if (![action isEqual:@"start"] && ![action isEqual:@"stop"]) return NO;
    return YES;
}

// ---- the track menu's and the mixer menu's handlers ----

BOOL FLMNativeInsertTrack(int track) {
    uint8_t (*insert)(const void *, int, int) = FLMAnchor(@"playlist_insert_track");
    void (*refresh)(void *) = FLMAnchor(@"playlist_refresh"), (*update)(void *) = FLMAnchor(@"playlist_update");
    void *form = global(@"playlist_form");
    const void *arr = FLMPlaylistArrangement();
    if (!insert || !refresh || !update || !form || !arr || track < 1 || track > 500) return NO;
    if (!(insert(arr, track, 0) & 1)) {  // as EEPLTrackInsMenuClick
        refresh(form);
        update(form);
    }
    return YES;
}

static BOOL selectOnly(int first, int last) {
    return FLMPlaylistSetSelection([NSIndexSet indexSetWithIndexesInRange:NSMakeRange((NSUInteger)first, (NSUInteger)(last - first + 1))]);
}

BOOL FLMNativeGroup(int first, int last, BOOL group) {
    void (*link)(const void *, int, int) = FLMAnchor(@"playlist_group_selected");
    void (*changed)(int) = FLMAnchor(@"project_changed");
    const void *arr = FLMPlaylistArrangement();
    if (!link || !changed || !arr || first < (group ? 2 : 1) || last < first || last > 500 || !selectOnly(first, last)) return NO;
    link(arr, group ? 1 : 0, 1);  // FL's entry "group with above track" / "ungroup from above track"
    changed(1);
    return YES;
}

BOOL FLMNativeMoveTrack(int track, int direction) {
    void (*move)(const void *, int, int) = FLMAnchor(@"playlist_move_selected");
    const void *arr = FLMPlaylistArrangement();
    if (!move || !arr || track < 1 || track > 500 || !direction || !selectOnly(track, track)) return NO;
    move(arr, direction < 0 ? -1 : 1, -1);
    return YES;
}

BOOL FLMNativeDock(int track, NSString *side) {
    NSUInteger tag = [@[@"left", @"middle", @"right"] indexOfObject:side];
    void (*save)(void *, const void *, int) = FLMAnchor(@"undo_save_mixer");
    void *mgr = global(@"undo_manager");
    void (*showArea)(void *, void *) = FLMAnchor(@"mixer_dock_area_show");
    void (*layout)(void *, int) = FLMAnchor(@"mixer_layout");
    void (*changed)(int) = FLMAnchor(@"project_changed");
    NSInteger dock = FLMAnchorField(@"mixer_track_dock");
    uint8_t *form = FLMFormInstance(@"TFXForm"), *rec = mixerRecord(track);
    void *area = field(form, tag == 0 ? @"fx_dock_left_area" : @"fx_dock_right_area");
    NSInteger back = FLMAnchorField(@"dock_show_area_frame");
    if (tag == NSNotFound || !save || !mgr || !showArea || !layout || !changed || dock < 0 || !form || !rec || back < 0 || back > 0x1000 ||
        !area || track < 1 || track > FLMMixerLastInsert())
        return NO;
    // DockToLMenuClick's own steps for this one track; FL's handler docks the selected and current tracks (its filter,
    // anchor mixer_dock_allowed, passes either), so a track the mod just inserted would be docked as well.
    save(mgr, FLMFpcConstString(@"dock mixer track(s)"), tag == 0 ? 2 : tag == 2 ? 4 : 0);
    rec[dock] = (uint8_t)tag;
    if (tag != 1) {
        // The area's show is a nested procedure of the handler: it reads only the form, at its frame minus
        // dock_show_area_frame, so a frame holding just the form stands in for the handler's.
        uint8_t frame[back + 8];
        memcpy(frame, &form, sizeof form);
        showArea(frame + back, area);
    }
    layout(form, 4);
    changed(1);
    return rec[dock] == tag;
}

// ---- FL's mixer notifications ----

#include <stdatomic.h>

NSString *const FLMMixerDirty = @"FLMMixerDirty";
NSString *const FLMControlsDirty = @"FLMControlsDirty";

static void (*origTrackDirty)(int32_t track);
static _Atomic uint64_t gDirty[8];  // tracks 0…501 as bits; bit 511 = -1 (every track)
static dispatch_source_t gDirtySource;  // DATA_OR on the main queue: signalled from any thread without an allocation

static void deliverDirty(void) {
    NSMutableArray *tracks = [NSMutableArray array];
    for (int w = 0; w < 8; w++) {
        uint64_t bits = atomic_exchange(&gDirty[w], 0);
        for (int b = 0; bits; b++, bits >>= 1)
            if (bits & 1) [tracks addObject:@(w * 64 + b == 511 ? -1 : w * 64 + b)];
    }
    if (!tracks.count) return;
    [tracks sortUsingSelector:@selector(compare:)];
    [NSNotificationCenter.defaultCenter postNotificationName:FLMMixerDirty object:nil userInfo:@{@"tracks": tracks}];
    [NSNotificationCenter.defaultCenter postNotificationName:FLMControlsDirty object:nil];  // FL sets the controls flag in the same call
}

// Any thread FL calls it on: no allocation here (a source's merge, not a queued block), one delivery per burst.
static void trackDirtyHook(int32_t track) {
    origTrackDirty(track);
    int bit = track >= 0 && track < 502 ? track : 511;
    atomic_fetch_or(&gDirty[bit / 64], 1ull << (bit % 64));
    dispatch_source_merge_data(gDirtySource, 1);
}

static BOOL startNativeStart(void);

// A second call returns at once (every service's Start is idempotent).
BOOL FLMNativeStart(void) {
    static BOOL started, ok;
    if (!started) {
        started = YES;
        ok = startNativeStart();
    }
    return ok;
}

static BOOL startNativeStart(void) {
    gDirtySource = dispatch_source_create(DISPATCH_SOURCE_TYPE_DATA_OR, 0, 0, dispatch_get_main_queue());
    dispatch_source_set_event_handler(gDirtySource, ^{ deliverDirty(); });
    dispatch_resume(gDirtySource);
    BOOL ok = FLMInlineHookAnchor(@"mixer_track_dirty", (void *)trackDirtyHook, (void **)&origTrackDirty);
    FLMLog(@"native: FL's mixer notifications %@", ok ? @"hooked" : @"unavailable (no mixer events)");
    return ok;
}

// ---- dev ----

static uint64_t now(void) { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW); }

// native_<name>: the function's result (nil: an error) and how long the call took inside FL.
static void timed(NSString *name, id _Nullable (^call)(NSDictionary *a)) {
    FLMDevRegister([@"native_" stringByAppendingString:name], ^(NSDictionary *a, FLMReply reply) {
        uint64_t t0 = now();
        id result = call(a);
        double us = (now() - t0) / 1000.0;
        if (result) reply(@{@"result": result, @"us": @(us)}, nil);
        else reply(nil, [NSString stringWithFormat:@"native_%@: unavailable or refused", name]);
    });
}

static id ok(BOOL done) { return done ? @YES : nil; }

void FLMNativeDevStart(void) {
    timed(@"route_active", ^id(NSDictionary *a) { return @(FLMNativeRouteActive([a[@"src"] intValue], [a[@"dst"] intValue])); });
    timed(@"routes", ^id(NSDictionary *a) { return FLMNativeRoutes([a[@"track"] intValue]); });
    timed(@"inputs", ^id(NSDictionary *a) { return FLMNativeInputs([a[@"track"] intValue]); });
    timed(@"route", ^id(NSDictionary *a) { return ok(FLMNativeRoute([a[@"src"] intValue], [a[@"dst"] intValue], [a[@"on"] boolValue], YES)); });
    timed(@"reroute", ^id(NSDictionary *a) {
        NSArray *skipped = FLMNativeReroute(a[@"children"], [a[@"from"] intValue], [a[@"to"] intValue]);
        return skipped ? @{@"skipped": skipped} : nil;
    });
    timed(@"channel_route", ^id(NSDictionary *a) { return ok(FLMNativeChannelRoute([a[@"channel"] intValue], [a[@"mixer"] intValue])); });
    timed(@"channel_info", ^id(NSDictionary *a) { return FLMNativeChannelInfo([a[@"channel"] intValue]); });
    timed(@"pattern_name", ^id(NSDictionary *a) { return FLMNativePatternName([a[@"pattern"] intValue]); });
    timed(@"mixer_track", ^id(NSDictionary *a) { return FLMNativeMixerTrack([a[@"track"] intValue], [a[@"slots"] intValue]); });
    timed(@"slot_name", ^id(NSDictionary *a) { return FLMNativeSlotName([a[@"track"] intValue], [a[@"slot"] intValue]); });
    timed(@"slot_enable", ^id(NSDictionary *a) { return ok(FLMNativeSlotEnable([a[@"track"] intValue], [a[@"slot"] intValue], [a[@"on"] boolValue])); });
    timed(@"slot_open", ^id(NSDictionary *a) { return ok(FLMNativeSlotOpen([a[@"track"] intValue], [a[@"slot"] intValue])); });
    timed(@"show_mixer", ^id(NSDictionary *a) { return ok(FLMNativeShowMixer([a[@"track"] intValue])); });
    timed(@"event_text", ^id(NSDictionary *a) { return FLMNativeEventText([a[@"event"] unsignedIntValue]); });
    timed(@"hint", ^id(NSDictionary *a) { return ok(FLMNativeHint([a[@"text"] description])); });
    timed(@"hint_text", ^id(NSDictionary *a) { return FLMNativeHintText(); });
    timed(@"transport", ^id(NSDictionary *a) { return ok(FLMNativeTransport([a[@"action"] description], [a[@"seconds"] doubleValue])); });
    timed(@"playing", ^id(NSDictionary *a) { int p = FLMNativePlaying(); return p < 0 ? nil : @(p == 1); });
    timed(@"insert_track", ^id(NSDictionary *a) { return ok(FLMNativeInsertTrack([a[@"track"] intValue])); });
    timed(@"group", ^id(NSDictionary *a) { return ok(FLMNativeGroup([a[@"first"] intValue], [a[@"last"] intValue], [a[@"group"] boolValue])); });
    timed(@"move_track", ^id(NSDictionary *a) { return ok(FLMNativeMoveTrack([a[@"track"] intValue], [a[@"direction"] intValue])); });
    timed(@"dock", ^id(NSDictionary *a) { return ok(FLMNativeDock([a[@"track"] intValue], [a[@"side"] description])); });
    timed(@"pl_name", ^id(NSDictionary *a) { return ok(FLMPlaylistSetNameColor([a[@"track"] intValue], a[@"name"], a[@"color"])); });
    FLMDevRegister(@"script_timed", ^(NSDictionary *a, FLMReply reply) {
        uint64_t t0 = now();
        [FLMBridge.shared send:a[@"script"] reply:^(NSDictionary *r, NSString *e) {
            reply(@{@"result": r ?: NSNull.null, @"error": e ?: NSNull.null, @"us": @((now() - t0) / 1000.0)}, nil);
        }];
    });
}
