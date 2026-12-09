// What both plug-in formats share (ara_plug.h): the format table, the pending binding, FL's end of a plug-in, each
// playback renderer's region count, the gate, and the guard against Melodyne's tooltip outliving its window.
#import "ara_plug.h"
#import "log.h"

#import <AppKit/AppKit.h>
#import <objc/runtime.h>
#import <stdatomic.h>

#pragma mark - formats, the pending binding, FL's end of a plug-in

static const FLMARAFormatOps *gFormats[2];

void FLMARAFormatRegister(FLMARAFormat format, const FLMARAFormatOps *ops) {
    if (format == FLMARAFormatVST3 || format == FLMARAFormatAU) gFormats[format] = ops;
}

const FLMARAFormatOps *FLMARAFormatGet(FLMARAFormat format) {
    return format == FLMARAFormatVST3 || format == FLMARAFormatAU ? gFormats[format] : NULL;
}

static void (^gBinder)(void *, FLMARAFormat);

void FLMARASetPending(void (^binder)(void *, FLMARAFormat)) { gBinder = binder; }
BOOL FLMARAPending(void) { return gBinder != nil; }

void (^FLMARATakePending(void))(void *, FLMARAFormat) {
    void (^binder)(void *, FLMARAFormat) = gBinder;
    gBinder = nil;
    return binder;
}

static void (^gTerminated)(void *plug);

void FLMARASetTerminated(void (^terminated)(void *)) { gTerminated = terminated; }
void FLMARAPlugTerminated(void *plug) {
    if (gTerminated) gTerminated(plug);
}

static void (^gGone)(void *plug);

void FLMARASetGone(void (^gone)(void *)) { gGone = gone; }
void FLMARAPlugGone(void *plug) {
    if (gGone) gGone(plug);
}

#pragma mark - the count of regions in each playback renderer

// A playback renderer without regions isn't rendered: the gate answers FL's render calls with silence instead
// (ARAInterface.h, kARAPlaybackRendererRole: a playback renderer replaces its input and needs rendering only over its
// regions; the editor renderer previews the same track's sequence, empty then too).
// Melodyne 5.4.2 deadlocks FL without this: while FL plays, every process call posts one message to a 1024-slot queue
// that only its per-region render drains. With no regions nothing drains, and the 1025th call spins inside process
// forever (a real-time thread yields and retries) under FL's engine lock; FL's next window event that needs the lock
// never returns. Offline: ARA_DRAIN_EMPTY in tests/ara_host.m.
typedef struct {
    void *plug;
    const void *instance;  // its ARA extension instance (what the document's renderer calls name)
    _Atomic int regions;   // in its playback renderer
} Renderer;
static Renderer gRenderers[kFLMARAGates];
static _Atomic int gRendererCount;

// A bind: a fresh playback renderer has no regions. Main thread.
void FLMARARendererBound(void *plug, const void *instance) {
    int n = atomic_load(&gRendererCount), k = 0, free = -1;
    while (k < n && gRenderers[k].plug != plug && gRenderers[k].instance != instance) {  // the same plug-in again
        if (free < 0 && !gRenderers[k].plug) free = k;  // an entry its plug-in's end freed
        k++;
    }
    if (k == n && free >= 0) k = free;
    if (k == kFLMARAGates) return;  // 64 bound at once at most: a 65th is rendered as before
    gRenderers[k].instance = instance;
    atomic_store(&gRenderers[k].regions, 0);
    gRenderers[k].plug = plug;
    if (k == n) atomic_store(&gRendererCount, n + 1);  // the entry is complete before the audio thread can find it
}

// How many regions the instance's playback renderer holds now (after its regions changed). Main thread.
void FLMARARendererRegions(const void *instance, int regions) {
    int n = atomic_load(&gRendererCount);
    for (int k = 0; k < n; k++)
        if (gRenderers[k].instance == instance) atomic_store(&gRenderers[k].regions, regions);
}

// Its playback renderer has no regions. Audio thread: no locks, no allocation.
BOOL FLMARARendererEmpty(void *plug) {
    int n = atomic_load(&gRendererCount);
    for (int k = 0; k < n; k++)
        if (gRenderers[k].plug == plug) return atomic_load(&gRenderers[k].regions) == 0;
    return NO;  // never bound through the mod: rendered as before
}

#pragma mark - the mod's own deactivation window

typedef struct {
    void *plug, *alias;               // the plug-in, and another object its render calls come on (a VST3 processor)
    const FLMARAFormatOps *ops;
    _Atomic int gate;                 // 0 open, 1 asked to close, 2 closed (seen by the audio thread or no call came)
    _Atomic int rendering;            // inside the plug-in's render
    _Atomic int window;               // the mod's window is open (FL's activation calls are recorded, not passed on)
    _Atomic uint32_t gated;           // FL's calls answered with silence (dev: the gap)
    _Atomic uint8_t dead;             // FL ended the plug-in: no window any more (its wrappers stay, FL may still call)
    _Atomic uint8_t relocate;         // a region moved in time: the renderer starts over before FL's next block
    dispatch_semaphore_t closed;
} Gate;
static Gate gGates[kFLMARAGates];
static _Atomic int gGateCount;
static BOOL gQuitting;  // FL quits: a window's end leaves the plug-in out of render state

int FLMARAGateOf(const void *object) {
    int n = atomic_load(&gGateCount);
    for (int k = 0; object && k < n; k++)
        if (gGates[k].plug == object || gGates[k].alias == object) return k;
    return -1;
}

int FLMARAGateAdd(FLMARAFormat format, void *plug, void *alias) {
    if (!plug || FLMARAGateOf(plug) >= 0 || !FLMARAFormatGet(format)) return -1;
    int n = atomic_load(&gGateCount), k = 0;
    while (k < n && gGates[k].plug) k++;  // a slot FL's end of a plug-in freed, else the next
    if (k == kFLMARAGates) return -1;
    Gate *g = &gGates[k];
    dispatch_semaphore_t closed = g->closed ?: dispatch_semaphore_create(0);
    *g = (Gate){.alias = alias, .ops = FLMARAFormatGet(format), .closed = closed};
    g->plug = plug;                                 // matched from here on
    if (k == n) atomic_store(&gGateCount, n + 1);  // the entry is complete before any wrapper can look it up
    return k;
}

BOOL FLMARAGateRender(int gate, BOOL *relocate) {
    Gate *g = &gGates[gate];
    atomic_store(&g->rendering, 1);  // before the test: either the window sees it rendering, or this sees the gate closing
    if (atomic_load(&g->gate) || FLMARARendererEmpty(g->plug)) {  // closed, or nothing to render
        atomic_store(&g->rendering, 0);
        int asked = 1;
        if (atomic_compare_exchange_strong(&g->gate, &asked, 2)) dispatch_semaphore_signal(g->closed);
        atomic_fetch_add(&g->gated, 1);
        return NO;
    }
    *relocate = atomic_exchange(&g->relocate, 0) != 0;
    return YES;
}

void FLMARAGateRendered(int gate) { atomic_store(&gGates[gate].rendering, 0); }
BOOL FLMARAGateInWindow(int gate) { return gate >= 0 && atomic_load(&gGates[gate].window) != 0; }
BOOL FLMARAGateOpen(int gate) { return gate < 0 || (!atomic_load(&gGates[gate].gate) && !atomic_load(&gGates[gate].window)); }

BOOL FLMARAPlugAlive(void *plug) {
    int k = FLMARAGateOf(plug);
    return k >= 0 && !atomic_load(&gGates[k].dead);
}

// The window's end: the plug-in as FL last asked for it, the gate open.
static void gateRestore(Gate *g, int k) {
    if (!gQuitting) g->ops->enter(g->plug, k);
    atomic_store(&g->window, 0);
    atomic_store(&g->gate, 0);
    while (!dispatch_semaphore_wait(g->closed, DISPATCH_TIME_NOW)) {}  // an acknowledgement that came after the timeout
}

void FLMARAGateRepair(void) {
    int n = atomic_load(&gGateCount);
    for (int k = 0; k < n; k++) {
        if (!atomic_load(&gGates[k].window) || !gGates[k].plug) continue;  // still open at the top of a tick: an exception
        FLMLog(@"ara: the mod's window for %p was left open (an exception inside it): the plug-in comes back as FL asked",
               gGates[k].plug);
        gateRestore(&gGates[k], k);
    }
}

void FLMARAGateRelocate(void *plug) {
    int k = FLMARAGateOf(plug);
    if (k >= 0) atomic_store(&gGates[k].relocate, 1);
}

void FLMARAGateForget(void *plug) {
    int k = FLMARAGateOf(plug);
    if (k < 0) return;
    atomic_store(&gGates[k].dead, 1);
    int n = atomic_load(&gRendererCount);
    for (int r = 0; r < n; r++)
        if (gRenderers[r].plug == plug) gRenderers[r].plug = NULL, gRenderers[r].instance = NULL;  // the entry may serve a new bind
    gGates[k].alias = NULL;  // its wrappers pass FL's calls on from here (their originals are the format's own)
    gGates[k].plug = NULL;   // a new plug-in may come at the same address
}

void FLMARAGateQuit(void) { gQuitting = YES; }

BOOL FLMARAWithGate(void *plug, void (^body)(void), double *gapMs) {
    int k = FLMARAGateOf(plug);
    Gate *g = k >= 0 ? &gGates[k] : NULL;
    if (!g || atomic_load(&g->dead)) return NO;
    if (atomic_load(&g->window)) {  // an edit inside the mod's window: closed already
        body();
        return YES;
    }
    CFAbsoluteTime t0 = CFAbsoluteTimeGetCurrent();
    uint32_t gatedBefore = atomic_load(&g->gated);
    atomic_store(&g->gate, 1);
    // FL's next render call acknowledges (no render in flight then); none within 60 ms: FL isn't rendering it now.
    if (dispatch_semaphore_wait(g->closed, dispatch_time(DISPATCH_TIME_NOW, 60 * NSEC_PER_MSEC))) {
        int asked = 1;
        atomic_compare_exchange_strong(&g->gate, &asked, 2);
    }
    for (int i = 0; i < 400 && atomic_load(&g->rendering); i++) usleep(250);  // a call that passed before it closed
    if (atomic_load(&g->rendering)) {
        atomic_store(&g->gate, 0);
        FLMLog(@"ara: the plug-in kept rendering: its regions change later");
        return NO;
    }
    atomic_store(&g->window, 1);  // from here FL's activation calls are recorded only (also re-entrant ones)
    g->ops->leave(plug, k);
    body();
    gateRestore(g, k);
    if (gapMs) *gapMs = (CFAbsoluteTimeGetCurrent() - t0) * 1000;
    FLMLogDebug(@"ara: deactivation window %.1f ms, %u of FL's calls answered with silence", (CFAbsoluteTimeGetCurrent() - t0) * 1000,
                atomic_load(&g->gated) - gatedBefore);
    return YES;
}

#pragma mark - Melodyne's tooltip window

// Melodyne 5.4.2 (Celemony's GN framework) keeps one tooltip window for the whole process. Its delegate
// (`GNCocoaWindowDelegate_<build>`) holds the window that showed it unretained and attaches it as a child; when FL
// closes that window AppKit orders the tooltip out with it, Melodyne (which hides only a visible tooltip) keeps it,
// shows it again in a later editor without a new parent, and its next close sends removeChildWindow: to the window FL
// has freed meanwhile, which crashes FL. So a closing window's Melodyne children are ordered out and detached here
// (what AppKit did, minus the stale link) and each keeps that window alive until it is gone itself.
void FLMARAKeepTooltipParents(void) {
    static char kParent;
    [NSNotificationCenter.defaultCenter addObserverForName:NSWindowWillCloseNotification object:nil queue:nil usingBlock:^(NSNotification *note) {
        NSWindow *window = note.object;
        for (NSWindow *child in window.childWindows) {
            if (![NSStringFromClass([child.delegate class]) hasPrefix:@"GNCocoaWindowDelegate"]) continue;
            objc_setAssociatedObject(child, &kParent, window, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [window removeChildWindow:child];
            [child orderOut:nil];
        }
    }];
}
