// The Audio Unit format (ara_au.h): FL's AU host rebound by symbol name, an ARA AU bound as FL opens it, FL's render,
// Initialize, MIDI and dispose calls hooked, and FL's host callbacks forwarded for a relocate.
#import "ara_au.h"
#import "ara_plug.h"
#import "log.h"
#import "ARA_API/ARAAudioUnit.h"

#import <AudioToolbox/AudioToolbox.h>
#import <dlfcn.h>
#import <mach-o/dyld.h>
#import <mach-o/loader.h>
#import <mach-o/nlist.h>
#import <mach/mach.h>
#import <mach/mach_vm.h>
#import <pthread.h>
#import <stdatomic.h>

#pragma clang diagnostic ignored "-Wdeprecated-declarations"  // AUGraph: FL's AU host opens every unit through one

// Per gate (ara_plug.h): the unit, the graph FL opened it in (its dispose), whether FL wants it initialized, its output
// rate, FL's host callbacks (the mod's forwarders stand in front of them) and the song shift of a relocate render.
typedef struct {
    AudioUnit unit;
    AUGraph graph;
    _Atomic uint8_t initialized;
    double rate;
    HostCallbackInfo host;  // FL's own
    double shift;           // samples added to the song position FL reports, during the relocate render only (render thread)
} AUGate;
static AUGate gAU[kFLMARAGates];
static AUGraph gBindingGraph;  // the graph of the unit being bound (main thread)
static const struct mach_header *gHooked;

BOOL FLMARAAUHooked(void) { return gHooked != NULL; }

#pragma mark - the AU's ARA calls, as the ARA SDK's AudioUnitLoader.m makes them

static const ARAFactory *auFactory(void *plug) {
    UInt32 size = sizeof(ARAAudioUnitFactory);
    Boolean writable = FALSE;
    if (AudioUnitGetPropertyInfo(plug, kAudioUnitProperty_ARAFactory, kAudioUnitScope_Global, 0, &size, &writable) != noErr ||
        size != sizeof(ARAAudioUnitFactory) || writable)
        return NULL;
    ARAAudioUnitFactory property = {kARAAudioUnitMagic, NULL};
    if (AudioUnitGetProperty(plug, kAudioUnitProperty_ARAFactory, kAudioUnitScope_Global, 0, &property, &size) != noErr ||
        size != sizeof property || property.inOutMagicNumber != kARAAudioUnitMagic)
        return NULL;
    return property.outFactory;
}

static const ARAPlugInExtensionInstance *auBind(void *plug, ARADocumentControllerRef controller) {
    ARAPlugInInstanceRoleFlags roles = kARAPlaybackRendererRole | kARAEditorRendererRole | kARAEditorViewRole;
    ARAAudioUnitPlugInExtensionBinding binding = {kARAAudioUnitMagic, controller, NULL, roles, roles};
    UInt32 size = sizeof binding;
    OSStatus status = AudioUnitGetProperty(plug, kAudioUnitProperty_ARAPlugInExtensionBindingWithRoles, kAudioUnitScope_Global, 0,
                                           &binding, &size);
    if (status != noErr || size != sizeof binding || binding.inOutMagicNumber != kARAAudioUnitMagic ||
        binding.inDocumentControllerRef != controller || !binding.outPlugInExtension) {
        FLMLog(@"ara: the Audio Unit %p refused the binding (status %d)", plug, (int)status);
        return NULL;
    }
    FLMARARendererBound(plug, binding.outPlugInExtension);
    return binding.outPlugInExtension;
}

static BOOL auGateInstall(void *plug) {
    int k = FLMARAGateAdd(FLMARAFormatAU, plug, NULL);
    if (k < 0) return NO;
    gAU[k] = (AUGate){.unit = plug, .graph = gBindingGraph};  // bound before FL's first Initialize and its host callbacks
    return YES;
}

// The window: out of render state is "not initialized" for an AU (ARAInterface.h, Playback Renderer Interface).
static void auLeave(void *plug, int k) {
    if (atomic_load(&gAU[k].initialized)) AudioUnitUninitialize(plug);
}

static void auEnter(void *plug, int k) {
    if (!atomic_load(&gAU[k].initialized)) return;
    OSStatus status = AudioUnitInitialize(plug);
    if (status != noErr) FLMLog(@"ara: the Audio Unit %p didn't initialize again (status %d)", plug, (int)status);
}

static NSData *auState(void *plug) {
    CFPropertyListRef list = NULL;
    UInt32 size = sizeof list;
    if (AudioUnitGetProperty(plug, kAudioUnitProperty_ClassInfo, kAudioUnitScope_Global, 0, &list, &size) != noErr || !list) return nil;
    NSData *data = CFBridgingRelease(CFPropertyListCreateData(NULL, list, kCFPropertyListBinaryFormat_v1_0, 0, NULL));
    CFRelease(list);
    return data;
}

static BOOL auSetState(void *plug, NSData *state) {
    CFPropertyListRef list = CFPropertyListCreateWithData(NULL, (__bridge CFDataRef)state, kCFPropertyListImmutable, NULL, NULL);
    if (!list) return NO;
    OSStatus status = AudioUnitSetProperty(plug, kAudioUnitProperty_ClassInfo, kAudioUnitScope_Global, 0, &list, sizeof list);
    CFRelease(list);
    return status == noErr;
}

#pragma mark - FL's AU host, rebound

// FL has just opened a unit (its AUGraph, the one call site in auwrapper): with a binding pending, an ARA AU v2 is
// bound now, before FL's first Initialize, its state and its view (ARAAudioUnit.h). The mod's own calls below are its
// own imports, never these hooks.
static OSStatus hookNodeInfo(AUGraph graph, AUNode node, AudioComponentDescription *description, AudioUnit *outUnit) {
    OSStatus status = AUGraphNodeInfo(graph, node, description, outUnit);
    AudioUnit unit = status == noErr && outUnit ? *outUnit : NULL;
    if (!unit || !FLMARAPending() || FLMARAGateOf(unit) >= 0) return status;
    AudioComponentDescription found = {0};
    AudioComponentGetDescription(AudioComponentInstanceGetComponent(unit), &found);
    if (!pthread_main_np()) {
        FLMLog(@"ara: FL opened an Audio Unit off the main thread: not bound");
        return status;
    }
    if (found.componentFlags & kAudioComponentFlag_IsV3AudioUnit) {
        FLMLog(@"ara: an Audio Unit v3 isn't bound (ARA reaches only v2 units through FL's AU host)");
        return status;
    }
    if (!auFactory(unit)) return status;  // not an ARA plug-in: the arming stays for FL's load to end
    void (^binder)(void *, FLMARAFormat) = FLMARATakePending();
    gBindingGraph = graph;
    binder(unit, FLMARAFormatAU);
    gBindingGraph = NULL;
    return status;
}

// FL's host callbacks for a bound unit, forwarded with FL's own user data; during the relocate render the song position
// they report lies `shift` samples further on, and the transport says it jumped.
static OSStatus forwardBeat(void *user, Float64 *beat, Float64 *tempo) {
    AUGate *g = user;
    Float64 bpm = 0;
    OSStatus status = g->host.beatAndTempoProc(g->host.hostUserData, beat, tempo ?: &bpm);
    if (g->shift && beat && g->rate > 0) *beat += g->shift / g->rate * (tempo ? *tempo : bpm) / 60.0;
    return status;
}

static OSStatus forwardMusicalTime(void *user, UInt32 *offset, Float32 *numerator, UInt32 *denominator, Float64 *downbeat) {
    AUGate *g = user;
    return g->host.musicalTimeLocationProc(g->host.hostUserData, offset, numerator, denominator, downbeat);
}

static OSStatus forwardTransport(void *user, Boolean *playing, Boolean *changed, Float64 *sample, Boolean *cycling, Float64 *start,
                                 Float64 *end) {
    AUGate *g = user;
    OSStatus status = g->host.transportStateProc(g->host.hostUserData, playing, changed, sample, cycling, start, end);
    if (g->shift && sample) *sample += g->shift;
    if (g->shift && changed) *changed = true;
    return status;
}

static OSStatus forwardTransport2(void *user, Boolean *playing, Boolean *recording, Boolean *changed, Float64 *sample, Boolean *cycling,
                                  Float64 *start, Float64 *end) {
    AUGate *g = user;
    OSStatus status = g->host.transportStateProc2(g->host.hostUserData, playing, recording, changed, sample, cycling, start, end);
    if (g->shift && sample) *sample += g->shift;
    if (g->shift && changed) *changed = true;
    return status;
}

// FL sets a bound unit's host callbacks (its constructor, after the bind): the mod's forwarders go in front of FL's.
static OSStatus hookSetProperty(AudioUnit unit, AudioUnitPropertyID property, AudioUnitScope scope, AudioUnitElement element,
                                const void *value, UInt32 size) {
    int k = FLMARAGateOf(unit);
    if (k < 0 || property != kAudioUnitProperty_HostCallbacks || !value || size < sizeof(HostCallbackInfo))
        return AudioUnitSetProperty(unit, property, scope, element, value, size);
    AUGate *g = &gAU[k];
    g->host = *(const HostCallbackInfo *)value;
    HostCallbackInfo forward = {g, g->host.beatAndTempoProc ? forwardBeat : NULL, g->host.musicalTimeLocationProc ? forwardMusicalTime : NULL,
                                g->host.transportStateProc ? forwardTransport : NULL, g->host.transportStateProc2 ? forwardTransport2 : NULL};
    return AudioUnitSetProperty(unit, property, scope, element, &forward, sizeof forward);
}

// A region moved in time while FL plays (ara_plug.h): one frame rendered ten seconds further on into scratch, just
// before FL's block, its output thrown away; the unit then plays the moved region at once (offline: 26767 wrong frames
// without it, tests/ara_au.m). Render thread: no locks, no allocation.
static void relocateOnce(AudioUnit unit, AUGate *g, const AudioTimeStamp *stamp, UInt32 bus, UInt32 frames, const AudioBufferList *data) {
    if (!stamp || !data || !frames || data->mNumberBuffers > 8 || g->rate <= 0 || !g->host.transportStateProc) return;
    uint8_t scratch[8 * 64];
    struct { UInt32 count; AudioBuffer buffers[8]; } once = {data->mNumberBuffers};
    for (UInt32 b = 0; b < data->mNumberBuffers; b++) {
        UInt32 perFrame = MIN(data->mBuffers[b].mDataByteSize / frames, (UInt32)64);
        once.buffers[b] = (AudioBuffer){data->mBuffers[b].mNumberChannels, perFrame, scratch + 64 * b};
    }
    AudioTimeStamp earlier = *stamp;
    earlier.mSampleTime -= 1;  // not FL's next stamp: the unit renders its block afresh
    AudioUnitRenderActionFlags flags = 0;
    g->shift = 10.0 * g->rate;
    AudioUnitRender(unit, &flags, &earlier, bus, 1, (AudioBufferList *)&once);
    g->shift = 0;
}

// FL's render of a bound unit asks the gate first: closed, or a renderer without regions, answers with silence (FL's
// process ignores the status and the flags).
static OSStatus hookRender(AudioUnit unit, AudioUnitRenderActionFlags *flags, const AudioTimeStamp *stamp, UInt32 bus, UInt32 frames,
                           AudioBufferList *data) {
    int k = FLMARAGateOf(unit);
    if (k < 0) return AudioUnitRender(unit, flags, stamp, bus, frames, data);
    BOOL relocate = NO;
    if (!FLMARAGateRender(k, &relocate)) {
        for (UInt32 b = 0; data && b < data->mNumberBuffers; b++)
            if (data->mBuffers[b].mData) memset(data->mBuffers[b].mData, 0, data->mBuffers[b].mDataByteSize);
        if (flags) *flags |= kAudioUnitRenderAction_OutputIsSilence;
        return noErr;
    }
    if (relocate) relocateOnce(unit, &gAU[k], stamp, bus, frames, data);
    OSStatus status = AudioUnitRender(unit, flags, stamp, bus, frames, data);
    FLMARAGateRendered(k);
    return status;
}

// FL's own Initialize and Uninitialize (its sample-rate and block-size changes): recorded; passed on unless the mod's
// window is open (its end initializes the unit as FL last asked).
static OSStatus hookInitialize(AudioUnit unit) {
    int k = FLMARAGateOf(unit);
    if (k >= 0) {
        atomic_store(&gAU[k].initialized, 1);
        Float64 rate = 0;
        UInt32 size = sizeof rate;
        if (AudioUnitGetProperty(unit, kAudioUnitProperty_SampleRate, kAudioUnitScope_Output, 0, &rate, &size) == noErr) gAU[k].rate = rate;
    }
    if (FLMARAGateInWindow(k)) return noErr;
    return AudioUnitInitialize(unit);
}

static OSStatus hookUninitialize(AudioUnit unit) {
    int k = FLMARAGateOf(unit);
    if (k >= 0) atomic_store(&gAU[k].initialized, 0);
    if (FLMARAGateInWindow(k)) return noErr;
    return AudioUnitUninitialize(unit);
}

// FL's MIDI for a bound unit (an `aumf` takes it, before each render) goes where its renders go: dropped while the gate
// is closing, the unit is out of render state or its renderer has no regions (its renders answered with silence).
static OSStatus hookMIDI(MusicDeviceComponent unit, UInt32 status, UInt32 data1, UInt32 data2, UInt32 offset) {
    int k = FLMARAGateOf(unit);
    if (k >= 0 && (!FLMARAGateOpen(k) || FLMARARendererEmpty(unit))) return noErr;
    return MusicDeviceMIDIEvent(unit, status, data1, data2, offset);
}

static void forgetUnit(int k, AudioUnit unit) {
    FLMARAGateForget(unit);
    gAU[k].unit = NULL;
    gAU[k].graph = NULL;
}

// FL disposes a unit's graph (its plug-in deleted, replaced, its project closed): a bound unit leaves render state and
// the session drops its binding (its regions leave the renderer, legal now), then FL disposes it: VST3's order. Off
// the main thread (a fallback: FL posts the release to its main loop) the binding goes later on the main thread, with
// no call into the unit.
static OSStatus hookDisposeGraph(AUGraph graph) {
    for (int k = 0; graph && k < kFLMARAGates; k++) {
        AudioUnit unit = gAU[k].graph == graph ? gAU[k].unit : NULL;
        if (!unit || FLMARAGateOf(unit) != k) continue;
        if (pthread_main_np()) {
            if (atomic_load(&gAU[k].initialized) && !FLMARAGateInWindow(k)) AudioUnitUninitialize(unit);
            FLMARAPlugTerminated(unit);
            forgetUnit(k, unit);
            continue;
        }
        FLMLog(@"ara: FL disposes the Audio Unit %p off the main thread: its binding is dropped without a call into it", unit);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (FLMARAGateOf(unit) != k || gAU[k].unit != unit) return;
            FLMARAPlugGone(unit);
            forgetUnit(k, unit);
        });
    }
    return DisposeAUGraph(graph);
}

// The page of a pointer slot made writable (a read-only one copied on write); its protection before, or -1 when it
// can't be (code, or the protection refused). Every slot is made writable before any is written: all seven or none.
static vm_prot_t makeWritable(void **slot) {
    mach_vm_address_t page = (mach_vm_address_t)slot & ~(mach_vm_address_t)(vm_page_size - 1), address = page;
    mach_vm_size_t size = 0;
    vm_region_basic_info_data_64_t info;
    mach_msg_type_number_t count = VM_REGION_BASIC_INFO_COUNT_64;
    mach_port_t object = MACH_PORT_NULL;
    if (mach_vm_region(mach_task_self(), &address, &size, VM_REGION_BASIC_INFO_64, (vm_region_info_t)&info, &count, &object) != KERN_SUCCESS ||
        info.protection & VM_PROT_EXECUTE)  // a pointer table is data; code is never patched this way
        return -1;
    if (!(info.protection & VM_PROT_WRITE) &&
        mach_vm_protect(mach_task_self(), page, vm_page_size, FALSE, VM_PROT_READ | VM_PROT_WRITE | VM_PROT_COPY) != KERN_SUCCESS)
        return -1;
    return info.protection;
}

static void restore(void **slot, vm_prot_t before) {
    if (before >= 0 && !(before & VM_PROT_WRITE))
        mach_vm_protect(mach_task_self(), (mach_vm_address_t)slot & ~(mach_vm_address_t)(vm_page_size - 1), vm_page_size, FALSE, before);
}

enum { kHooks = 7, kSlotsPerName = 4 };
static const char *const kNames[kHooks] = {"AUGraphNodeInfo", "AudioUnitRender", "AudioUnitInitialize", "AudioUnitUninitialize",
                                           "DisposeAUGraph", "AudioUnitSetProperty", "MusicDeviceMIDIEvent"};

// The image's symbol pointers of the seven names, through its indirect symbol table: all found, or nothing written.
static BOOL rebind(const struct mach_header_64 *header, intptr_t slide) {
    void *const replacements[kHooks] = {(void *)hookNodeInfo, (void *)hookRender, (void *)hookInitialize, (void *)hookUninitialize,
                                        (void *)hookDisposeGraph, (void *)hookSetProperty, (void *)hookMIDI};
    const struct symtab_command *symtab = NULL;
    const struct dysymtab_command *dysymtab = NULL;
    const struct segment_command_64 *linkedit = NULL;
    const struct load_command *lc = (const void *)(header + 1);
    for (uint32_t i = 0; i < header->ncmds; i++, lc = (const void *)((const uint8_t *)lc + lc->cmdsize)) {
        if (lc->cmd == LC_SYMTAB) symtab = (const void *)lc;
        else if (lc->cmd == LC_DYSYMTAB) dysymtab = (const void *)lc;
        else if (lc->cmd == LC_SEGMENT_64 && !strcmp(((const struct segment_command_64 *)lc)->segname, SEG_LINKEDIT)) linkedit = (const void *)lc;
    }
    if (!symtab || !dysymtab || !linkedit) return NO;
    uintptr_t base = (uintptr_t)slide + linkedit->vmaddr - linkedit->fileoff;
    const struct nlist_64 *symbols = (const void *)(base + symtab->symoff);
    const char *strings = (const char *)(base + symtab->stroff);
    const uint32_t *indirect = (const uint32_t *)(base + dysymtab->indirectsymoff);
    void **slots[kHooks][kSlotsPerName] = {{0}};
    int found[kHooks] = {0};
    lc = (const void *)(header + 1);
    for (uint32_t i = 0; i < header->ncmds; i++, lc = (const void *)((const uint8_t *)lc + lc->cmdsize)) {
        if (lc->cmd != LC_SEGMENT_64) continue;
        const struct segment_command_64 *segment = (const void *)lc;
        const struct section_64 *section = (const void *)(segment + 1);
        for (uint32_t j = 0; j < segment->nsects; j++, section++) {
            uint32_t type = section->flags & SECTION_TYPE;
            if (type != S_LAZY_SYMBOL_POINTERS && type != S_NON_LAZY_SYMBOL_POINTERS) continue;
            void **pointers = (void **)((uintptr_t)slide + section->addr);
            for (uint64_t e = 0; e < section->size / sizeof(void *); e++) {
                uint32_t index = indirect[section->reserved1 + e];
                if (index & (INDIRECT_SYMBOL_ABS | INDIRECT_SYMBOL_LOCAL) || index >= symtab->nsyms) continue;
                const char *name = strings + symbols[index].n_un.n_strx;
                for (int n = 0; n < kHooks; n++)
                    if (name[0] == '_' && !strcmp(name + 1, kNames[n]) && found[n] < kSlotsPerName) slots[n][found[n]++] = &pointers[e];
            }
        }
    }
    for (int n = 0; n < kHooks; n++)
        if (!found[n]) {
            FLMLog(@"ara: FL's AU host has no pointer for %s: Audio Units aren't bound", kNames[n]);
            return NO;
        }
    vm_prot_t before[kHooks][kSlotsPerName];
    BOOL writable = YES;
    for (int n = 0; n < kHooks; n++)
        for (int s = 0; s < kSlotsPerName; s++) before[n][s] = s < found[n] && writable ? makeWritable(slots[n][s]) : -1;
    for (int n = 0; n < kHooks; n++)
        for (int s = 0; s < found[n]; s++) writable &= before[n][s] >= 0;
    for (int n = 0; n < kHooks; n++)
        for (int s = 0; writable && s < found[n]; s++) *slots[n][s] = replacements[n];  // one aligned store each
    for (int n = 0; n < kHooks; n++)
        for (int s = 0; s < found[n]; s++) restore(slots[n][s], before[n][s]);
    if (!writable) FLMLog(@"ara: FL's AU host's pointers can't all be written: none rebound, Audio Units aren't bound");
    return writable;
}

// FL loads its AU host when it first hosts an AU; the pointers are rebound before any of its code runs.
static void imageAdded(const struct mach_header *header, intptr_t slide) {
    Dl_info info;
    if (!dladdr(header, &info) || !info.dli_fname) return;  // dyld calls once per load: a library loaded again is rebound again
    size_t length = strlen(info.dli_fname), suffix = strlen("/auwrapper_x64.dylib");
    if (length < suffix || strcmp(info.dli_fname + length - suffix, "/auwrapper_x64.dylib")) return;
    if (header->magic != MH_MAGIC_64 || !rebind((const struct mach_header_64 *)header, slide)) return;
    gHooked = header;
    FLMLog(@"ara: FL's AU host %s: its AU calls rebound, ARA Audio Units bind", info.dli_fname);
}

void FLMARAAUStart(void) {
    static const FLMARAFormatOps ops = {"Audio Unit", auFactory, auBind, auGateInstall, auLeave, auEnter, auState, auSetState};
    FLMARAFormatRegister(FLMARAFormatAU, &ops);
    const char *off = getenv("FLMODS_ARA_NO_AU");
    if (off && !strcmp(off, "1")) return;
    _dyld_register_func_for_add_image(imageAdded);
}
