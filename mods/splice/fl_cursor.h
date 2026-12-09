// FL's cursor kept off the plug-in's view. FL sets every cursor through one pointer in its engine to MacVcl's
// MVCursorActivate. While `inside` says the mouse is over the plug-in's view, the cursor FL asks for is kept and not
// set, so the plug-in alone sets the cursor there; anywhere else FL's call goes through unchanged. Main thread.
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Puts the filter into FL's pointer `slot` (the anchor splice_mv_cursor_activate); `inside` is kept and asked at every
/// cursor FL sets. NO, and nothing changed, when `slot` is NULL or doesn't hold a function named MVCursorActivate. Once
/// the filter is in, YES and nothing changes.
BOOL FLMSPLCursorInstall(void *_Nullable *_Nullable slot, BOOL (^inside)(void));
/// The mouse left the view, or the view hid: FL's cursor again, whatever the plug-in left.
void FLMSPLCursorLeft(void);
/// FL quits: its pointer holds MacVcl's function again.
void FLMSPLCursorRemove(void);

NS_ASSUME_NONNULL_END
