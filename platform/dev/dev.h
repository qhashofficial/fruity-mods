// Dev command channel (FLMODS_DEV=1 only): named commands the development tools run inside FL on its main thread,
// through +[FLMDev run:reply:], next to the script bridge (bridge.h).
#import <Foundation/Foundation.h>
#import "bridge.h"

NS_ASSUME_NONNULL_BEGIN

/// A dev command: `args` is the whole request ({"cmd": …, …}); the handler answers through `reply` once.
typedef void (^FLMDevHandler)(NSDictionary *args, FLMReply reply);

/// Registers `cmd`, replacing a command of the same name. No-op without FLMODS_DEV=1.
void FLMDevRegister(NSString *cmd, FLMDevHandler handler);

/// Registers the dev commands of dev.m. Call once from the constructor; a second call does nothing.
void FLMDevStart(void);

/// The test FL the development tools start opens nothing outside itself: NSWorkspace's URL openers drop and log every
/// link, FL's help pages and its trial's exit page included. Only with both FLMODS_DEV=1 and FLMODS_INSTANCE=dev
/// (that instance's environment); otherwise changes nothing and returns NO. Call once from the constructor.
BOOL FLMDevKeepLinksClosed(void);

/// The entry points the development tools call in FL's process.
@interface FLMDev : NSObject
/// Runs one request; an unknown command gets the error "unknown dev command: <cmd>", a command that throws the
/// exception's name and reason. Main thread.
+ (void)run:(NSDictionary *)cmd reply:(FLMReply)reply;
/// A reply block of the platform's own that fills `box` ("result", "error", then "done") on the main thread. The dev
/// tools pass it instead of a block of theirs: Frida frees its blocks when its session ends, also while the platform
/// still holds one for a request that is waiting, and a reply arriving then would crash FL in objc_retain.
+ (FLMReply)mailbox:(NSMutableDictionary *)box;
@end

NS_ASSUME_NONNULL_END
