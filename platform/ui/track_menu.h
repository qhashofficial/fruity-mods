// Items in the Playlist track menu (right-click on a track header), from any feature or mod.
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Installs the PLTrackMenuPopup hook; a second call does nothing. The registered items go above FL's "Group with above
/// track", in registration order. Dev: `track_menu_state {"track"}` answers what the `enabled` blocks say for it.
void FLMTrackMenuStart(void);
/// An item: `caption` with FL's & accelerators; `enabled` (nil: always) decides on every popup; a click runs `action`
/// on FL's main thread with the 1-based Playlist track the menu was opened on. `name` names it in the log and the dev
/// state. Room for 16 items; one more is refused with a log line.
void FLMTrackMenuAdd(NSString *name, NSString *caption, BOOL (^_Nullable enabled)(int track), void (^action)(int track));
/// The same for an item shown only where it applies: `visible` decides on every popup whether FL's menu shows it at all
/// (FL's own TMenuItem.SetVisible).
void FLMTrackMenuAddVisible(NSString *name, NSString *caption, BOOL (^visible)(int track), void (^action)(int track));
/// Runs after FL built its menu for Playlist track `track` (and the items above were set), on every popup.
void FLMTrackMenuOnPopup(void (^observer)(int track));

NS_ASSUME_NONNULL_END
