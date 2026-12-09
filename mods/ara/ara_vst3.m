// The VST3 format (ara_vst3.h): COM calls from the public ABI, a memory stream for a plug-in's state, the proxy
// factory, the one-shot wrap of a component's initialize that binds it, and the VST3 wrappers on the mod's gate.
#import "ara_vst3.h"
#import "log.h"

#import <mach/mach.h>
#import <mach/mach_vm.h>
#import <stdatomic.h>
#import <pthread.h>

// VST3's INLINE_UID on macOS: each of the four words big-endian.
#define B4(x) (uint8_t)((x) >> 24), (uint8_t)((x) >> 16), (uint8_t)((x) >> 8), (uint8_t)(x)
#define IID(a, b, c, d) {B4(a), B4(b), B4(c), B4(d)}

static const uint8_t kFUnknown[16] = IID(0x00000000u, 0x00000000u, 0xC0000000u, 0x00000046u);
static const uint8_t kPluginFactory[16] = IID(0x7A4D811Cu, 0x52114A1Fu, 0xAED9D2EEu, 0x0B43BF9Fu);
static const uint8_t kPluginFactory2[16] = IID(0x0007B650u, 0xF24B4C0Bu, 0xA464EDB9u, 0xF00B2ABBu);
static const uint8_t kPluginFactory3[16] = IID(0x4555A2ABu, 0xC1234E57u, 0x9B122910u, 0x36878931u);
static const uint8_t kEntryPoint[16] = IID(0x12814E54u, 0xA1CE4076u, 0x82B96813u, 0x16950BD6u);   // ARA::IPlugInEntryPoint
static const uint8_t kEntryPoint2[16] = IID(0xCD9A5913u, 0xC9EB46D7u, 0x96CA53ADu, 0xD1DB89F5u);  // ARA::IPlugInEntryPoint2
const uint8_t FLMIIDComponent[16] = IID(0xE831FF31u, 0xF2D54301u, 0x928EBBEEu, 0x25697802u);
const uint8_t FLMIIDAudioProcessor[16] = IID(0x42043F99u, 0xB7DA453Cu, 0xA569E79Du, 0x9AAEC33Du);

static inline void **vt(void *object) { return *(void ***)object; }

FLMResult FLMVst3QueryInterface(void *object, const uint8_t *iid, void **out) {
    *out = NULL;
    return ((FLMResult (*)(void *, const uint8_t *, void **))vt(object)[0])(object, iid, out);
}

uint32_t FLMVst3Release(void *object) { return ((uint32_t (*)(void *))vt(object)[2])(object); }

FLMResult FLMVst3Initialize(void *component, void *context) {
    return ((FLMResult (*)(void *, void *))vt(component)[3])(component, context);
}

// A VST3 IBStream over memory, for a plug-in's getState and setState.
static const uint8_t kIBStream[16] = IID(0xC3BF6EA2u, 0x30994752u, 0x9B6BF990u, 0x1EE33E9Bu);
typedef struct { const void *const *vt; uint8_t *bytes; int64_t length, capacity, pos; } MemStream;
static int32_t msQuery(MemStream *s, const uint8_t *iid, void **out) {
    if (memcmp(iid, kIBStream, 16) && memcmp(iid, kFUnknown, 16)) return *out = NULL, -1;  // kNoInterface
    return *out = s, 0;
}
static uint32_t msRef(MemStream *s) { return 1; }  // no count: it lives on the caller's stack, never handed on
static int32_t msRead(MemStream *s, void *buf, int32_t n, int32_t *got) {
    int32_t k = (int32_t)MAX(0, MIN((int64_t)n, s->length - s->pos));
    memcpy(buf, s->bytes + s->pos, (size_t)k);
    s->pos += k;
    if (got) *got = k;
    return 0;
}
static int32_t msWrite(MemStream *s, const void *buf, int32_t n, int32_t *put) {
    if (s->pos + n > s->capacity) {
        s->capacity = MAX(s->capacity * 2, s->pos + n);
        s->bytes = realloc(s->bytes, (size_t)s->capacity);
    }
    memcpy(s->bytes + s->pos, buf, (size_t)n);
    s->pos += n;
    s->length = MAX(s->length, s->pos);
    if (put) *put = n;
    return 0;
}
static int32_t msSeek(MemStream *s, int64_t pos, int32_t mode, int64_t *result) {
    int64_t to = mode == 0 ? pos : mode == 1 ? s->pos + pos : s->length + pos;
    if (to < 0 || to > s->length) return 1;  // kResultFalse
    s->pos = to;
    if (result) *result = to;
    return 0;
}
static int32_t msTell(MemStream *s, int64_t *pos) { return pos ? (*pos = s->pos, 0) : 2; }
static const void *const kMemStreamVt[] = {(void *)msQuery, (void *)msRef, (void *)msRef, (void *)msRead, (void *)msWrite, (void *)msSeek,
                                           (void *)msTell};

NSData *FLMVst3GetState(void *component) {
    MemStream s = {kMemStreamVt, NULL, 0, 0, 0};
    FLMResult r = ((FLMResult (*)(void *, void *))vt(component)[13])(component, &s);
    NSData *out = r == 0 ? [NSData dataWithBytes:s.bytes length:(NSUInteger)s.length] : nil;
    free(s.bytes);
    return out;
}

FLMResult FLMVst3SetState(void *component, NSData *state) {
    MemStream s = {kMemStreamVt, (uint8_t *)state.bytes, (int64_t)state.length, (int64_t)state.length, 0};
    return ((FLMResult (*)(void *, void *))vt(component)[12])(component, &s);  // read only: never reallocated
}

FLMResult FLMVst3SetActive(void *component, BOOL on) {
    return ((FLMResult (*)(void *, uint8_t))vt(component)[11])(component, on ? 1 : 0);  // IComponent::setActive
}

FLMResult FLMVst3SetProcessing(void *processor, BOOL on) {
    return ((FLMResult (*)(void *, uint8_t))vt(processor)[8])(processor, on ? 1 : 0);  // IAudioProcessor::setProcessing
}

typedef struct {  // PClassInfo
    uint8_t cid[16];
    int32_t cardinality;
    char category[32];
    char name[64];
} ClassInfo;

BOOL FLMARAFactoryHasARA(void *factory) {
    int32_t count = ((int32_t (*)(void *))vt(factory)[4])(factory);
    for (int32_t i = 0; i < count; i++) {
        ClassInfo info;
        memset(&info, 0, sizeof info);
        if (((FLMResult (*)(void *, int32_t, ClassInfo *))vt(factory)[5])(factory, i, &info) == 0 &&
            strncmp(info.category, "ARA Main Factory Class", sizeof info.category) == 0)
            return YES;
    }
    return NO;
}

#pragma mark - binding once FL's own initialize returned

// The copy of a component's vtable keeps the original vtable one slot before the two header slots (offset to top, type
// info), so a wrapped call finds it without any table of its own. The copy stays for the component's life (it is
// small and the object may be called until its last release): initialize goes back to the original once called,
// terminate stays wrapped so the mod learns, without reading FL, that FL is done with the plug-in.
static FLMResult wrappedTerminate(void *self) {
    void **original = (*(void ***)self)[-3];
    FLMResult result = ((FLMResult (*)(void *))original[4])(self);
    FLMARAPlugTerminated(self);
    return result;
}

static FLMResult wrappedInitialize(void *self, void *context) {
    void **vptr = *(void ***)self;
    void **original = vptr[-3];
    vptr[3] = original[3];
    FLMResult result = ((FLMResult (*)(void *, void *))original[3])(self, context);
    void (^binder)(void *, FLMARAFormat) = FLMARATakePending();
    if (result == 0 && binder) binder(self, FLMARAFormatVST3);
    else FLMLog(@"ara: initialize of %p returned %d: not bound", self, result);
    return result;
}

void **FLMVst3VtableCopy(void *object) {
    void **original = object ? vt(object) : NULL;
    mach_vm_address_t start = (mach_vm_address_t)(original - 2), address = start;
    mach_vm_size_t size = 0;
    vm_region_basic_info_data_64_t info;
    mach_msg_type_number_t count = VM_REGION_BASIC_INFO_COUNT_64;
    mach_port_t name = MACH_PORT_NULL;
    if (!original || mach_vm_region(mach_task_self(), &address, &size, VM_REGION_BASIC_INFO_64, (vm_region_info_t)&info, &count, &name) != KERN_SUCCESS ||
        address > start || start >= address + size)
        return NULL;
    size_t slots = MIN((size_t)((address + size - start) / sizeof(void *)), (size_t)2 + 512);
    if (slots < 2 + 16) return NULL;
    void **copy = malloc(slots * sizeof(void *));
    if (!copy) return NULL;
    memcpy(copy, original - 2, slots * sizeof(void *));
    return copy + 2;
}

// A copy of `object`'s vtable that keeps the original one slot before its two header slots (vptr[-3]); NULL when the
// table can't be measured. Never freed: a few KB per ARA plug-in instance.
static void **keptCopy(void *object) {
    void **original = vt(object);
    mach_vm_address_t start = (mach_vm_address_t)(original - 2), address = start;
    mach_vm_size_t size = 0;
    vm_region_basic_info_data_64_t info;
    mach_msg_type_number_t count = VM_REGION_BASIC_INFO_COUNT_64;
    mach_port_t name = MACH_PORT_NULL;
    if (mach_vm_region(mach_task_self(), &address, &size, VM_REGION_BASIC_INFO_64, (vm_region_info_t)&info, &count, &name) != KERN_SUCCESS ||
        address > start || start >= address + size)
        return NULL;
    size_t slots = MIN((size_t)((address + size - start) / sizeof(void *)), (size_t)2 + 512);
    if (slots < 2 + 16) return NULL;
    void **copy = malloc((1 + slots) * sizeof(void *));
    if (!copy) return NULL;
    copy[0] = original;
    memcpy(copy + 1, original - 2, slots * sizeof(void *));
    return copy + 3;
}

static BOOL wrapInitialize(void *object) {
    void **original = vt(object);
    mach_vm_address_t start = (mach_vm_address_t)(original - 2), address = start;
    mach_vm_size_t size = 0;
    vm_region_basic_info_data_64_t info;
    mach_msg_type_number_t count = VM_REGION_BASIC_INFO_COUNT_64;
    mach_port_t name = MACH_PORT_NULL;
    if (mach_vm_region(mach_task_self(), &address, &size, VM_REGION_BASIC_INFO_64, (vm_region_info_t)&info, &count, &name) != KERN_SUCCESS)
        return NO;
    if (address > start || start >= address + size) return NO;
    // The vtable's length isn't known: copy what the region holds, at most 512 entries (the class's own virtual
    // functions may follow the interface's in the same table).
    size_t slots = MIN((size_t)((address + size - start) / sizeof(void *)), (size_t)2 + 512);
    if (slots < 2 + 5) return NO;
    void **copy = malloc((1 + slots) * sizeof(void *));  // never freed: a few KB per ARA plug-in instance
    if (!copy) return NO;
    copy[0] = original;
    memcpy(copy + 1, original - 2, slots * sizeof(void *));
    void **vptr = copy + 3;
    vptr[3] = (void *)wrappedInitialize;
    vptr[4] = (void *)wrappedTerminate;
    *(void ***)object = vptr;
    return YES;
}

#pragma mark - proxy factory

typedef struct {
    void *const *vtbl;  // COM layout: the vtable pointer first
    void *real;
    _Atomic uint32_t refs;
} Proxy;

static BOOL isFactoryIID(const uint8_t *iid) {
    return !memcmp(iid, kFUnknown, 16) || !memcmp(iid, kPluginFactory, 16) || !memcmp(iid, kPluginFactory2, 16) ||
           !memcmp(iid, kPluginFactory3, 16);
}

static FLMResult pQueryInterface(void *self, const uint8_t *iid, void **out) {
    Proxy *p = self;
    if (!isFactoryIID(iid)) return FLMVst3QueryInterface(p->real, iid, out);  // anything else: the real object's
    void *real = NULL;
    FLMResult r = FLMVst3QueryInterface(p->real, iid, &real);
    if (r != 0 || !real) {
        *out = NULL;
        return r ? r : -1;
    }
    FLMVst3Release(real);
    atomic_fetch_add(&p->refs, 1);
    *out = p;
    return 0;
}

static uint32_t pAddRef(void *self) { return atomic_fetch_add(&((Proxy *)self)->refs, 1) + 1; }

static uint32_t pRelease(void *self) {
    Proxy *p = self;
    uint32_t left = atomic_fetch_sub(&p->refs, 1) - 1;
    if (left == 0) {
        FLMVst3Release(p->real);
        free(p);
    }
    return left;
}

static FLMResult pGetFactoryInfo(void *self, void *info) {
    void *real = ((Proxy *)self)->real;
    return ((FLMResult (*)(void *, void *))vt(real)[3])(real, info);
}

static int32_t pCountClasses(void *self) {
    void *real = ((Proxy *)self)->real;
    return ((int32_t (*)(void *))vt(real)[4])(real);
}

static FLMResult pGetClassInfo(void *self, int32_t index, void *info) {
    void *real = ((Proxy *)self)->real;
    return ((FLMResult (*)(void *, int32_t, void *))vt(real)[5])(real, index, info);
}

static FLMResult pCreateInstance(void *self, const char *cid, const char *iid, void **out) {
    void *real = ((Proxy *)self)->real;
    FLMResult r = ((FLMResult (*)(void *, const char *, const char *, void **))vt(real)[6])(real, cid, iid, out);
    if (r != 0 || !out || !*out || !FLMARAPending() || memcmp(iid, FLMIIDComponent, 16) != 0) return r;
    void *entry = NULL;
    if (FLMVst3QueryInterface(*out, kEntryPoint2, &entry) != 0 || !entry) return r;  // not ARA: stays a plain plug-in
    FLMVst3Release(entry);
    if (wrapInitialize(*out)) FLMLog(@"ara: component %p created, initialize wrapped", *out);
    else FLMLog(@"ara: component %p created, its vtable can't be wrapped: left plain", *out);
    return r;
}

// Called only after FL got the proxy through queryInterface for that interface, which the real factory answered.
static FLMResult pGetClassInfo2(void *self, int32_t index, void *info) {
    void *real = ((Proxy *)self)->real;
    return ((FLMResult (*)(void *, int32_t, void *))vt(real)[7])(real, index, info);
}

static FLMResult pGetClassInfoUnicode(void *self, int32_t index, void *info) {
    void *real = ((Proxy *)self)->real;
    return ((FLMResult (*)(void *, int32_t, void *))vt(real)[8])(real, index, info);
}

static FLMResult pSetHostContext(void *self, void *context) {
    void *real = ((Proxy *)self)->real;
    return ((FLMResult (*)(void *, void *))vt(real)[9])(real, context);
}

static void *const kProxyVtbl[10] = {
    (void *)pQueryInterface, (void *)pAddRef, (void *)pRelease, (void *)pGetFactoryInfo, (void *)pCountClasses,
    (void *)pGetClassInfo, (void *)pCreateInstance, (void *)pGetClassInfo2, (void *)pGetClassInfoUnicode,
    (void *)pSetHostContext,
};

void *FLMARAWrapFactory(void *factory) {
    Proxy *p = calloc(1, sizeof(Proxy));
    if (!p) return NULL;
    p->vtbl = kProxyVtbl;
    p->real = factory;
    atomic_store(&p->refs, 1);
    return p;
}

BOOL FLMARAIsProxy(void *factory) { return vt(factory) == (void **)kProxyVtbl; }

#pragma mark - ARA entry points

const ARAFactory *FLMARAComponentFactory(void *component) {
    void *entry = NULL;
    if (FLMVst3QueryInterface(component, kEntryPoint, &entry) != 0 || !entry) return NULL;
    const ARAFactory *factory = ((const ARAFactory *(*)(void *))vt(entry)[3])(entry);
    FLMVst3Release(entry);
    return factory;
}

const ARAPlugInExtensionInstance *FLMARABind(void *component, ARADocumentControllerRef controller) {
    void *entry = NULL;
    if (FLMVst3QueryInterface(component, kEntryPoint2, &entry) != 0 || !entry) return NULL;
    ARAPlugInInstanceRoleFlags roles = kARAPlaybackRendererRole | kARAEditorRendererRole | kARAEditorViewRole;
    const ARAPlugInExtensionInstance *instance =
        ((const ARAPlugInExtensionInstance *(*)(void *, ARADocumentControllerRef, ARAPlugInInstanceRoleFlags, ARAPlugInInstanceRoleFlags))
             vt(entry)[3])(entry, controller, roles, roles);
    FLMVst3Release(entry);
    if (instance) FLMARARendererBound(component, instance);
    return instance;
}

#pragma mark - the VST3 wrappers on the mod's gate (ara_plug.h)

// FL keeps calling a plug-in's process even with its slot switched off and never deactivates it, but ARA lets a
// renderer's regions change only while the plug-in is inactive. The gate (ara_plug.m) owns the boundary; these wrappers
// put it between FL and the plug-in: process asks the gate first (silence while it is closed), and FL's activation
// calls are recorded (replayed at the window's end) and not passed on while the mod's window is open.
typedef struct { int32_t processMode, symbolicSampleSize, maxSamplesPerBlock; double sampleRate; } GateSetup;
typedef struct { int32_t numChannels; uint64_t silenceFlags; void **channelBuffers; } GateBus;
typedef struct {
    int32_t processMode, symbolicSampleSize, numSamples, numInputs, numOutputs;
    GateBus *inputs, *outputs;
    void *inputParameterChanges, *outputParameterChanges, *inputEvents, *outputEvents;
    uint8_t *processContext;  // VST3 ProcessContext: +8 double sampleRate, +16 int64 projectTimeSamples (112 bytes)
} GateData;
static struct {
    void *processor;
    void **procOriginal;                 // the processor's own vtable (the component's is at its copy's vptr[-3])
    _Atomic uint8_t active, processing;  // what FL asked for last (FL's setActive and setProcessing)
    BOOL haveSetup;
    GateSetup setup;                     // FL's last setupProcessing
} gVst3[kFLMARAGates];

static int32_t gateProcess(void *self, GateData *data) {
    int k = FLMARAGateOf(self);
    void **original = (*(void ***)self)[-3];
    if (k < 0) return ((int32_t (*)(void *, GateData *))original[9])(self, data);  // FL terminated it: passed on
    BOOL relocate = NO;
    if (!FLMARAGateRender(k, &relocate)) {  // closed, or nothing to render
        for (int32_t b = 0; data && b < data->numOutputs; b++) {
            GateBus *bus = &data->outputs[b];
            for (int32_t c = 0; c < bus->numChannels; c++)
                if (bus->channelBuffers && bus->channelBuffers[c])
                    memset(bus->channelBuffers[c], 0, (size_t)data->numSamples * (data->symbolicSampleSize ? 8 : 4));
            bus->silenceFlags = ~0ull;
        }
        return 0;
    }
    if (relocate && data && data->processContext && data->numOutputs <= 8) {
        // A region moved in time while FL plays: one frame rendered ten seconds further on (its output thrown away),
        // then FL's block. Melodyne renders a moved region at once after such a jump; without it, it plays the old
        // place or silence for up to the region's end (offline ARA_MOVE: 0 wrong frames with it, 32169 without).
        uint8_t context[112];
        memcpy(context, data->processContext, sizeof context);
        *(int64_t *)(context + 16) += 10 * (int64_t)*(double *)(context + 8);
        double scratch[64];  // one frame of each output channel, room for 64-bit samples
        void *pointers[64];
        GateBus buses[8];
        int used = 0;
        for (int32_t b = 0; b < data->numOutputs; b++) {
            buses[b] = data->outputs[b];
            buses[b].channelBuffers = pointers + used;
            for (int32_t c = 0; c < buses[b].numChannels && used < 64; c++) pointers[used] = &scratch[used], used++;
        }
        GateData once = *data;
        once.numSamples = 1;
        once.outputs = buses;
        once.inputParameterChanges = once.outputParameterChanges = once.inputEvents = once.outputEvents = NULL;
        once.processContext = context;
        ((int32_t (*)(void *, GateData *))original[9])(self, &once);
    }
    int32_t result = ((int32_t (*)(void *, GateData *))original[9])(self, data);
    FLMARAGateRendered(k);
    return result;
}

// FL's activation calls: recorded; passed on unless the mod's window is open (then its end applies FL's last wish).
// No lock: FL calls them on its main thread, also from inside the window (its MIDI setup changes reset processing),
// and an exception FL raises inside the window must not leave anything held.
static int32_t gateSetupProcessing(void *self, GateSetup *setup) {
    int k = FLMARAGateOf(self);
    if (k >= 0 && setup) gVst3[k].setup = *setup, gVst3[k].haveSetup = YES;
    if (FLMARAGateInWindow(k)) return 0;
    return ((int32_t (*)(void *, GateSetup *))((void **)(*(void ***)self)[-3])[7])(self, setup);
}

static int32_t gateSetProcessing(void *self, uint8_t on) {
    int k = FLMARAGateOf(self);
    if (k >= 0) atomic_store(&gVst3[k].processing, on != 0);
    if (FLMARAGateInWindow(k)) return 0;
    return ((int32_t (*)(void *, uint8_t))((void **)(*(void ***)self)[-3])[8])(self, on);
}

static int32_t gateSetActive(void *self, uint8_t on) {
    int k = FLMARAGateOf(self);
    if (k >= 0) atomic_store(&gVst3[k].active, on != 0);
    if (FLMARAGateInWindow(k)) return 0;
    return ((int32_t (*)(void *, uint8_t))((void **)(*(void ***)self)[-3])[11])(self, on);
}

// The window's start: processing off and inactive, as FL's own setupProcessing does it.
static void vst3Leave(void *component, int k) {
    void **component_ = (*(void ***)component)[-3], **processor_ = gVst3[k].procOriginal;
    if (atomic_load(&gVst3[k].processing)) ((int32_t (*)(void *, uint8_t))processor_[8])(gVst3[k].processor, 0);
    if (atomic_load(&gVst3[k].active)) ((int32_t (*)(void *, uint8_t))component_[11])(component, 0);
}

// The window's end: the plug-in as FL last asked for it (active with FL's setup, processing).
static void vst3Enter(void *component, int k) {
    void **component_ = (*(void ***)component)[-3], **processor_ = gVst3[k].procOriginal;
    if (atomic_load(&gVst3[k].active)) {
        if (gVst3[k].haveSetup) ((int32_t (*)(void *, GateSetup *))processor_[7])(gVst3[k].processor, &gVst3[k].setup);
        ((int32_t (*)(void *, uint8_t))component_[11])(component, 1);
    }
    if (atomic_load(&gVst3[k].processing)) ((int32_t (*)(void *, uint8_t))processor_[8])(gVst3[k].processor, 1);
}

BOOL FLMARAGateInstall(void *component) {
    void *processor = NULL;
    if (FLMARAGateOf(component) >= 0 || FLMVst3QueryInterface(component, FLMIIDAudioProcessor, &processor) != 0 || !processor) return NO;
    FLMVst3Release(processor);  // the plug-in owns it as long as the component lives
    void **copy = keptCopy(processor);
    int k = copy ? FLMARAGateAdd(FLMARAFormatVST3, component, processor) : -1;
    if (k < 0) return NO;
    gVst3[k].processor = processor;
    gVst3[k].procOriginal = *(void ***)processor;
    atomic_store(&gVst3[k].active, 0);
    atomic_store(&gVst3[k].processing, 0);
    gVst3[k].haveSetup = NO;
    copy[7] = (void *)gateSetupProcessing;
    copy[8] = (void *)gateSetProcessing;
    copy[9] = (void *)gateProcess;
    (*(void ***)component)[11] = (void *)gateSetActive;  // the component's vtable is the mod's copy since initialize
    *(void ***)processor = copy;
    return YES;
}

static BOOL vst3SetState(void *component, NSData *state) { return FLMVst3SetState(component, state) == 0; }

void FLMARAVst3Start(void) {
    static const FLMARAFormatOps ops = {"VST3", FLMARAComponentFactory, FLMARABind, FLMARAGateInstall, vst3Leave, vst3Enter,
                                        FLMVst3GetState, vst3SetState};
    FLMARAFormatRegister(FLMARAFormatVST3, &ops);
}
