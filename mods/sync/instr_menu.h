// FL's own Add instrument menu for one Playlist track: "Last used" and "Copy with preset" are inserted above FL's items
// for that popup only; whatever is picked lands on the track through the step (instrument.h). Main thread only.
#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

/// The menu at a screen point (Cocoa's) for track `track`. Modal: returns once the menu is closed.
void FLMInstrumentMenuShow(int track, NSPoint screen);
/// Hooks FL's AddInstrumentMenuPopup (call from FLMSyncMain) and its Add instrument function (engine loaded);
/// registers the command add_instrument (the menu at the mouse for the track-menu target, else the first selected
/// track) and FL's track-menu item "Add instrument…" (Sync mode).
void FLMInstrumentMenuStart(void);
/// A popup menu of the mod's own, of FL's own class (TQuickPopupMenu), at a screen point: rows @[caption, command] or
/// @[@"-"]; a click runs the registered command for `track` once the menu is closed. Modal.
void FLMCommandPopupShow(NSArray<NSArray<NSString *> *> *rows, int track, NSPoint screen);
/// Dev: the captions inserted at the last popup, and whether the last pick came inside the popup call.
NSDictionary *FLMInstrumentMenuState(void);

/// Dev: FL's "Add audio track" clicked in the menu shown for `track`.
void FLMInstrumentMenuAudioDev(int track);

NS_ASSUME_NONNULL_END
