// Per-clip rendering of the Playlist's audio clips inside FL's voice path (clip_render.h): the clip table the audio
// threads read, the voice hooks and FL's clip-edit hooks.
#import "clip_render.h"
#import <AppKit/AppKit.h>
#import "anchors.h"
#import "hooks.h"
#import "inline_hook.h"
#import "log.h"
#import "fl_mixer.h"

#import <mach/mach.h>
#import <mach/mach_vm.h>
#import <pthread.h>
#import <stdatomic.h>

// The current arrangement's audio clips as the audio threads decide with them, sorted by FL's clip ID (anchor clip_id:
// kept through moves and FL's undo, new for a new clip). One block, published whole; an old one is freed seconds later:
// a fixed delay instead of a reader count, enough while an audio block takes milliseconds.
typedef struct {
    int count;
    uint32_t *ids;
    int16_t *tracks;
    uint16_t *channels;
} Clips;
typedef struct {
    int count;
    uint32_t keys[];  // the clip IDs a mod renders (FLMClipRenderOwn), sorted
} Owned;

static _Atomic(Clips *) gClips;
static _Atomic(Owned *) gOwned;
static _Atomic int16_t gStrips[501];  // the strip rule's strip for each Playlist track, -1: FL's own routing

// Each audio clip voice FL started for a Playlist clip: its clip's ID (low 32 bits) and whether that clip was in the
// table then (a clip painted during playback may start before the table has it: never cut as deleted). Voices are FL's
// pooled objects, so the slots stay theirs; a voice past the 4096 slots plays as FL plays it.
enum { kVoices = 4096 };
static const uint64_t kKnown = 1ull << 32;
static _Atomic(void *) gVoiceKeys[kVoices];
static _Atomic uint64_t gVoiceClip[kVoices];
// A strip switch under way: the strip the voice goes to next block, plus 1 (0: none).
static _Atomic int16_t gVoiceNext[kVoices];
// The Playlist track of the clip the voice started for (0: not a clip's voice).
static _Atomic int16_t gVoiceTrack[kVoices];

static void *gVoiceVMT;  // TMixVoiceAudioClip
static NSInteger gClipID = -1, gClipTrack = -1, gVoiceMixer = -1, gVoiceRelease = -1;
static NSInteger gVoiceChannel = -1, gChannelDeclick = -1;  // voice → its channel; the channel's declicking mode
static NSInteger gChannelType = -1, gEnvelopeFrames = -1;    // channel: its type; a release envelope: its length
static void *const *gDeclick;  // FL's release envelope per declicking mode (filled once FL's audio engine runs)
static void *const *gShortDeclick;  // FL's short release envelope, the one its quick release puts on a releasing voice
static const int32_t *gBlockSize;
static void (*const *gZero)(void *, int64_t);  // FL's own fill FL clears a voice's buffer with
static _Atomic int64_t gStarted, gRouted, gSilenced, gCut;
static double gRebuildMs;  // the last table rebuild (main thread)
static uint64_t gRebuilds;  // table rebuilds since the start (dev)
static NSMutableDictionary<NSNumber *, NSNumber *> *gNewest;  // audio channel -> track of its newest clip (main thread)
static int (^gTrackStrips)(int track, BOOL hasClips);  // the rule a mod set (FLMClipRenderSetTrackStrips), nil: FL's routing
static BOOL gActive;  // the voice hooks are in

static int voiceSlot(void *voice, BOOL add) {
    uint32_t h = (uint32_t)(((uintptr_t)voice >> 4) * 2654435761u) % kVoices;
    for (int n = 0; n < kVoices; n++, h = (h + 1) % kVoices) {
        void *k = atomic_load(&gVoiceKeys[h]);
        if (k == voice) return (int)h;
        if (k) continue;
        if (!add) return -1;
        void *empty = NULL;
        if (atomic_compare_exchange_strong(&gVoiceKeys[h], &empty, voice) || empty == voice) return (int)h;
    }
    return -1;
}

static int findClip(const Clips *c, uint32_t id) {
    int lo = 0, hi = c ? c->count - 1 : -1;
    while (lo <= hi) {
        int mid = (lo + hi) / 2;
        if (c->ids[mid] == id) return mid;
        if (c->ids[mid] < id) lo = mid + 1;
        else hi = mid - 1;
    }
    return -1;
}

static BOOL owned(uint32_t key) {
    const Owned *o = atomic_load(&gOwned);
    int lo = 0, hi = o ? o->count - 1 : -1;
    while (lo <= hi) {
        int mid = (lo + hi) / 2;
        if (o->keys[mid] == key) return YES;
        if (o->keys[mid] < key) lo = mid + 1;
        else hi = mid - 1;
    }
    return NO;
}

#pragma mark - FL's audio threads

// FL starts a voice (note, Playlist clip or NULL, offset). An audio clip's voice is mixed into its track's strip in
// Sync mode (the voice's mixer track, anchor clip_voice_mixer, which FL's mixing reads every block).
static void *(*gOrigStart)(void *note, void *clip, int32_t offset);
static void *startHook(void *note, void *clip, int32_t offset) {
    void *voice = gOrigStart(note, clip, offset);
    if (!voice || *(void **)voice != gVoiceVMT) return voice;
    int slot = voiceSlot(voice, YES);
    uint64_t info = 0;
    // Audio clips only: the voice's channel is an audio clip channel (CT_AudioClip, 4) and the clip one of its clips
    // (source below 0x5000); a pattern's notes come without a clip and are never routed here.
    uint8_t *channel = *(uint8_t **)((uint8_t *)voice + gVoiceChannel);
    BOOL audioClip = clip && channel && *(int32_t *)(channel + gChannelType) == 4 && *(uint16_t *)((uint8_t *)clip + 6) < 0x5000;
    if (audioClip) {
        uint32_t id = *(uint32_t *)((uint8_t *)clip + gClipID);
        info = id | (findClip(atomic_load(&gClips), id) >= 0 ? kKnown : 0);
        int track = 500 - *(uint16_t *)((uint8_t *)clip + gClipTrack);
        int strip = track >= 1 && track <= 500 ? atomic_load(&gStrips[track]) : -1;
        if (strip >= 0) *(int32_t *)((uint8_t *)voice + gVoiceMixer) = strip;
        atomic_fetch_add(&gStarted, 1);
        if (slot >= 0) atomic_store(&gVoiceTrack[slot], (int16_t)(track >= 1 && track <= 500 ? track : 0));
    } else if (slot >= 0) {
        atomic_store(&gVoiceTrack[slot], 0);
    }
    if (slot >= 0) atomic_store(&gVoiceClip[slot], info);
    return voice;
}

// The audio clip voice's render (a TMixVoiceAudioClip virtual method, anchor clip_voice_render: its frames into its own
// buffer `*out`, cleared first with FL's fill over 2 x block size floats; FL mixes it afterwards). FL renders as
// always; then, by the clip's state now: deleted, a short fade over this block and the voice ends; owned by a mod,
// silent; else into its track's strip.
typedef void (*RenderFn)(void *voice, void *a, void *mix, float **out, int32_t *frames, uint8_t *finished, void *g);
static RenderFn gOrigRender;
static void renderHook(void *voice, void *a, void *mix, float **out, int32_t *frames, uint8_t *finished, void *g) {
    int slot = voiceSlot(voice, NO);
    uint64_t info = slot >= 0 ? atomic_load(&gVoiceClip[slot]) : 0;
    int16_t started = slot >= 0 ? atomic_load(&gVoiceTrack[slot]) : 0;  // its track at the start; 0: not a clip's voice
    const Clips *c = started ? atomic_load(&gClips) : NULL;
    int i = c && (uint32_t)info ? findClip(c, (uint32_t)info) : -1;
    void *const *declick = gDeclick;
    uint8_t *channel = *(uint8_t **)((uint8_t *)voice + gVoiceChannel);
    if (c && i < 0 && (info & kKnown) && channel && declick && declick[channel[gChannelDeclick] & 7]) {
        // Its clip was deleted: FL's own release from this block's start (a voice virtual method, anchor
        // clip_voice_release), with the declick envelope of the channel's declicking mode; FL ends the voice when the
        // envelope is through.
        ((void (*)(void *, int32_t))(*(void ***)voice)[gVoiceRelease / 8])(voice, 0);
        atomic_store(&gVoiceClip[slot], 0);
        atomic_fetch_add(&gCut, 1);
    }
    gOrigRender(voice, a, mix, out, frames, finished, g);
    if (!c || !*out || (i < 0 && (info & kKnown))) return;  // not a Playlist clip's voice, or its clip gone: FL's own
    // A clip FL started while it was being placed (a Browser drop while playing) may carry no ID the table knows: its
    // track at the start decides its strip then.
    int track = i >= 0 ? c->tracks[i] : started;
    if (i >= 0 && owned((uint32_t)info)) {  // the mod renders this clip, wherever it is now
        (*gZero)(*out, (int64_t)*gBlockSize << 1);
        atomic_fetch_add(&gSilenced, 1);
        return;
    }
    // Another strip: the voice fades out over the end of this block on the old one and in over the start of the next on
    // the new one, FL's short declick each way (88 frames at 44.1 kHz), so neither strip gets a step.
    int strip = atomic_load(&gStrips[track]);
    int32_t *mixer = (int32_t *)((uint8_t *)voice + gVoiceMixer);
    int n = *frames, ramp = MIN(n, gShortDeclick && *gShortDeclick ? MAX(1, *(int32_t *)((uint8_t *)*gShortDeclick + gEnvelopeFrames)) : 88);
    int16_t next = atomic_exchange(&gVoiceNext[slot], 0);
    if (next > 0) {  // the switch's second half: on the new strip, faded in
        *mixer = next - 1;
        for (int f = 0; f < ramp; f++) {
            float gain = (float)(f + 1) / (float)(ramp + 1);
            (*out)[2 * f] *= gain;
            (*out)[2 * f + 1] *= gain;
        }
    } else if (strip >= 0 && *mixer != strip) {  // its first half: still on the old strip, faded out
        for (int f = 0; f < ramp; f++) {
            float gain = 1.0f - (float)(f + 1) / (float)(ramp + 1);
            (*out)[2 * (n - ramp + f)] *= gain;
            (*out)[2 * (n - ramp + f) + 1] *= gain;
        }
        atomic_store(&gVoiceNext[slot], (int16_t)(strip + 1));
        atomic_fetch_add(&gRouted, 1);
    }
}

#pragma mark - main thread

static void retire(void *old) {
    if (old) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ free(old); });
}

static int compareU32(const void *a, const void *b) {
    uint32_t x = *(const uint32_t *)a, y = *(const uint32_t *)b;
    return x < y ? -1 : x > y;
}

static int compareU64(const void *a, const void *b) {
    uint64_t x = *(const uint64_t *)a, y = *(const uint64_t *)b;
    return x < y ? -1 : x > y;
}

// The clip table and the strips again, from FL's clip list as it is now (about 0.1 ms for 1500 clips).
static void rebuildNow(void);
static void rebuild(void) {
    CFAbsoluteTime t0 = CFAbsoluteTimeGetCurrent();
    rebuildNow();
    gRebuildMs = (CFAbsoluteTimeGetCurrent() - t0) * 1000;
    gRebuilds++;
}

static void rebuildNow(void) {
    void *(*arrangement)(void) = FLMAnchor(@"playlist_current_arrangement");
    void **channels = FLMAnchor(@"channels_object");
    void *(*channelAt)(void *, int) = FLMAnchor(@"channel_at");
    NSDictionary<NSString *, NSNumber *> *f = FLMAnchorFields(@[@"arr_clips", @"list_data", @"list_item_size", @"list_count", @"clip_source",
                                                                @"channel_type"]);
    if (!arrangement || !channels || !*channels || !channelAt || !f) return;
    uint8_t *list = *(uint8_t **)((uint8_t *)arrangement() + f[@"arr_clips"].integerValue);
    uint8_t *items = list ? *(uint8_t **)(list + f[@"list_data"].integerValue) : NULL;
    uint32_t size = list ? *(uint32_t *)(list + f[@"list_item_size"].integerValue) : 0;
    uint32_t count = list ? *(uint32_t *)(list + f[@"list_count"].integerValue) : 0;
    if (count && (!items || size < 0x58 || size > 4096)) return;
    uint64_t *rows = malloc(sizeof(uint64_t) * (count + 1));  // id << 32 | track << 16 | channel
    int n = 0;
    BOOL used[501] = {NO};
    for (uint32_t k = 0; k < count; k++) {
        uint8_t *clip = items + (size_t)k * size;
        uint16_t source = *(uint16_t *)(clip + f[@"clip_source"].integerValue);
        int track = 500 - *(uint16_t *)(clip + gClipTrack);
        uint8_t *channel = source < 0x5000 ? channelAt(*channels, source) : NULL;
        if (!channel || track < 1 || track > 500 || *(int32_t *)(channel + f[@"channel_type"].integerValue) != 4) continue;  // audio clips
        rows[n++] = (uint64_t)*(uint32_t *)(clip + gClipID) << 32 | (uint64_t)track << 16 | source;
        used[track] = YES;
    }
    qsort(rows, (size_t)n, sizeof(uint64_t), compareU64);
    Clips *c = malloc(sizeof(Clips) + (size_t)n * (sizeof(uint32_t) + sizeof(int16_t) + sizeof(uint16_t)));
    c->count = n;
    c->ids = (uint32_t *)(c + 1);
    c->tracks = (int16_t *)(c->ids + n);
    c->channels = (uint16_t *)(c->tracks + n);
    for (int k = 0; k < n; k++) {
        c->ids[k] = (uint32_t)(rows[k] >> 32);
        c->tracks[k] = (int16_t)(rows[k] >> 16 & 0xffff);
        c->channels[k] = (uint16_t)(rows[k] & 0xffff);
    }
    free(rows);
    // The rule's strips first: a clip found in the new table must already have its strip. A track with no audio clip
    // yet is asked too: a clip placed while FL plays finds its strip.
    static NSMutableIndexSet *told;  // tracks already logged without a strip
    if (!told) told = [NSMutableIndexSet indexSet];
    for (int t = 1; t <= 500; t++) {
        int strip = gTrackStrips ? gTrackStrips(t, used[t]) : -1;
        atomic_store(&gStrips[t], (int16_t)(strip > 0 ? strip : -1));
        // A rule set, audio clips on the track, no strip for them: they play on their channel's target. Said once per
        // track.
        if (gTrackStrips && used[t] && strip <= 0 && ![told containsIndex:(NSUInteger)t]) {
            [told addIndex:(NSUInteger)t];
            FLMLog(@"clip render: track %d has audio clips but no strip (the rule's answer %d): they play on their channel's "
                   @"target until it has one", t, strip);
        } else if (strip > 0) {
            [told removeIndex:(NSUInteger)t];
        }
    }
    // Each audio channel's newest clip (the highest ID: FL's latest placement) and its track
    // (FLMClipRenderNewestTracks).
    [gNewest removeAllObjects];
    for (int k = 0; k < n; k++) {  // ids ascending: the last one per channel wins
        gNewest[@(c->channels[k])] = @(c->tracks[k]);
    }
    retire(atomic_exchange(&gClips, c));
}

static void edited(void);

void FLMClipRenderSetTrackStrips(int (^strips)(int track, BOOL hasClips)) {
    gTrackStrips = [strips copy];
    if (!gActive) return;
    edited();  // the table and the mods' clip-edit callbacks follow the new rule now
}

void FLMClipRenderRefresh(void) {
    if (gActive) edited();
}

int FLMClipStrip(int track, int channel) {
    int strip = track >= 1 && track <= 500 ? atomic_load(&gStrips[track]) : -1;
    return strip > 0 ? strip : FLMChannelMixer(channel);
}

BOOL FLMClipRenderActive(void) { return gActive; }

NSDictionary<NSNumber *, NSNumber *> *FLMClipRenderNewestTracks(void) { return [gNewest copy] ?: @{}; }

void FLMClipRenderOwn(const uint32_t *keys, int count) {
    Owned *o = malloc(sizeof(Owned) + sizeof(uint32_t) * (size_t)MAX(count, 0));
    o->count = MAX(count, 0);
    if (count > 0) memcpy(o->keys, keys, sizeof(uint32_t) * (size_t)count);
    qsort(o->keys, (size_t)o->count, sizeof(uint32_t), compareU32);
    retire(atomic_exchange(&gOwned, o));
}

#pragma mark - FL's clip edits

// FL's own functions that change the Playlist's clips. The table follows at once, inside FL's call (FL's next audio
// block decides with it); the mods' blocks run right after, on the main thread.
static NSMutableArray<dispatch_block_t> *gOnEdit;
static void *(*gOrigApplyEdit)(void *, void *, void *);
static int32_t (*gOrigAddClip)(void *, void *);
static void (*gOrigPackClips)(void *);
static int32_t (*gOrigMoveClip)(void *, int64_t, int64_t, int32_t);
static void (*gOrigGridMove)(void *, void *, void *, void *, void *, void *);
static void (*gOrigRestorePlaylist)(void *, void *, int32_t, int32_t, int32_t);

void FLMClipRenderOnEdit(dispatch_block_t block) {
    if (!gOnEdit) gOnEdit = [NSMutableArray array];
    [gOnEdit addObject:[block copy]];
}

static void *currentClipList(void) {
    void *(*arrangement)(void) = FLMAnchor(@"playlist_current_arrangement");
    NSInteger off = FLMAnchorField(@"arr_clips");
    return arrangement && off >= 0 ? *(void **)((uint8_t *)arrangement() + off) : NULL;
}

static void edited(void) {
    if (!pthread_main_np()) return;
    rebuild();
    for (dispatch_block_t block in [gOnEdit copy]) block();
}

static void *applyEditHook(void *tool, void *callback, void *context) {
    void *result = gOrigApplyEdit(tool, callback, context);
    edited();
    return result;
}

static int32_t addClipHook(void *list, void *record) {
    int32_t index = gOrigAddClip(list, record);
    if (pthread_main_np() && list == currentClipList()) edited();  // other lists (copies, FL's timers) don't count
    return index;
}

// A single clip dragged (not a selection): FL moves its record within the sorted list (TPLRecChannel's move, through
// TRecChannel's).
static int32_t moveClipHook(void *list, int64_t index, int64_t position, int32_t flag) {
    int32_t moved = gOrigMoveClip(list, index, position, flag);
    if (pthread_main_np() && list == currentClipList()) edited();
    return moved;
}

// The Playlist grid's mouse move (every drag step): a clip dragged to another track changes only its track field, in
// FL's drag code itself, through none of the functions above; with the button down the table follows here.
static void gridMoveHook(void *a, void *b, void *c, void *d, void *e, void *f) {
    gOrigGridMove(a, b, c, d, e, f);
    if (pthread_main_np() && NSApp.currentEvent.type == NSEventTypeLeftMouseDragged) edited();
}

static void packClipsHook(void *list) {
    gOrigPackClips(list);
    if (pthread_main_np() && list == currentClipList()) edited();
}

static void restorePlaylistHook(void *snapshot, void *links, int32_t a, int32_t b, int32_t c) {
    gOrigRestorePlaylist(snapshot, links, a, b, c);
    edited();
}

#pragma mark - start

// A method of an FL class replaced in its method table (data: no thread can be caught inside the patch).
static BOOL patchMethod(void *vmt, NSInteger slot, void *replacement, void **original) {
    void **entry = (void **)((uint8_t *)vmt + slot);
    mach_vm_address_t page = (mach_vm_address_t)entry & ~(mach_vm_address_t)(vm_page_size - 1);
    vm_region_basic_info_data_64_t info;
    mach_vm_address_t address = page;
    mach_vm_size_t size = 0;
    mach_msg_type_number_t count = VM_REGION_BASIC_INFO_COUNT_64;
    mach_port_t object = MACH_PORT_NULL;
    if (mach_vm_region(mach_task_self(), &address, &size, VM_REGION_BASIC_INFO_64, (vm_region_info_t)&info, &count, &object) != KERN_SUCCESS ||
        (info.protection & VM_PROT_EXECUTE))
        return NO;
    if (mach_vm_protect(mach_task_self(), page, vm_page_size, FALSE, VM_PROT_READ | VM_PROT_WRITE | VM_PROT_COPY) != KERN_SUCCESS) return NO;
    *original = *entry;
    *entry = replacement;
    mach_vm_protect(mach_task_self(), page, vm_page_size, FALSE, info.protection);
    return YES;
}

void FLMClipRenderStart(void) {
    static BOOL started;
    if (started) return;
    started = YES;
    gVoiceVMT = FLMAnchor(@"clip_voice_vmt");
    gClipID = FLMAnchorField(@"clip_id");
    gClipTrack = FLMAnchorField(@"clip_track_reversed");
    gVoiceMixer = FLMAnchorField(@"clip_voice_mixer");
    gVoiceRelease = FLMAnchorField(@"clip_voice_release");
    gChannelType = FLMAnchorField(@"channel_type");
    gVoiceChannel = FLMAnchorField(@"clip_voice_channel");
    gChannelDeclick = FLMAnchorField(@"channel_declick_mode");
    gEnvelopeFrames = FLMAnchorField(@"declick_envelope_frames");
    gBlockSize = FLMAnchor(@"mix_block_size");
    gZero = FLMAnchor(@"mix_zero_fn");
    NSInteger render = FLMAnchorField(@"clip_voice_render");
    const uint8_t *name = gVoiceVMT ? *(const uint8_t **)((uint8_t *)gVoiceVMT + 24) : NULL;  // FPC VMT: its class name
    if (!name || name[0] != 18 || memcmp(name + 1, "TMixVoiceAudioClip", 18) || gClipID < 0 || gClipTrack < 0 || gVoiceMixer < 0 ||
        !gBlockSize || !gZero || render < 0 || gVoiceRelease < 0 || gChannelType < 0 || gVoiceChannel < 0 || gChannelDeclick < 0 ||
        gEnvelopeFrames < 0) {
        FLMLog(@"clip render: anchors missing: FL plays its clips as it always does");
        return;
    }
    for (int t = 0; t <= 500; t++) atomic_store(&gStrips[t], -1);
    gNewest = [NSMutableDictionary dictionary];
    rebuild();  // before the hooks: a voice FL starts finds its clip
    if (!FLMInlineHookAnchor(@"clip_voice_start", (void *)startHook, (void **)&gOrigStart) ||
        !patchMethod(gVoiceVMT, render, (void *)renderHook, (void **)&gOrigRender)) {
        FLMLog(@"clip render: FL's voice start or the clip voice's render not hooked");
        return;
    }
    BOOL edits = FLMInlineHookAnchor(@"clip_tool_apply", (void *)applyEditHook, (void **)&gOrigApplyEdit);
    edits &= FLMInlineHookAnchor(@"clip_list_add", (void *)addClipHook, (void **)&gOrigAddClip);
    edits &= FLMInlineHookAnchor(@"clip_list_pack", (void *)packClipsHook, (void **)&gOrigPackClips);
    edits &= FLMInlineHookAnchor(@"clip_list_move", (void *)moveClipHook, (void **)&gOrigMoveClip);
    edits &= FLMInlineHookAnchor(@"playlist_grid_mouse_move", (void *)gridMoveHook, (void **)&gOrigGridMove);
    edits &= FLMInlineHookAnchor(@"playlist_restore", (void *)restorePlaylistHook, (void **)&gOrigRestorePlaylist);
    gActive = YES;
    // What no hooked edit covers (a project opened, a channel's type, the rule's strips moving): four times a second.
    static dispatch_source_t timer;
    timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    dispatch_source_set_timer(timer, DISPATCH_TIME_NOW, 250 * NSEC_PER_MSEC, 50 * NSEC_PER_MSEC);
    dispatch_source_set_event_handler(timer, ^{  // stops when FL quits: its clip lists and channels go
        if (FLMQuitting()) dispatch_source_cancel(timer);
        else rebuild();
    });
    dispatch_resume(timer);
    FLMLog(@"clip render: per clip inside FL's voice path%@", edits ? @"" : @" (not every clip edit of FL's hooked: the timer follows those)");
    gDeclick = FLMAnchor(@"voice_declick_envelopes");
    gShortDeclick = FLMAnchor(@"voice_short_declick");
}

NSDictionary *FLMClipRenderStats(void) {
    const Clips *c = atomic_load(&gClips);
    const Owned *o = atomic_load(&gOwned);
    NSMutableDictionary *strips = [NSMutableDictionary dictionary];
    for (int t = 1; t <= 500; t++)
        if (atomic_load(&gStrips[t]) >= 0) strips[@(t).stringValue] = @(atomic_load(&gStrips[t]));
    NSMutableArray *declick = [NSMutableArray array];  // FL's release length per declicking mode, in frames
    for (int mode = 0; gDeclick && mode < 8; mode++) [declick addObject:gDeclick[mode] ? @(*(int32_t *)((uint8_t *)gDeclick[mode] + gEnvelopeFrames)) : @(-1)];
    return @{@"declick": declick, @"started": @(atomic_load(&gStarted)), @"routed": @(atomic_load(&gRouted)), @"silenced": @(atomic_load(&gSilenced)),
             @"cut": @(atomic_load(&gCut)), @"rebuild_ms": @(gRebuildMs), @"rebuilds": @(gRebuilds), @"clips": @(c ? c->count : 0), @"owned": @(o ? o->count : 0), @"strips": strips};
}
