// What both plug-in formats share: a table of each format's calls, the pending binding and FL's end of a plug-in, the
// mod's own deactivation window (the gate) and the count of regions in each bound playback renderer. A format
// (ara_vst3.m, ara_au.m) registers its calls and puts its own wrappers of FL's render and activation calls on top of
// the gate. Independent of FL: the offline test runs it too.
#import <Foundation/Foundation.h>
#import "ARA_API/ARAInterface.h"

NS_ASSUME_NONNULL_BEGIN

/// A plug-in format: VST3 (`plug` is an IComponent) or Audio Unit (`plug` is an AudioUnit).
typedef NS_ENUM(int, FLMARAFormat) { FLMARAFormatVST3 = 0, FLMARAFormatAU = 1 };
/// The gate and renderer tables' size: a plug-in bound beyond it has neither (its regions change by re-making it).
enum { kFLMARAGates = 64 };

/// One format's calls on a plug-in instance (`plug`: a VST3 IComponent or an AudioUnit).
typedef struct {
    const char *_Nonnull name;  ///< "VST3", "Audio Unit"
    const ARAFactory *_Nullable (*_Nonnull factory)(void *plug);  ///< NULL: not an ARA plug-in
    /// Binds the plug-in to `controller` with all three roles; NULL when it refuses.
    const ARAPlugInExtensionInstance *_Nullable (*_Nonnull bind)(void *plug, ARADocumentControllerRef controller);
    BOOL (*_Nonnull gateInstall)(void *plug);   ///< the format's wrappers on the gate; NO: no window of the mod's own
    void (*_Nonnull leave)(void *plug, int gate);  ///< the window's start: out of render state (FL's own wish kept)
    void (*_Nonnull enter)(void *plug, int gate);  ///< the window's end: back as FL last asked
    NSData *_Nullable (*_Nonnull state)(void *plug);  ///< the plug-in's own state (its ARA edits are in the archive)
    BOOL (*_Nonnull setState)(void *plug, NSData *state);  ///< NO when the plug-in refuses it
} FLMARAFormatOps;

/// Registers a format's calls (a static table): once per format, before anything binds.
void FLMARAFormatRegister(FLMARAFormat format, const FLMARAFormatOps *ops);
/// A format's calls; NULL for one not registered.
const FLMARAFormatOps *_Nullable FLMARAFormatGet(FLMARAFormat format);

/// `binder` gets the next ARA plug-in a format sees FL create, once, before FL uses it (main thread); nil disarms.
void FLMARASetPending(void (^_Nullable binder)(void *plug, FLMARAFormat format));
/// A binder is armed.
BOOL FLMARAPending(void);
/// The armed binder, disarmed by the call; nil when none was armed.
void (^_Nullable FLMARATakePending(void))(void *plug, FLMARAFormat format);
/// FL is done with a plug-in (a VST3's terminate, an AU's dispose): `terminated` runs (main thread).
void FLMARASetTerminated(void (^_Nullable terminated)(void *plug));
/// A format reports FL's end of `plug`: the `terminated` block runs.
void FLMARAPlugTerminated(void *plug);
/// FL disposed a plug-in off the main thread: `gone` drops its binding without a call into it (main thread).
void FLMARASetGone(void (^_Nullable gone)(void *plug));
/// A format reports a plug-in FL disposed off the main thread: the `gone` block runs. Main thread.
void FLMARAPlugGone(void *plug);

// The gate. FL keeps rendering a plug-in it never deactivates, but ARA lets a renderer's regions change only while the
// plug-in is out of render state. The format's render wrapper asks FLMARAGateRender before each call: NO answers FL
// with silence. FLMARAWithGate closes it, waits for the audio thread (or 60 ms without calls), takes the plug-in out of
// render state (ops->leave), runs `body`, puts it back as FL last asked (ops->enter) and opens again. FL's own
// activation calls inside the window are recorded by the format, not passed on.

/// A gate for `plug`, whose render calls may also come on `alias` (a VST3's processor): its index; -1 when `plug` has
/// one, its format isn't registered or all are in use. Main thread.
int FLMARAGateAdd(FLMARAFormat format, void *plug, void *_Nullable alias);
/// The gate of `object`, a plug-in or its alias; -1: none. Any thread, no locks.
int FLMARAGateOf(const void *object);
/// Audio thread, before each render: NO = answer FL with silence (the gate is closing or closed, or the renderer has
/// no regions); YES = render, first one frame elsewhere when `relocate` comes back YES, then FLMARAGateRendered.
BOOL FLMARAGateRender(int gate, BOOL *relocate);
/// The render FLMARAGateRender let through has returned. Audio thread.
void FLMARAGateRendered(int gate);
/// The mod's window is open: FL's activation calls are recorded, not passed on. NO for -1.
BOOL FLMARAGateInWindow(int gate);
/// Neither closing nor in the mod's window (what else FL sends the plug-in may pass); YES for -1.
BOOL FLMARAGateOpen(int gate);
/// It has a gate FL hasn't ended.
BOOL FLMARAPlugAlive(void *plug);
/// Runs `body` in the mod's window (main thread); `gapMs` gets the window's length. Inside a window already, `body`
/// just runs. NO, nothing done: the plug-in has no gate (or FL ended it), or a render didn't end.
BOOL FLMARAWithGate(void *plug, void (^body)(void), double *_Nullable gapMs);
/// A window an exception left open (FL raises on an access violation and unwinds past it): the plug-in back as FL
/// last asked, the gate open. At the top of each tick (main thread, no window running).
void FLMARAGateRepair(void);
/// A region of the plug-in moved in time while FL plays: before FL's next block the renderer is moved elsewhere in
/// the song for one frame (thrown away), so it starts over and plays the moved region at once (formats that can).
void FLMARAGateRelocate(void *plug);
/// FL ended `plug`: no window any more (its wrappers pass FL's calls on), its renderer entry freed.
void FLMARAGateForget(void *plug);
/// FL quits: windows from now on leave the plug-in out of render state.
void FLMARAGateQuit(void);

// The region count of each bound playback renderer: one without regions isn't rendered (the gate answers with silence).

/// A bind: `instance` is `plug`'s playback renderer, with no regions yet. Main thread.
void FLMARARendererBound(void *plug, const void *instance);
/// How many regions `instance`'s playback renderer holds now (after its regions changed). Main thread.
void FLMARARendererRegions(const void *instance, int regions);
/// `plug`'s playback renderer has no regions; NO for a plug-in not bound through the mod. Audio thread, no locks.
BOOL FLMARARendererEmpty(void *plug);

/// Melodyne's tooltip window outlives the window it hangs on (its delegate keeps that window unretained), and its next
/// close messages the freed window, which crashes FL. From this call on, a closing window's Melodyne children are
/// ordered out, detached and keep it alive until they are gone (ara_plug.m). Once, at the mod's start.
void FLMARAKeepTooltipParents(void);

NS_ASSUME_NONNULL_END
