// Volume, pan and stereo separation on the Playlist's track headers and FL's level meter in each header's strip: drawn
// inside FL's own paint of the header column with FL's own functions (fl_paint.h: FL's knob stamped, FL's meter
// routine), from FL's live geometry, so the rows are part of FL's frame: they move with FL's headers in the same frame
// (scroll, zoom, resize) and FL's windows cover them. A change of the rows' own (values, settings, undo) has FL paint
// those headers again. Rows: the tracks that have a mixer track by the header rule (Sync on: FLMTrackStrip, every track
// up to the last insert; Sync off: only Audio and Instrument tracks, on the mixer track FL links them to). The mouse
// comes through FL's own header handlers (track_drag.m hooks them). Placing and painting the rows only read FL; only a
// knob gesture writes. Main thread only.
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Starts the rows (FL's header paint observed, the dev commands registered). Call once from FLMSyncMain.
void FLMHeaderPanelStart(void);
/// Lays the rows out (geometry and values; the model only when FL's history moved).
void FLMHeaderPanelPlace(void);
/// The watcher's tick: the model read again, then laid out.
void FLMHeaderPanelTick(void);
/// YES once started while one of the settings header_knobs, track_meters or unsync_mark is on.
BOOL FLMHeaderPanelActive(void);

// FL's header mouse handlers (AUTracksPanelMouseDown/Move/Up, hooked by track_drag.m) hand their arguments here first:
// the header panel's pixels, FL's button and shift bits (fl_paint.h).

/// A press. YES: a knob took it, FL's handler must not run.
BOOL FLMHeaderPanelMouseDown(void *panel, int button, uint32_t shift, int x, int y);
/// A move. YES while a knob is held: FL's handler must not run.
BOOL FLMHeaderPanelMouseMove(uint32_t shift, int x, int y);
/// A release. YES when it ends a knob's press: FL's handler must not run.
BOOL FLMHeaderPanelMouseUp(int button, uint32_t shift, int x, int y);
/// A move without a press of the knobs': FL's hint and hover-only rows.
void FLMHeaderPanelHover(int x, int y);

NS_ASSUME_NONNULL_END
