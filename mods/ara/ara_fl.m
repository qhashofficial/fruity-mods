// The ARA mod's FL access (ara_fl.h): FL's VST3 loader hooked, a mixer slot read down to its plug-in, a Playlist
// track's audio clips read as regions, and the tempo, routing and windows the session needs.
#import "ara_fl.h"
#import <ARA_API/ARAInterface.h>
#import "ara_vst3.h"
#import "ara_sample.h"
#import "anchors.h"
#import "inline_hook.h"
#import "log.h"
#import "strip_rule.h"
#import "clip_render.h"
#import "menu.h"

#import <AppKit/AppKit.h>
#import <dlfcn.h>
#import <mach-o/dyld.h>
#import <mach/mach_vm.h>
#import <mach/mach.h>

#pragma mark - FL's VST3 loader

typedef void *(*CreateFn)(const uint16_t *path);
static CreateFn gCreateBody;  // the export's body: FL's CreateVST3Instance

static NSString *utf16(const uint16_t *text) {
    if (!text) return @"";
    NSUInteger n = 0;
    while (text[n] && n < 4096) n++;
    return [NSString stringWithCharacters:text length:n];
}

// Module paths whose factory exposes ARA's main factory class, seen at their load: the runtime list of ARA plug-ins,
// kept in the support dir's cache (FLMARADatabasePlugins).
static NSMutableSet<NSString *> *gARAModules;
static void (^gModuleSeen)(NSString *module);
void FLMARAOnARAModule(void (^seen)(NSString *module)) { gModuleSeen = seen; }

// Every module FL loads comes through here. An ARA module's factory gets the proxy at once, armed or not: FL may keep
// the module and create later instances from the same factory without coming here again, and the proxy acts only while
// a binding is pending.
static void *hookedCreateVST3Instance(const uint16_t *path) {
    void *record = gCreateBody(path);
    void **factory = record ? (void **)((uint8_t *)record + 8) : NULL;  // the module record's IPluginFactory
    static int noProxy = -1;  // dev: FLMODS_ARA_NO_PROXY=1 leaves every factory alone
    if (noProxy < 0) noProxy = getenv("FLMODS_ARA_NO_PROXY") && !strcmp(getenv("FLMODS_ARA_NO_PROXY"), "1");
    if (!noProxy && factory && *factory && !FLMARAIsProxy(*factory) && FLMARAFactoryHasARA(*factory)) {
        void *proxy = FLMARAWrapFactory(*factory);
        if (proxy) {
            *factory = proxy;
            NSString *module = utf16(path).stringByStandardizingPath;
            FLMLog(@"ara: ARA factory seen in %@: proxy installed", module);
            dispatch_async(dispatch_get_main_queue(), ^{
                if (!gARAModules) gARAModules = [NSMutableSet set];
                if ([gARAModules containsObject:module]) return;
                [gARAModules addObject:module];
                if (gModuleSeen) gModuleSeen(module);
            });
        }
    }
    return record;
}

BOOL FLMARALoaderHooked(void) { return gCreateBody != NULL; }

// The export stub shares its code page with code FL's other threads run: rewriting it makes the page writable and not
// executable for a moment, and a thread in it then dies (a bus error in that library). So the stub is patched while
// the library is being loaded, before any thread runs it.
static void loaderImageAdded(const struct mach_header *header, intptr_t slide) {
    Dl_info info;
    if (gCreateBody || !dladdr(header, &info) || !info.dli_fname || !strstr(info.dli_fname, "/libQuickFontCachev2_x64.dylib")) return;
    NSString *error = nil;
    if (!FLMARAHookLoader(&error)) FLMLog(@"ara: FL's VST3 loader not hooked at its load: %@", error);
}

void FLMARAHookLoaderAtLoad(void) { _dyld_register_func_for_add_image(loaderImageAdded); }

BOOL FLMARAHookLoader(NSString **error) {
    if (gCreateBody) return YES;
    const char *image = NULL;
    for (uint32_t i = 0; i < _dyld_image_count() && !image; i++) {
        const char *name = _dyld_get_image_name(i);
        if (name && strstr(name, "/libQuickFontCachev2_x64.dylib")) image = name;
    }
    void *handle = image ? dlopen(image, RTLD_LAZY | RTLD_NOLOAD) : NULL;
    uint32_t *stub = handle ? dlsym(handle, "CreateVST3Instance") : NULL;
    if (handle) dlclose(handle);
    if (!stub) {
        if (error) *error = @"FL's VST3 loader (libQuickFontCachev2_x64.dylib, CreateVST3Instance) isn't loaded";
        return NO;
    }
    // FL's export stub: "b <body>" and 12 zero bytes; anything else is a build the mod doesn't know.
    if ((stub[0] & 0xFC000000u) != 0x14000000u || stub[1] || stub[2] || stub[3]) {
        if (error) *error = [NSString stringWithFormat:@"CreateVST3Instance isn't the expected export stub (%08x %08x)", stub[0], stub[1]];
        return NO;
    }
    int32_t words = (int32_t)(stub[0] << 6) >> 6;  // the branch's signed 26-bit word offset
    gCreateBody = (CreateFn)((uint8_t *)stub + (int64_t)words * 4);  // before the patch: a call right after it needs the body
    if (!FLMPatchJump(stub, (const void *)hookedCreateVST3Instance)) {
        gCreateBody = NULL;
        if (error) *error = @"CreateVST3Instance: code page not writable";
        return NO;
    }
    FLMLog(@"ara: CreateVST3Instance hooked (export %p, body %p)", stub, gCreateBody);
    return YES;
}

#pragma mark - mixer slot → VST3 component or AudioUnit

static NSString *className(const void *object) {
    if (!object) return nil;
    const uint8_t *vmt = *(const uint8_t *const *)object;
    const uint8_t *name = vmt ? *(const uint8_t *const *)(vmt + 24) : NULL;  // FPC VMT: PShortString class name
    if (!name || name[0] == 0 || name[0] > 63) return nil;
    return [[NSString alloc] initWithBytes:name + 1 length:name[0] encoding:NSASCIIStringEncoding];
}

// A C++ object's class by its RTTI when its vtable lies in the image whose path ends with `image`: vptr[-1] is the
// typeinfo, its +8 the name (Itanium ABI; the top bit marks a name that isn't unique), in the same image; else nil.
static NSString *cppClassName(const void *object, const char *image) {
    Dl_info info, nameInfo;
    void *const *vptr = object ? *(void *const *const *)object : NULL;
    size_t length = 0, suffix = strlen(image);
    if (!vptr || !dladdr(vptr, &info) || !info.dli_fname || (length = strlen(info.dli_fname)) < suffix ||
        strcmp(info.dli_fname + length - suffix, image))
        return nil;
    const uint8_t *typeinfo = vptr[-1];
    const char *name = typeinfo ? (const char *)((uintptr_t) * (const char *const *)(typeinfo + 8) & ~(1ull << 63)) : NULL;
    if (!name || !dladdr(name, &nameInfo) || nameInfo.dli_fbase != info.dli_fbase) return nil;
    return @(name);
}

static int lastInsert(void) {
    int32_t *count = FLMAnchor(@"mixer_track_count");
    return count ? *count - 2 : -1;
}

// FL code (the holder's getter) runs only on a holder of the expected class.
BOOL FLMARASlotAt(int mixer, int slot, FLMARASlot *out, NSString **why) {
    uint8_t *tracks = FLMAnchor(@"mixer_tracks");
    NSDictionary<NSString *, NSNumber *> *f = FLMAnchorFields(@[@"mixer_track_stride", @"mixer_track_slots", @"ara_slot_holder",
                                                                @"ara_holder_intf", @"ara_intf_get_plug", @"ara_wrapper_hosted",
                                                                @"ara_vst3_component", @"ara_generic_plugin", @"ara_au_unit"]);
    NSString *reason = nil;
    memset(out, 0, sizeof *out);
    if (!tracks || !f) reason = @"anchors missing";
    else if (mixer < 0 || mixer > lastInsert() || slot < 0 || slot > 9) reason = @"no such mixer track or slot";
    if (!reason) {
        out->rack = *(uint8_t **)(tracks + mixer * f[@"mixer_track_stride"].integerValue + f[@"mixer_track_slots"].integerValue + slot * 8);
        NSString *c = className(out->rack);
        uint8_t *holder = [c isEqual:@"TPluginRack"] ? *(uint8_t **)(out->rack + f[@"ara_slot_holder"].integerValue) : NULL;
        if (![c isEqual:@"TPluginRack"]) reason = [NSString stringWithFormat:@"the slot object is a %@", c];
        else if (!holder) reason = @"the slot holds no plug-in";
        else if (![(c = className(holder)) isEqual:@"TFruityPlugGuard"]) reason = [NSString stringWithFormat:@"the slot's holder is a %@", c];
        else {
            void *intf = holder + f[@"ara_holder_intf"].integerValue;
            void *(*getPlug)(void *) = (*(void ***)intf)[f[@"ara_intf_get_plug"].integerValue / 8];
            out->plug = getPlug(intf);
            c = className(out->plug);
            if (![c isEqual:@"TEffectWrapper"]) reason = [NSString stringWithFormat:@"the slot's plug-in is a %@", c];
            else {
                out->hosted = *(uint8_t **)(out->plug + f[@"ara_wrapper_hosted"].integerValue);
                c = className(out->hosted);
                if ([c isEqual:@"TBridgedPlugin"]) reason = @"the plug-in runs bridged, outside FL's process";
                else if ([c isEqual:@"TGenericPlugin"]) {  // an Audio Unit, through auwrapper's C++ plug-in object
                    out->format = FLMARAFormatAU;
                    uint8_t *plugin = *(uint8_t **)(out->hosted + f[@"ara_generic_plugin"].integerValue);
                    NSString *cpp = cppClassName(plugin, "/auwrapper_x64.dylib");
                    if ([cpp isEqual:@"13MyAudioPlugin"]) {
                        if (!(out->component = *(void **)(plugin + f[@"ara_au_unit"].integerValue))) reason = @"the Audio Unit isn't open";
                    } else
                        reason = [cpp isEqual:@"33IAudioPluginToIAudioPluginAdapter"] ? @"the Audio Unit was opened the asynchronous way: no ARA"
                                 : [NSString stringWithFormat:@"the wrapper hosts a %@", cpp ?: @"plug-in of another format"];
                } else if (![c isEqual:@"TVST3Plugin"]) reason = [NSString stringWithFormat:@"the wrapper hosts a %@", c];
                else if (!(out->component = *(void **)(out->hosted + f[@"ara_vst3_component"].integerValue))) reason = @"the VST3 plug-in has no component";
            }
        }
    }
    if (why) *why = reason;
    return reason == nil;
}

BOOL FLMARAFindComponent(void *component, int *mixer, int *slot) {
    for (int m = 0; m <= lastInsert(); m++)
        for (int s = 0; s < 10; s++) {
            FLMARASlot chain;
            if (FLMARASlotAt(m, s, &chain, NULL) && chain.component == component) {
                *mixer = m;
                *slot = s;
                return YES;
            }
        }
    return NO;
}

BOOL FLMARAFindRack(void *rack, int *mixer, int *slot) {
    uint8_t *tracks = FLMAnchor(@"mixer_tracks");
    NSInteger stride = FLMAnchorField(@"mixer_track_stride"), slots = FLMAnchorField(@"mixer_track_slots");
    for (int m = 0; tracks && stride > 0 && slots >= 0 && m <= lastInsert(); m++)
        for (int k = 0; k < 10; k++)
            if (*(void **)(tracks + m * stride + slots + k * 8) == rack) {
                *mixer = m;
                *slot = k;
                return YES;
            }
    return NO;
}

// A method of an FL class replaced in its method table (data, so no thread can be caught inside the patch): the class
// is checked by its name, FL's own method goes to *original. NO when the name doesn't match or the page isn't writable.
static BOOL patchMethod(void *vmt, NSString *cls, NSInteger slot, void *replacement, void **original) {
    if (!vmt || slot < 0 || ![className(&vmt) isEqual:cls]) return NO;
    void **entry = (void **)((uint8_t *)vmt + slot);
    if (*entry == replacement) return YES;
    mach_vm_address_t page = (mach_vm_address_t)entry & ~(mach_vm_address_t)(vm_page_size - 1);
    vm_region_basic_info_data_64_t info;
    mach_vm_address_t address = page;
    mach_vm_size_t size = 0;
    mach_msg_type_number_t count = VM_REGION_BASIC_INFO_COUNT_64;
    mach_port_t object = MACH_PORT_NULL;
    vm_prot_t keep = VM_PROT_READ;
    if (mach_vm_region(mach_task_self(), &address, &size, VM_REGION_BASIC_INFO_64, (vm_region_info_t)&info, &count, &object) == KERN_SUCCESS)
        keep = info.protection;
    if (keep & VM_PROT_EXECUTE) return NO;  // a method table is data; code is never patched this way
    if (mach_vm_protect(mach_task_self(), page, vm_page_size, FALSE, VM_PROT_READ | VM_PROT_WRITE | VM_PROT_COPY) != KERN_SUCCESS) return NO;
    *original = *entry;
    *entry = replacement;
    mach_vm_protect(mach_task_self(), page, vm_page_size, FALSE, keep);
    return YES;
}

// FL puts a plug-in into a mixer slot through the slot's own load method (TPluginRack's, anchor ara_rack_load_preset:
// the picker, the slot menu, a preset dropped on it, ilmcp, FL's undo and redo of an insert or replace, a delete):
// `loading(mixer, slot)` runs right before, `loaded` right after, for every load that isn't FL re-making a plug-in
// from its own history. A project load makes the slot another way; its plug-in binds by its saved chunk (ara_state.m).
static void (^gRackLoading)(int, int), (^gRackLoaded)(int, int);
static void (*gOrigRackLoad)(void *, int32_t, const void *, int32_t, int32_t, int32_t);
static int gFLUndoingFX;  // inside FL's undo or redo of an effect insert or replace (main thread)

static void rackLoadHook(void *rack, int32_t kind, const void *path, int32_t b, int32_t c, int32_t d) {
    int mixer = -1, slot = -1;
    BOOL insert = !gFLUndoingFX && gRackLoading && FLMARAFindRack(rack, &mixer, &slot);
    if (insert) gRackLoading(mixer, slot);
    gOrigRackLoad(rack, kind, path, b, c, d);
    if (insert) gRackLoaded(mixer, slot);
}

static int32_t (*gOrigUndoFX)(void *, int32_t);
static int32_t undoFXHook(void *event, int32_t redo) {
    gFLUndoingFX++;
    int32_t result = gOrigUndoFX(event, redo);
    gFLUndoingFX--;
    return result;
}

BOOL FLMARAHookRackLoad(void (^loading)(int mixer, int slot), void (^loaded)(int mixer, int slot)) {
    if (gOrigRackLoad) return YES;
    FLMARASlot chain;
    FLMARASlotAt(1, 0, &chain, NULL);
    if (!chain.rack) return NO;
    gRackLoading = loading;
    gRackLoaded = loaded;
    // Both undo events' method tables hold the same apply method: one original serves both.
    void *inserted = FLMAnchor(@"ara_undo_fx_inserted_vmt"), *replaced = FLMAnchor(@"ara_undo_fx_replaced_vmt");
    NSInteger apply = FLMAnchorField(@"ara_undo_fx_apply");
    void *second = NULL;
    if (!patchMethod(inserted, @"TUndoEvent_InsertedFXPlug", apply, (void *)undoFXHook, (void **)&gOrigUndoFX) ||
        !patchMethod(replaced, @"TUndoEvent_ReplacedFXPlug", apply, (void *)undoFXHook, &second) || second != (void *)gOrigUndoFX) {
        FLMLog(@"ara: FL's undo of an effect insert can't be told apart: the mixer slots' load isn't hooked");
        return NO;
    }
    if (!patchMethod(*(void **)chain.rack, @"TPluginRack", FLMAnchorField(@"ara_rack_load_preset"), (void *)rackLoadHook, (void **)&gOrigRackLoad))
        return NO;
    FLMLog(@"ara: the mixer slots' load hooked (TPluginRack method table %p) and FL's undo of effect inserts", *(void **)chain.rack);
    return YES;
}

int FLMARAFirstFreeSlot(int mixer) {
    for (int s = 0; s < 10; s++) {
        FLMARASlot chain;
        NSString *why = nil;
        if (!FLMARASlotAt(mixer, s, &chain, &why) && [why isEqual:@"the slot holds no plug-in"]) return s;
    }
    return -1;
}

static NSDictionary<NSString *, NSNumber *> *hostedFields(void) {
    return FLMAnchorFields(@[@"ara_vst3_lock", @"ara_lock_enter", @"ara_lock_leave", @"ara_vst3_component", @"ara_vst3_processor",
                             @"ara_vst3_processing", @"ara_vst3_active", @"ara_vst3_sample_rate", @"ara_vst3_song_samples"]);
}

void FLMARAWithInactive(uint8_t *hosted, void (^body)(void)) {
    NSDictionary<NSString *, NSNumber *> *f = hostedFields();
    void *lock = *(void **)(hosted + f[@"ara_vst3_lock"].integerValue);
    void (*enter)(void *) = (*(void ***)lock)[f[@"ara_lock_enter"].integerValue / 8];
    void (*leave)(void *) = (*(void ***)lock)[f[@"ara_lock_leave"].integerValue / 8];
    void *component = *(void **)(hosted + f[@"ara_vst3_component"].integerValue);
    void *processor = *(void **)(hosted + f[@"ara_vst3_processor"].integerValue);
    enter(lock);
    BOOL processing = hosted[f[@"ara_vst3_processing"].integerValue] != 0, active = hosted[f[@"ara_vst3_active"].integerValue] != 0;
    if (processing && processor) FLMVst3SetProcessing(processor, NO);
    if (active) FLMVst3SetActive(component, NO);
    body();
    if (active) FLMVst3SetActive(component, YES);
    if (processing && processor) FLMVst3SetProcessing(processor, YES);
    leave(lock);
}

// Rate and song position are TBaseAudioPlugin's (every format); the active and processing bytes TVST3Plugin's only.
NSDictionary *FLMARAHostedState(uint8_t *hosted) {
    NSDictionary<NSString *, NSNumber *> *f = hostedFields();
    NSMutableDictionary *state = [@{@"fl_rate": @(*(int32_t *)(hosted + f[@"ara_vst3_sample_rate"].integerValue)),
                                    @"song_samples": @(*(int32_t *)(hosted + f[@"ara_vst3_song_samples"].integerValue))} mutableCopy];
    if ([className(hosted) isEqual:@"TVST3Plugin"]) {
        state[@"active"] = @(hosted[f[@"ara_vst3_active"].integerValue]);
        state[@"processing"] = @(hosted[f[@"ara_vst3_processing"].integerValue]);
    }
    return state;
}

#pragma mark - a Playlist track's audio clips

static NSString *fpcString(const uint16_t *s) {
    if (!s) return @"";
    int64_t n = *(const int64_t *)((const uint8_t *)s - 8);
    return n > 0 && n < 4096 ? [NSString stringWithCharacters:s length:(NSUInteger)n] : @"";
}

// Calls `each` for every audio clip (a channel clip whose channel is CT_AudioClip) on Playlist track `track` of the
// current arrangement. NO when the anchors are missing or the clip list isn't what they say.
static BOOL eachAudioClip(int track, void (^each)(uint8_t *clip, uint32_t index, uint8_t *channel, int channelIndex)) {
    void *(*arrangement)(void) = FLMAnchor(@"playlist_current_arrangement");
    void **channels = FLMAnchor(@"channels_object");
    void *(*channelAt)(void *, int) = FLMAnchor(@"channel_at");
    NSDictionary<NSString *, NSNumber *> *f = FLMAnchorFields(@[@"arr_clips", @"list_data", @"list_item_size", @"list_count", @"clip_source",
                                                                @"clip_track_reversed", @"channel_type"]);
    if (!arrangement || !channels || !*channels || !channelAt || !f) return NO;
    uint8_t *list = *(uint8_t **)((uint8_t *)arrangement() + f[@"arr_clips"].integerValue);
    uint8_t *items = list ? *(uint8_t **)(list + f[@"list_data"].integerValue) : NULL;
    uint32_t size = list ? *(uint32_t *)(list + f[@"list_item_size"].integerValue) : 0;
    uint32_t count = list ? *(uint32_t *)(list + f[@"list_count"].integerValue) : 0;
    if (count && (!items || size < 0x58 || size > 4096)) return NO;
    for (uint32_t i = 0; i < count; i++) {
        uint8_t *clip = items + (size_t)i * size;
        if (track && 500 - *(uint16_t *)(clip + f[@"clip_track_reversed"].integerValue) != track) continue;
        uint16_t source = *(uint16_t *)(clip + f[@"clip_source"].integerValue);
        if (source >= 0x5000) continue;  // a pattern clip
        uint8_t *channel = channelAt(*channels, source);
        if (channel && *(int32_t *)(channel + f[@"channel_type"].integerValue) == 4) each(clip, i, channel, source);  // CT_AudioClip
    }
    return YES;
}

typedef struct {
    int channels, format, bps;
    double rate;
    int64_t frames;
} SampleFormat;

// The sample's format from FL's TWAVSample, checked.
static BOOL sampleFormat(uint8_t *sample, SampleFormat *out, NSString **why) {
    NSDictionary<NSString *, NSNumber *> *f = FLMAnchorFields(@[@"ara_sample_channels", @"ara_sample_format", @"ara_sample_frame_shift",
                                                                @"ara_sample_rate", @"ara_sample_frames"]);
    const uint8_t *bytesOf = FLMAnchor(@"ara_sample_format_bytes");
    if (!f || !bytesOf) return (*why = @"sample anchors missing"), NO;
    out->channels = sample[f[@"ara_sample_channels"].integerValue];
    out->format = sample[f[@"ara_sample_format"].integerValue];
    int32_t shift = *(int32_t *)(sample + f[@"ara_sample_frame_shift"].integerValue);
    out->rate = *(double *)(sample + f[@"ara_sample_rate"].integerValue);
    out->frames = *(int64_t *)(sample + f[@"ara_sample_frames"].integerValue);
    out->bps = out->format < 6 ? bytesOf[out->format] : 0;
    if (out->channels < 1 || out->channels > 8 || !out->bps || shift < 0 || shift > 6 || (1 << shift) != out->channels * out->bps ||
        out->frames < 1 || out->frames > (int64_t)1 << 31 || out->rate < 1000 || out->rate > 400000) {
        *why = [NSString stringWithFormat:@"unexpected sample (channels %d, format %d, frame shift %d, rate %g, frames %lld)",
                                          out->channels, out->format, shift, out->rate, out->frames];
        return NO;
    }
    return YES;
}

// A source for FL's sample, reading its frames in place.
static FLMARASourceSpec *sampleSource(uint8_t *sample, int channelIndex, NSString **why) {
    SampleFormat sf;
    if (!sampleFormat(sample, &sf, why)) return nil;
    NSString *file = fpcString(*(const uint16_t **)(sample + FLMAnchorField(@"ara_sample_file")));
    FLMARASourceSpec *spec = [FLMARASourceSpec new];
    spec.key = [NSString stringWithFormat:@"src:%@|%lld|%g|%d", file, sf.frames, sf.rate, sf.channels];
    spec.name = file.length ? file.lastPathComponent : @"sample";
    spec.rate = sf.rate;
    spec.channels = sf.channels;
    spec.frames = sf.frames;
    spec.origin = sample;
    spec.originIndex = channelIndex;
    spec.read = FLMARASampleRead;  // FL's own frames, in place (ara_sample.m)
    spec.readContext = FLMARASampleServe(sample);
    return spec;
}

// FL frees or replaces a sample's frames only through its FreeData (TWAVSample's Destroy calls it too): reads of a
// sample a source reads end first, later reads give silence, and `freed` runs on the main thread to give the sources
// FL's new frames. The layout comes from the anchors.
static void (*gOrigFreeData)(void *, int32_t);
static void (^gSamplesFreed)(void);
static void freeDataHook(void *sample, int32_t keepLength) {
    if (FLMARASampleFreeing(sample) && gSamplesFreed) dispatch_async(dispatch_get_main_queue(), gSamplesFreed);
    gOrigFreeData(sample, keepLength);
}

BOOL FLMARAWatchSamples(void (^freed)(void)) {
    NSDictionary<NSString *, NSNumber *> *f = FLMAnchorFields(@[@"ara_sample_channels", @"ara_sample_format", @"ara_sample_frames"]);
    FLMARASampleLayout layout = {FLMAnchor(@"ara_sample_range_init"), FLMAnchor(@"ara_sample_range_ptr"), FLMAnchor(@"ara_sample_range_done"),
                                 FLMAnchor(@"ara_sample_format_bytes")};
    if (!f || !layout.init || !layout.pointer || !layout.done || !layout.formatBytes) return NO;
    layout.channels = f[@"ara_sample_channels"].integerValue;
    layout.format = f[@"ara_sample_format"].integerValue;
    layout.frames = f[@"ara_sample_frames"].integerValue;
    FLMARASampleSetLayout(&layout);
    gSamplesFreed = freed;
    return gOrigFreeData || FLMInlineHookAnchor(@"ara_sample_free_data", (void *)freeDataHook, (void **)&gOrigFreeData);
}

BOOL FLMARATrackMuted(int track) {
    void *(*arrangement)(void) = FLMAnchor(@"playlist_current_arrangement");
    NSDictionary<NSString *, NSNumber *> *f = FLMAnchorFields(@[@"track_record_base", @"playlist_track_stride", @"track_enabled"]);
    if (!arrangement || !f || track < 1 || track > 500) return NO;
    uint8_t *rec = (uint8_t *)arrangement() + f[@"track_record_base"].integerValue + track * f[@"playlist_track_stride"].integerValue;
    return rec[f[@"track_enabled"].integerValue] == 0;
}

// Dev: FLMODS_ARA_KEEP_ALL=1 keeps every clip with ARA, also those FL pitches, stretches or overlaps.
static BOOL keepAll(void) {
    const char *v = getenv("FLMODS_ARA_KEEP_ALL");
    return v && !strcmp(v, "1");
}

double FLMARAStretchRatio(int channelIndex) {
    void **channels = FLMAnchor(@"channels_object");
    void *(*channelAt)(void *, int) = FLMAnchor(@"channel_at");
    NSDictionary<NSString *, NSNumber *> *f = FLMAnchorFields(@[@"ara_channel_sample", @"ara_channel_stretch_time", @"ara_sample_rate",
                                                                @"ara_sample_frames"]);
    uint8_t *channel = channels && *channels && channelAt && f ? channelAt(*channels, channelIndex) : NULL;
    uint8_t *sample = channel ? *(uint8_t **)(channel + f[@"ara_channel_sample"].integerValue) : NULL;
    if (!sample) return 1;
    double time = *(float *)(channel + f[@"ara_channel_stretch_time"].integerValue);
    double rate = *(double *)(sample + f[@"ara_sample_rate"].integerValue);
    double natural = rate > 0 ? *(int64_t *)(sample + f[@"ara_sample_frames"].integerValue) / rate * FLMARATempo() / 60.0 * 192.0 : 0;
    return time > 0 && natural > 0 && fabs(time / natural - 1) > 1e-4 ? time / natural : 1;
}

NSString *FLMARAChannelProcessing(int channelIndex) {
    if (keepAll()) return nil;
    void **channels = FLMAnchor(@"channels_object");
    void *(*channelAt)(void *, int) = FLMAnchor(@"channel_at");
    int32_t *ppq = FLMAnchor(@"ppq");
    NSDictionary<NSString *, NSNumber *> *f = FLMAnchorFields(@[@"ara_channel_sample", @"ara_channel_stretch_time", @"ara_channel_stretch_pitch",
                                                                @"ara_sample_rate", @"ara_sample_frames"]);
    uint8_t *channel = channels && *channels && channelAt && f ? channelAt(*channels, channelIndex) : NULL;
    uint8_t *sample = channel ? *(uint8_t **)(channel + f[@"ara_channel_sample"].integerValue) : NULL;
    if (!sample || !ppq) return @"FL's channel can't be read";
    int32_t cents = *(int32_t *)(channel + f[@"ara_channel_stretch_pitch"].integerValue);
    if (cents) return [NSString stringWithFormat:@"pitch %+d cents", cents];
    // A file at another rate than FL's: kept (declared at its own rate: FL keeps the sample at the file's rate and
    // resamples when it plays) unless a bound plug-in is known not to convert rates (the ARA SDK's test plug-in renders
    // nothing then), when FL keeps it.
    double fileRate = *(double *)(sample + f[@"ara_sample_rate"].integerValue);
    if (!FLMARARatesConverted() && fabs(fileRate - FLMARAPlaybackRate()) > 0.5)
        return [NSString stringWithFormat:@"%.1f kHz file in a %.1f kHz project", fileRate / 1000, FLMARAPlaybackRate() / 1000];
    int fileChannels = sample[FLMAnchorField(@"ara_sample_channels")];
    if (fileChannels < 1 || fileChannels > 2) return [NSString stringWithFormat:@"%d-channel file", fileChannels];
    double time = *(float *)(channel + f[@"ara_channel_stretch_time"].integerValue);
    double rate = *(double *)(sample + f[@"ara_sample_rate"].integerValue);
    int64_t frames = *(int64_t *)(sample + f[@"ara_sample_frames"].integerValue);
    double natural = rate > 0 ? frames / rate * FLMARATempo() / 60.0 * 192.0 : 0;  // its own length at the project tempo
    // A set length stretches the sample to it. The null test: 126 against 125.6 (0.3 %) plays stretched, 31560 against
    // 31559.6 (13 ppm) plays exactly as the source; anything past 0.01 % counts as a stretch FL plays and ARA doesn't.
    if (time > 0 && natural > 0 && fabs(time / natural - 1) > 1e-4 && !(FLMARATransformations() & kARAPlaybackTransformationTimestretch))
        return [NSString stringWithFormat:@"stretched to %.2f%%", time / natural * 100];
    return nil;
}

static BOOL pluginFades(void) {
    uint32_t both = kARAPlaybackTransformationContentBasedFadeAtHead | kARAPlaybackTransformationContentBasedFadeAtTail;
    return (FLMARATransformations() & both) == both;
}

NSSet<NSNumber *> *FLMARAOverlapChannels(int track) {
    if (keepAll() || pluginFades()) return [NSSet set];  // with the plug-in's fades, overlaps are modelled (FLMARATrimOverlaps)
    NSDictionary<NSString *, NSNumber *> *f = FLMAnchorFields(@[@"clip_position", @"clip_length"]);
    NSMutableArray<NSArray<NSNumber *> *> *spans = [NSMutableArray array];
    NSMutableSet<NSNumber *> *overlapping = [NSMutableSet set];
    if (f) eachAudioClip(track, ^(uint8_t *clip, uint32_t index, uint8_t *channel, int channelIndex) {
        uint32_t from = *(uint32_t *)(clip + f[@"clip_position"].integerValue), to = from + *(uint32_t *)(clip + f[@"clip_length"].integerValue);
        for (NSArray<NSNumber *> *o in spans)
            if (from < o[1].unsignedIntValue && o[0].unsignedIntValue < to) {
                [overlapping addObject:o[2]];
                [overlapping addObject:@(channelIndex)];
            }
        [spans addObject:@[@(from), @(to), @(channelIndex)]];
    });
    return overlapping;  // O(n²) over one track's clips: fine for hundreds
}

// Track `track`'s audio clips that play through mixer track `strip` (-1: all of them) as regions.
static NSArray<FLMARARegionSpec *> *trackRegions(int track, int strip, int shiftBars, NSString **why) {
    double (*ticksToMs)(double, int32_t) = FLMAnchor(@"ara_ticks_to_ms");
    double (*offsetToFrames)(double, void *) = FLMAnchor(@"ara_clip_offset_to_frames");
    uint8_t (*hasStartOffset)(void *) = FLMAnchor(@"ara_clip_has_start_offset");
    int32_t *ppq = FLMAnchor(@"ppq");
    NSDictionary<NSString *, NSNumber *> *f = FLMAnchorFields(@[@"clip_position", @"clip_length", @"ara_clip_start_offset",
                                                                @"ara_clip_pool_key", @"ara_channel_sample"]);
    if (!ticksToMs || !offsetToFrames || !hasStartOffset || !ppq || !f) return (*why = @"Playlist anchors missing"), nil;
    double shiftTicks = shiftBars * 4.0 * *ppq;
    NSMutableDictionary<NSValue *, FLMARASourceSpec *> *sources = [NSMutableDictionary dictionary];
    NSMutableArray<FLMARARegionSpec *> *regions = [NSMutableArray array];
    __block NSString *error = nil;
    NSSet<NSNumber *> *overlapping = FLMARAOverlapChannels(track);
    BOOL ok = eachAudioClip(track, ^(uint8_t *clip, uint32_t index, uint8_t *channel, int channelIndex) {
        if (strip >= 0 && FLMClipStrip(track, channelIndex) != strip) return;  // it plays through another mixer track
        if ([overlapping containsObject:@(channelIndex)]) return;  // FL plays one of overlapping clips: left to FL
        uint8_t *sample = *(uint8_t **)(channel + f[@"ara_channel_sample"].integerValue);
        if (!sample || error || FLMARAChannelProcessing(channelIndex)) return;  // FL's pitch or stretch: FL plays it itself
        if (*(uint32_t *)(clip + f[@"ara_clip_pool_key"].integerValue))
            FLMLog(@"ara: clip %u plays a per-clip pool sample: the channel's own is used", index);
        NSValue *key = [NSValue valueWithPointer:sample];
        FLMARASourceSpec *spec = sources[key];
        if (!spec) {
            NSString *e = nil;
            if (!(spec = sampleSource(sample, channelIndex, &e))) {
                error = e;
                return;
            }
            sources[key] = spec;
        }
        double position = *(uint32_t *)(clip + f[@"clip_position"].integerValue), length = *(uint32_t *)(clip + f[@"clip_length"].integerValue);
        // Whole samples, as FL plays them (null test: FL starts a clip on the first whole sample at or after its exact
        // start and reads the source from the whole frame below its offset; the plug-in rounds times to the nearest).
        double pr = FLMARAPlaybackRate();
        double start = ceil(ticksToMs(position + shiftTicks, 1) / 1000.0 * pr - 1e-6) / pr;
        if (start <= 0) start = 0.0;  // never a negative zero or a tiny negative start from the rounding
        double end = ceil(ticksToMs(position + shiftTicks + length, 1) / 1000.0 * pr - 1e-6) / pr;
        double offset = hasStartOffset(clip) ? floor(offsetToFrames(*(float *)(clip + f[@"ara_clip_start_offset"].integerValue), sample) + 1e-6) / spec.rate : 0;
        FLMARARegionSpec *region = [FLMARARegionSpec new];
        region.source = spec;
        NSInteger idField = FLMAnchorField(@"clip_id");
        region.clipID = idField >= 0 ? *(uint32_t *)(clip + idField) : 0;
        region.track = track;
        NSString *channelName = fpcString(*(const uint16_t **)(channel + FLMAnchorField(@"ara_channel_name")));
        region.name = channelName.length ? channelName : spec.name;  // as FL labels the clip: its channel's name and colour
        region.color = *(uint32_t *)(channel + FLMAnchorField(@"ara_channel_color")) & 0xffffff;
        region.start = start;
        region.duration = end - start;
        region.sourceStart = offset;
        double ratio = FLMARATransformations() & kARAPlaybackTransformationTimestretch ? FLMARAStretchRatio(channelIndex) : 1;
        if (ratio != 1) {  // FL stretches it: the plug-in does, from the same source range (only one that declares it)
            region.contentDuration = region.duration / ratio;
            region.flags |= kARAPlaybackTransformationTimestretch;
        }
        [regions addObject:region];
    });
    if (!ok) return (*why = @"the clip list isn't what the anchors say"), nil;
    if (pluginFades()) FLMARATrimOverlaps(regions);
    // A muted track keeps its regions, moved far past the song: muting and unmuting are edits in place, heard at once
    // also while FL plays (regions added or removed would wait for FL to stop).
    if (FLMARATrackMuted(track))
        for (FLMARARegionSpec *r in regions) r.start += FLMARAFarOffset;
    if (error) return (*why = error), nil;
    static NSMutableDictionary<NSNumber *, NSString *> *said;  // per track: a line is logged when it says something new
    NSString *line = [NSString stringWithFormat:@"ara: track %d: %lu audio clips from %lu samples, the first at %.3f s", track,
                                                (unsigned long)regions.count, (unsigned long)sources.count, regions.firstObject.start];
    if (!said) said = [NSMutableDictionary dictionary];
    if (![said[@(track)] isEqual:line]) FLMLogDebug(@"%@", line);
    said[@(track)] = line;
    return regions;
}

NSArray<FLMARARegionSpec *> *FLMARATrackRegions(int track, int shiftBars, NSString **why) { return trackRegions(track, -1, shiftBars, why); }

// [track, channel] of every audio clip of the current arrangement.
static NSArray<NSArray<NSNumber *> *> *clipPairs(void) {
    NSInteger reversed = FLMAnchorField(@"clip_track_reversed");
    NSMutableArray *pairs = [NSMutableArray array];
    if (reversed >= 0) eachAudioClip(0, ^(uint8_t *clip, uint32_t index, uint8_t *channel, int channelIndex) {
        [pairs addObject:@[@(500 - *(uint16_t *)(clip + reversed)), @(channelIndex)]];
    });
    return pairs;
}

NSIndexSet *FLMARAStripTracks(int strip) {
    return FLMARATracksOfStrip(clipPairs(), strip, ^int(int track, int channel) { return FLMClipStrip(track, channel); });
}

NSArray<FLMARARegionSpec *> *FLMARAStripRegions(int strip, NSString **why) {
    NSMutableArray<FLMARARegionSpec *> *all = [NSMutableArray array];
    NSIndexSet *tracks = FLMARAStripTracks(strip);
    for (NSUInteger t = tracks.firstIndex; t != NSNotFound; t = [tracks indexGreaterThanIndex:t]) {
        NSArray<FLMARARegionSpec *> *regions = trackRegions((int)t, strip, 0, why);
        if (!regions) return nil;
        [all addObjectsFromArray:regions];
    }
    return all;
}

NSDictionary<NSNumber *, NSNumber *> *FLMARAClipTracks(void) {
    NSInteger idField = FLMAnchorField(@"clip_id"), reversed = FLMAnchorField(@"clip_track_reversed");
    NSMutableDictionary *ids = [NSMutableDictionary dictionary];
    if (idField >= 0 && reversed >= 0) eachAudioClip(0, ^(uint8_t *clip, uint32_t index, uint8_t *channel, int channelIndex) {
        ids[@(*(uint32_t *)(clip + idField))] = @(500 - *(uint16_t *)(clip + reversed));
    });
    return ids;
}

NSArray<NSString *> *FLMARAClipBytes(int track) {
    NSMutableArray *out = [NSMutableArray array];
    NSInteger size = 0x58;
    eachAudioClip(track, ^(uint8_t *clip, uint32_t index, uint8_t *channel, int channelIndex) {
        NSMutableString *hex = [NSMutableString stringWithFormat:@"%u ch%d ", index, channelIndex];
        for (NSInteger k = 0; k < size; k++) [hex appendFormat:@"%02x", clip[k]];
        [out addObject:hex];
    });
    return out;
}

NSString *FLMARAStripSignature(int strip) {
    NSDictionary<NSString *, NSNumber *> *f = FLMAnchorFields(@[@"clip_position", @"clip_length", @"ara_clip_start_offset", @"ara_clip_end_offset",
                                                                @"ara_channel_sample", @"clip_track_reversed"]);
    if (!f) return @"";
    NSMutableString *s = [NSMutableString stringWithFormat:@"%.3f;%.0f;%x;%d;", FLMARATempo(), FLMARAPlaybackRate(), FLMARATransformations(),
                                                           FLMARARatesConverted()];
    eachAudioClip(0, ^(uint8_t *clip, uint32_t index, uint8_t *channel, int channelIndex) {
        int track = 500 - *(uint16_t *)(clip + f[@"clip_track_reversed"].integerValue);
        if (FLMClipStrip(track, channelIndex) != strip) return;
        [s appendFormat:@"%d,%d,%@,%x,", track, FLMARATrackMuted(track), fpcString(*(const uint16_t **)(channel + FLMAnchorField(@"ara_channel_name"))),
                        *(uint32_t *)(channel + FLMAnchorField(@"ara_channel_color"))];
        [s appendFormat:@"%u,%u,%g,%g,%d,%p;", *(uint32_t *)(clip + f[@"clip_position"].integerValue),
                        *(uint32_t *)(clip + f[@"clip_length"].integerValue), *(float *)(clip + f[@"ara_clip_start_offset"].integerValue),
                        *(float *)(clip + f[@"ara_clip_end_offset"].integerValue), channelIndex,
                        *(void **)(channel + f[@"ara_channel_sample"].integerValue)];
    });
    return s;
}

int FLMARATrackStrip(int track, NSString **why) {
    NSInteger target = FLMAnchorField(@"channel_target_mixer");
    NSMutableOrderedSet<NSNumber *> *strips = [NSMutableOrderedSet orderedSet];
    BOOL ok = target >= 0 && eachAudioClip(track, ^(uint8_t *clip, uint32_t index, uint8_t *channel, int channelIndex) {
        [strips addObject:@(*(int32_t *)(channel + target))];
    });
    NSString *reason = nil;
    if (!ok) reason = @"FL's Playlist can't be read";
    else if (!strips.count) reason = [NSString stringWithFormat:@"track %d has no audio clips", track];
    else if (strips.count > 1)
        reason = [NSString stringWithFormat:@"track %d's audio clips play through several mixer tracks (%@)", track,
                                            [strips.array componentsJoinedByString:@", "]];
    if (why) *why = reason;
    return reason ? -1 : strips.firstObject.intValue;
}

NSDictionary<NSNumber *, NSSet<NSNumber *> *> *FLMARAChannelTracks(void) {
    NSInteger reversed = FLMAnchorField(@"clip_track_reversed");
    NSMutableDictionary<NSNumber *, NSMutableSet<NSNumber *> *> *tracks = [NSMutableDictionary dictionary];
    if (reversed >= 0) eachAudioClip(0, ^(uint8_t *clip, uint32_t index, uint8_t *channel, int channelIndex) {
        NSNumber *c = @(channelIndex);
        if (!tracks[c]) tracks[c] = [NSMutableSet set];
        [tracks[c] addObject:@(500 - *(uint16_t *)(clip + reversed))];
    });
    return tracks;
}

int FLMARAFreeStrip(void) {
    void **channels = FLMAnchor(@"channels_object");
    void *(*channelAt)(void *, int) = FLMAnchor(@"channel_at");
    NSInteger target = FLMAnchorField(@"channel_target_mixer"), countField = FLMAnchorField(@"channels_count");
    if (!channels || !*channels || !channelAt || target < 0 || countField < 0) return -1;
    NSMutableIndexSet *used = [NSMutableIndexSet indexSet];
    int count = *(int *)((uint8_t *)*channels + countField);
    for (int c = 0; c < count && c < 4096; c++) {
        uint8_t *channel = channelAt(*channels, c);
        if (channel) [used addIndex:(NSUInteger)MAX(0, *(int32_t *)(channel + target))];
    }
    for (int m = 1; m <= lastInsert(); m++) {
        if ([used containsIndex:(NSUInteger)m]) continue;
        BOOL empty = YES;
        for (int s = 0; s < 10 && empty; s++) {
            FLMARASlot chain;
            NSString *why = nil;
            empty = !FLMARASlotAt(m, s, &chain, &why) && [why isEqual:@"the slot holds no plug-in"];
        }
        if (empty) return m;
    }
    return -1;
}

static BOOL gRatesConverted = YES;  // every bound plug-in converts source rates itself (the session sets it)
BOOL FLMARARatesConverted(void) { return gRatesConverted; }
void FLMARASetRatesConverted(BOOL converted) { gRatesConverted = converted; }

static uint32_t gTransformations;  // what every bound plug-in declares and the settings allow (the session sets it)
uint32_t FLMARATransformations(void) { return gTransformations; }
void FLMARASetTransformations(uint32_t flags) { gTransformations = flags; }

static double gPlaybackRate = 44100;
double FLMARAPlaybackRate(void) { return gPlaybackRate; }
void FLMARASetPlaybackRate(double rate) { if (rate >= 8000 && rate <= 384000) gPlaybackRate = rate; }

double FLMARATempo(void) {
    int32_t *milli = FLMAnchor(@"ara_tempo_milli_bpm");
    return milli && *milli > 0 ? *milli / 1000.0 : 120.0;
}

double FLMARATrackEndTicks(int track) {
    NSDictionary<NSString *, NSNumber *> *f = FLMAnchorFields(@[@"clip_position", @"clip_length"]);
    __block double end = 0;
    if (f) eachAudioClip(track, ^(uint8_t *clip, uint32_t index, uint8_t *channel, int channelIndex) {
        end = MAX(end, (double)*(uint32_t *)(clip + f[@"clip_position"].integerValue) + *(uint32_t *)(clip + f[@"clip_length"].integerValue));
    });
    return end;
}

// FL tells VST3 plug-ins its time signature as steps per bar and steps per beat (4 steps per beat: quarter-note beats).
BOOL FLMARABarSignature(uint8_t *hosted, int *beats, int *unit) {
    NSDictionary<NSString *, NSNumber *> *f = FLMAnchorFields(@[@"ara_vst3_bar_steps", @"ara_vst3_beat_steps"]);
    if (!f || !hosted) return NO;
    int32_t barSteps = *(int32_t *)(hosted + f[@"ara_vst3_bar_steps"].integerValue);
    int32_t beatSteps = *(int32_t *)(hosted + f[@"ara_vst3_beat_steps"].integerValue);
    int u = beatSteps == 1 ? 16 : beatSteps == 2 ? 8 : beatSteps == 4 ? 4 : beatSteps == 8 ? 2 : 0;
    if (!u || barSteps < beatSteps || barSteps % beatSteps || barSteps / beatSteps > 32) return NO;
    *beats = barSteps / beatSteps;
    *unit = u;
    return YES;
}

#pragma mark - small things

void FLMARATell(NSString *text) {
    FLMHint([@"ARA2 Support: " stringByAppendingString:text]);
    FLMBubble(text);
}

BOOL FLMARAFLBusy(void) {
    return NSApp.modalWindow != nil || ![NSRunLoop.currentRunLoop.currentMode isEqual:NSDefaultRunLoopMode];
}

NSString *FLMARAProjectName(void) {
    for (NSWindow *w in NSApp.windows) {
        NSRange r = [w.title rangeOfString:@" - FL Studio"];
        if (r.location != NSNotFound && r.location > 0)
            return [[w.title substringToIndex:r.location] stringByReplacingOccurrencesOfString:@"/" withString:@"-"];
    }
    return @"untitled";
}
