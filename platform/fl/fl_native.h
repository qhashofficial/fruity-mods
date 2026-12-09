// FL's own functions behind FL's script API calls and its track and mixer menu handlers, called in-process: nothing
// drives FL from outside. Each does what its script command or menu click does, with FL's same history entries and
// repaint; NO / nil / -1 when an anchor is missing or FL isn't ready (where the script API answers "Operation unsafe at
// current time"). Main thread only.
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// ---- mixer routing (mixer.getRouteSendActive, setRouteTo, afterRoutingChanged) ----
/// YES when mixer track `src` sends to `dst`.
BOOL FLMNativeRouteActive(int src, int dst);
/// The tracks `src` sends to.
NSArray<NSNumber *> *_Nullable FLMNativeRoutes(int src);
/// The tracks that send to `dst`.
NSArray<NSNumber *> *_Nullable FLMNativeInputs(int dst);
/// The route from `src` to `dst` on or off: one FL entry "mixer track(s) routing"; FL asks "Disable routing?" itself
/// when a plugin uses the route (then NO). refresh NO leaves FLMNativeRoutingChanged to the caller (one refresh for
/// several routes).
BOOL FLMNativeRoute(int src, int dst, BOOL on, BOOL refresh);
/// FL's refresh after routing changes (mixer.afterRoutingChanged).
void FLMNativeRoutingChanged(void);
/// Each child sending to `from` sends to `to` instead (the new route first, so it is never silent); the children that
/// didn't send to `from` are returned, untouched. nil when unavailable or a route failed.
NSArray<NSNumber *> *_Nullable FLMNativeReroute(NSArray<NSNumber *> *children, int from, int to);

// ---- channels and patterns ----
/// The channel routed to mixer track `mixer`, as channels.setTargetFxTrack(channel, mixer, global index) does it.
BOOL FLMNativeChannelRoute(int channel, int mixer);
/// The channel's {name, color (BGR), mixer}.
NSDictionary *_Nullable FLMNativeChannelInfo(int channel);
/// The pattern's name, as patterns.getPatternName gives it.
NSString *_Nullable FLMNativePatternName(int pattern);

// ---- mixer tracks and effect slots ----
/// The mixer track as a dictionary: i, name (FL's own), color (BGR as shown), vol, pan, ss, db (null at -inf), dock,
/// routes (all of them), slots (`slots` of them, 10 when below 1: null or {name as FL's mixer shows it, on}).
NSDictionary *_Nullable FLMNativeMixerTrack(int track, int slots);
/// The slot's plug-in name (plugins.getPluginName), "" for an empty slot.
NSString *_Nullable FLMNativeSlotName(int track, int slot);
/// YES when a plug-in is in that slot.
BOOL FLMNativeSlotLoaded(int track, int slot);
/// FL's own "safe now" state: not recording, no modal step running.
BOOL FLMNativeSafe(void);
/// The slot's switch on or off, with FL's "knob tweak" entry.
BOOL FLMNativeSlotEnable(int track, int slot, BOOL on);
/// Shows the slot plug-in's editor.
BOOL FLMNativeSlotOpen(int track, int slot);
/// FL's mixer window shown, `track` its current track.
BOOL FLMNativeShowMixer(int track);

// ---- events, hint bar, transport ----
/// The event's {name, text}: its name and its value as FL writes it now.
NSDictionary *_Nullable FLMNativeEventText(uint32_t event);
/// Shows `text` in FL's hint bar.
BOOL FLMNativeHint(NSString *text);
/// The hint bar's text.
NSString *_Nullable FLMNativeHintText(void);
/// FL's transport: "start", "stop", or "locate" (the song position to `seconds`). NO for any other action.
BOOL FLMNativeTransport(NSString *action, double seconds);
/// 1 playing, 0 stopped, -1 unknown.
int FLMNativePlaying(void);

// ---- the track menu's and the mixer menu's handlers, without a menu item ----
/// EEPLTrackInsMenuClick: a track inserted above `track`.
BOOL FLMNativeInsertTrack(int track);
/// EEPLTrackLinkMenuClick: first..last grouped with above, or ungrouped.
BOOL FLMNativeGroup(int first, int last, BOOL group);
/// EEPLTrackUpMenuClick: -1 up, +1 down.
BOOL FLMNativeMoveTrack(int track, int direction);
/// TFXForm.DockToLMenuClick for that one track: "left", "middle", "right".
BOOL FLMNativeDock(int track, NSString *side);

/// Hooks FL's own "mixer track changed" broadcast to its controllers (what calls the script's OnDirtyMixerTrack, and
/// sets the mixer-controls flag its OnRefresh gets): FLMMixerDirty (userInfo "tracks": the mixer tracks, -1 for every
/// track) and FLMControlsDirty are posted on the main thread, once per run-loop turn, script or not. Call once FLEngine
/// is loaded. NO when the hook failed.
BOOL FLMNativeStart(void);
/// Posted when FL marked mixer tracks changed; userInfo "tracks".
extern NSString *const FLMMixerDirty;
/// Posted with FLMMixerDirty: FL set its mixer-controls flag in the same call.
extern NSString *const FLMControlsDirty;

/// Dev: native_<name> for each function above ({"result", "us"}), script_timed ({"script": {…}} -> {"result",
/// "error", "us"}: a script command's round trip measured in the mod). FLMODS_DEV=1 only.
void FLMNativeDevStart(void);

NS_ASSUME_NONNULL_END
