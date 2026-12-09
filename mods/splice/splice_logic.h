// The Splice mod's decisions as pure functions: no FL, no AppKit, no audio. Everything the rest decides is decided here
// (tests/logic.m).
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// What the shortcut does: SPLICE not the current tab, or the Browser hidden: Show; shown with the keyboard elsewhere:
/// Focus; shown with the keyboard in Splice: Back.
typedef NS_ENUM(int, FLMSPLOpenAction) { FLMSPLOpenShow, FLMSPLOpenFocus, FLMSPLOpenBack };
/// The shortcut's action for the tab, the Browser and the keyboard as they are now.
FLMSPLOpenAction FLMSPLOpenDecision(BOOL tabCurrent, BOOL browserVisible, BOOL keyboardInside);

/// The plug-in's state: Idle (not loaded), Loading, Ready, Missing (not installed), Failed (could not be loaded),
/// Guarded (the last load didn't finish: nothing loads until the user says so), Unloaded (let go after its time on
/// other tabs).
typedef NS_ENUM(int, FLMSPLState) { FLMSPLIdle, FLMSPLLoading, FLMSPLReady, FLMSPLMissing, FLMSPLFailed, FLMSPLGuarded, FLMSPLUnloaded };
/// What the status box says about `state` ("" for nothing); `status` is the error code shown for Failed.
NSString *FLMSPLStatusText(FLMSPLState state, int status);
/// The title of the status box's one action for `state` (nil for none).
NSString *_Nullable FLMSPLStatusAction(FLMSPLState state, BOOL spliceAppInstalled);

/// FL's position made one running position while it plays: a jump back (FL looping its song or pattern, or the position
/// moved) adds the jumped length to `offset`, rounded to the nearest whole beat, or one beat more where that would take
/// the position below `lastTicks`: the plug-in sees a position that doesn't fall back at a loop (its previews don't
/// start again) and whose beat is FL's beat. `expected` = how far FL ran since `lastTicks` (ticks). Stopped, or just
/// started: 0 (FL's own position).
double FLMSPLTicksOffset(double offset, double lastTicks, double ticks, double expected, int ppq, BOOL playing, BOOL wasPlaying);

/// FL's audio thread (plain C, no allocation): the largest sample of two channels, sign aside (infinite when any sample
/// is NaN or infinite).
float FLMSPLPeak(const float *left, const float *right, int frames);
/// FL's audio thread (plain C, no allocation): `frames` of two channels added to an interleaved stereo buffer of FL's
/// at `gain`.
void FLMSPLMixAdd(float *interleaved, const float *left, const float *right, int frames, float gain);

/// FL's audio thread (plain C): `frames` of an interleaved stereo buffer of FL's into two channels.
void FLMSPLSplit(const float *interleaved, float *left, float *right, int frames);

/// Search with Sound: when Splice's Listener is hosted, from the setting splice.listener. Ask: from the user's request
/// until the capture it was for is over (FL stopped after a bar or more, or 34 beats played: Splice's 8 bars of 4/4 and
/// two beats' margin), or the request again. Tab: while the SPLICE tab is shown in a Browser that is. Both let go
/// FLMSPLListenHold seconds after the last reason to stay (a run only keeps it while FL's position moves).
typedef NS_ENUM(int, FLMSPLListenMode) { FLMSPLListenOff, FLMSPLListenAsk, FLMSPLListenTab };
/// The mode of a splice.listener value: off, ask, tab; anything else: ask.
FLMSPLListenMode FLMSPLListenModeOf(NSString *_Nullable setting);
/// Seconds the Listener stays hosted after the last reason to stay.
extern const double FLMSPLListenHold;
/// FLMSPLListenStep's state from one step to the next: zeroed to start; main thread.
typedef struct { BOOL on, wasPlaying, fresh; double busyAt, lastRan; } FLMSPLListen;
/// FL's runs as the hook measures them, in beats FL played forward: the current one (the last one while FL is stopped),
/// and the one before it (for a stop and a start between two steps).
typedef struct { double beats, before; } FLMSPLRunLength;
/// One step, twice a second and at a request (`asked`). `started`: FL started playing since the last step (counted on
/// FL's audio thread, so a stop and a start between two steps are seen; a start seen in the request's own step came
/// before the Listener). `run`: FL's runs from the hook. Returns whether the Listener is hosted now; `*mute` = Splice's
/// previews stay out of FL's mixer now (Ask only: from the request until its capture is over, but not during a run that
/// was already playing at the request).
BOOL FLMSPLListenStep(FLMSPLListen *s, FLMSPLListenMode mode, BOOL asked, BOOL tabShown, BOOL playing, BOOL started, FLMSPLRunLength run,
                      double now, BOOL *mute);

/// FLMSPLRunBeat's state from one chunk to the next: one, zeroed to start, lives on the audio thread.
typedef struct { double offset, lastTicks, lastRan; BOOL wasPlaying; } FLMSPLRun;
/// The beat the plug-in is told for a chunk FL mixes: FL's exact position (`ticks`), made one running position while FL
/// plays (FLMSPLTicksOffset at a jump back; how far FL ran in the last chunk comes from its frames, tempo and rate).
/// Stopped: FL's own position. 0 when `ppq` isn't positive.
double FLMSPLRunBeat(FLMSPLRun *run, double ticks, int frames, int ppq, double bpm, double rate, BOOL playing);

/// The tab's icon, a glyph of FL's icon font, from the setting splice.tab_icon: cart, box, wave; logo (Splice's mark,
/// tab_logo) and anything unknown: cart, FL's glyph under the mark.
int FLMSPLIconGlyph(NSString *_Nullable setting);
/// Whether splice.tab_icon is "logo": Splice's own mark (tab_logo).
BOOL FLMSPLIconIsLogo(NSString *_Nullable setting);

/// "Unload when hidden for" (splice.unload_after: never, 5, 30 minutes): YES once the tab has been hidden that long.
BOOL FLMSPLShouldUnload(double minutesHidden, NSString *_Nullable setting);

/// The frame of a view in the plug-in's chain (its view, the views between, its page) for the area: the plug-in's view
/// and its page take the area at the top left; a view `between` (JUCE's own) takes the area's height and is never made
/// narrower than it is, so the Browser narrowing doesn't resize it (JUCE answers that resize by putting the page back
/// to its editor's size, which WebKit then lays the page out to first).
NSRect FLMSPLChainFrame(NSRect current, NSSize area, BOOL between);

NS_ASSUME_NONNULL_END
