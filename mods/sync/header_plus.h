// The + in the top-right corner of every Playlist track header: drawn inside FL's own paint of the header column with
// FL's functions, in the theme's text color; a click selects the track and opens FL's Add instrument menu for it
// (instr_menu.h); a right-click opens a menu of the mod's own with Add sync / unsync track and Duplicate track with
// clips / (empty). Its presses come through FL's own header mouse handlers (track_drag.m hands them here first). Only
// in Sync mode with the setting sync.add_button. Main thread only.
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// The paint observer and the setting's repaint; call once from FLMSyncMain.
void FLMHeaderPlusStart(void);
/// A press, with FL's header mouse handler's arguments (the header panel's pixels, FL's button and shift bits). YES:
/// the + took it and FL's handler must not run.
BOOL FLMHeaderPlusMouseDown(void *panel, int button, uint32_t shift, int x, int y);
/// A release, with the same arguments. YES: it ends a press on the + and FL's handler must not run.
BOOL FLMHeaderPlusMouseUp(int button, uint32_t shift, int x, int y);
/// A move without a press: the + under the mouse lit, its hint in FL's hint bar.
void FLMHeaderPlusHover(int x, int y);
/// Dev: {"plus": {track: [x, y, w, h] in the Playlist window's points, origin top left}, "hover", "pressed"} for the
/// tracks in view.
NSDictionary *FLMHeaderPlusState(void);

NS_ASSUME_NONNULL_END
