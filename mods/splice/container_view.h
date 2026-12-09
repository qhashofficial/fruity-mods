// The view around the plug-in's view in FL's panel, and the keyboard kept out of it while FL changes its views. Pure
// AppKit: knows nothing of FL.
#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

/// The mod's view in FL's panel, around the plug-in's view. It fills the panel, cut to the panel's own superview (FL's
/// Browser form), in the same call that changes either frame, clips everything in it and reports its size changes; it
/// reports the mouse entering and leaving; and a key the plug-in sends to its host (Splice's page: Space and Backspace)
/// goes to the host's window the way FL's own plug-in windows pass theirs.
@interface FLMSPLContainer : NSView
@property (copy, nullable) void (^onResize)(void);  ///< its size changed: the plug-in's views are laid out in this call
@property (copy, nullable) void (^onMouseOver)(BOOL inside);  ///< the mouse entered (YES) or left (NO)
/// Its superview's bounds cut to that view's superview's; done by itself on every frame change of either.
- (void)fit;
/// Whether `event` is a key event the plug-in made for its host, not the one AppKit is delivering (a real key the page
/// left unused).
- (BOOL)fromPlugin:(NSEvent *)event;
@end

/// Runs `change` (FL bringing its panel to the front adds the panel's view to the window again, and JUCE's view takes
/// the keyboard when it enters a window) and gives the keyboard back to where it was if the change moved it into
/// `container`. A keyboard already in `container` stays. No container: the change just runs.
void FLMSPLKeepKeyboardOut(NSView *_Nullable container, void (^change)(void));

NS_ASSUME_NONNULL_END
