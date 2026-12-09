// Hooks into FL Studio's published Free Pascal methods, found through the RTTI map of the exact
// running FL build (tools/rtti_map.py). A hook swaps the code pointer of the method's record in
// the class method table; FL binds form event handlers by name through that table when it creates
// its forms, so hooks must be registered before FLEngine loads: from the platform's constructor or
// a mod's fm_mod_main (which the loader runs inside that constructor). "The constructor" in the platform's headers
// means either.
#import <Foundation/Foundation.h>
@class NSView;

NS_ASSUME_NONNULL_BEGIN

/// FPC "procedure(Sender: TObject) of object" on aarch64: x0 = Self, x1 = Sender.
typedef void (*FLMEventHandler)(void *self, void *sender);

/// Registers a hook to install when FLEngine loads (or immediately if it already has).
/// `cls` may be nil only if the method name exists in exactly one class.
/// `original` receives FL's own implementation; call it from the replacement.
/// NO only when the method is already hooked; a hook the map can't place is refused in the log when it is installed.
BOOL FLMHookMethod(NSString *method, NSString *_Nullable cls, void *replacement, void *_Nullable *_Nullable original);

/// YES once the map matched the running FL build and engine file.
BOOL FLMHooksReady(void);

/// Why hooks are off (nil when ready), for the Mods menu and the run-state file.
NSString *_Nullable FLMHooksProblem(void);

/// FL's own code address of a published method (NULL if unknown or ambiguous without `cls`).
void *_Nullable FLMResolve(NSString *method, NSString *_Nullable cls);

/// FLEngine image base (NULL until it loads).
const void *_Nullable FLMEngineBase(void);

/// Form instances captured from their FormCreate (NULL until created). Classes tracked:
/// TFruityLoopsMainForm, TFXForm.
void *_Nullable FLMFormInstance(NSString *cls);

// MacVcl, FL's UI layer, gives every FL control an NSView whose fWrapper ivar is the control's handle
// (anchor control_handle) and whose fData names it "<class>:<name>". Main thread only.

/// The view of a Pascal control object, searched in NSApp's windows; nil when none shows it.
NSView *_Nullable FLMControlView(void *_Nullable control);
/// The Pascal object behind one of FL's views, NULL for a view that isn't FL's.
void *_Nullable FLMViewControl(NSView *_Nullable view);
/// The view's "<class>:<name>", "" for a view that isn't FL's.
NSString *FLMControlName(NSView *_Nullable view);

/// Runs `block` right after FLEngine loads and the map and anchors are checked (on the loading
/// thread, before FL creates its forms), or at once when it already has. Register from the constructor. A block
/// registered while a mod starts is that mod's: while it runs the run state's phase is "loading:<id>", so a start that
/// dies there names the mod; "running" after the last one.
void FLMHooksOnEngineLoaded(dispatch_block_t block);
/// The loader, around a mod's start: blocks registered from now on are `modId`'s; nil after the start.
void FLMHooksSetOwner(NSString *_Nullable modId);
/// Drops a mod's engine-loaded blocks, for a mod whose start failed: they never run.
void FLMHooksDropOwner(NSString *modId);

/// FL quits: its main form is being destroyed (FormDestroy, the path FL's own quit takes). FLMFLQuits is posted on the
/// main thread first: stop timers and forget FL's objects. FLMQuitting is YES from then on.
extern NSString *const FLMFLQuits;
/// YES once FLMFLQuits was posted.
BOOL FLMQuitting(void);
/// Posts FLMFLQuits once, as the FormDestroy hook does; tests call it directly (no FL form there).
void FLMQuit(void);

/// Registers the platform's own hooks (the two FormCreate captures and the main form's FormDestroy) and starts watching
/// for FLEngine to load. Call from the constructor; a second call does nothing.
void FLMHooksStart(void);

NS_ASSUME_NONNULL_END
