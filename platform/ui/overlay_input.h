// One local event monitor for the overlays mods put over FL. Their windows ignore the mouse, so FL gets
// every click unless an overlay claims it here. Main thread only.
#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

/// Runs for every drag of a claimed press, then once with ended YES: with the release, or with event nil when the
/// release never came (FL stopped being the active app, a modal window came up, the button was found up).
typedef void (^FLMPressHandler)(NSEvent *_Nullable event, BOOL ended);

/// Adds the overlay `name`. claim(down) is asked for left and right presses (down.type tells which) outside a modal
/// window: a handler takes that press, its drags and its release, and FL sees none of them, nor another button's events
/// while it is held; nil leaves the press to FL. claim must not change anything (it also answers
/// FLMOverlayInputClaimer); one for the Playlist starts with FLMPlaylistHit (fl_geometry.h). A right press claimed over
/// a track header takes FL's track menu away. wheel(event) YES keeps a scroll event from FL. Mouse movement always
/// reaches FL. Claims are asked in the order they were added. Safe to call from the constructor.
void FLMOverlayInputAdd(NSString *name, FLMPressHandler _Nullable (^claim)(NSEvent *down), BOOL (^_Nullable wheel)(NSEvent *scroll));

/// The overlay that would take this press, nil for FL; runs no handler.
NSString *_Nullable FLMOverlayInputClaimer(NSEvent *down);
/// YES while a claimed press's handler hasn't ended.
BOOL FLMOverlayInputPressing(void);

NS_ASSUME_NONNULL_END
