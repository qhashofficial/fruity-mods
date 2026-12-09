// What is in the Browser's content area while the SPLICE tab is shown: FL's view panel (a TVectorPanel made as FL makes
// its own) over FL's tree, holding FL's status box (an FL paint box in FL's look, its one line and one action) and,
// over it, the container with the plug-in's view filling it, laid out again on every size change. Main thread.
#import <Cocoa/Cocoa.h>
#import "container_view.h"
#import "splice_logic.h"

NS_ASSUME_NONNULL_BEGIN

/// FL's view panel on the Browser form, with the status box and the container; FL's controls are made on first use.
@interface FLMSPLHostPanel : NSObject
/// `action` runs when the status box's one action is clicked.
- (instancetype)initWithAction:(void (^)(void))action;
/// Both controls over FLMSPLContentRect(); creates them on first use, and tries again while FL hasn't made the panel's
/// view yet.
- (void)place;
/// FL's SetVisible of the panel.
- (void)setShown:(BOOL)shown;
/// What the status box says (FLMSPLStatusText, FLMSPLStatusAction).
- (void)setState:(FLMSPLState)state status:(int)status;
/// The unit's view into the container; nil takes it out.
- (void)setView:(nullable NSView *)view;
@property (readonly) NSSize viewSize;                     ///< the unit's view's own size, points; zero without one
@property (readonly, nullable) FLMSPLContainer *container;  ///< the mod's view in FL's panel
/// Whether the window's first responder is in the container.
- (BOOL)keyboardInside;
/// Whether the plug-in's view is visible in the window and the mouse is in the container now, no other window above it.
- (BOOL)mouseOver;
@property (copy, nullable) void (^mouseLeft)(void);      ///< the mouse left the container, or the panel hid
/// First responder: the plug-in's web view. NO: done once its view is in place.
- (BOOL)focus;
/// The keyboard back to FL's window if it is in the container; no focus pending.
- (void)releaseKeyboard;
/// FL quits: forget FL's controls (FL frees them with its form); nothing is made again.
- (void)drop;
@end

NS_ASSUME_NONNULL_END
