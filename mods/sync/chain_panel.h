// The chain panel: FLMChainView painted natively in an FL paint box (fl_paint.h) owned by and parented to FL's Playlist
// form, at the bottom of the Playlist's pattern picker column: FL lays it out with the form (FL's own layout, hooked:
// the picker is shortened above it), paints it in the form's frame under FL's windows and sends it the mouse. It shows
// the mixer channel of the selected Playlist track (followed from inside FL's own selection setters, so it switches in
// the same frame) and, always, Master. Main thread only.
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Starts following selections and mixer changes and hooks FL's Playlist layout. Call once from FLMSyncMain.
void FLMChainPanelStart(void);

/// Makes FL's paint box once the Playlist form exists and has FL lay the Playlist out when the panel's height changed.
/// Called by the watcher tick (ableton.m).
void FLMChainPanelPlace(void);

/// YES once started: the watcher (ableton.m) then keeps ticking to place the panel.
BOOL FLMChainPanelActive(void);

/// Shows Playlist track `track` (the track menu's target); selections are followed by the panel itself.
void FLMChainPanelFollow(int track);

NS_ASSUME_NONNULL_END
