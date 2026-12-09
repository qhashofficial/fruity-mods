// The command registry: what the Mods menu, FL's track menu, the shortcuts and a mod's own controls run, by name.
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Registers `run` as the command `name`, with `hint` for FL's hint bar. `run` gets the track-menu target, 0 otherwise.
/// A name registered again replaces the earlier command. The first registration starts the key monitor (keys.h). Main
/// thread, or the constructor.
void FLMCommandRegister(NSString *name, NSString *hint, void (^run)(int track));
/// Runs the command `name` with `track`, at once on the calling thread. NO, with a log line, when no such command
/// exists.
BOOL FLMCommandRun(NSString *name, int track);
/// The command's hint, "" for an unknown one.
NSString *FLMCommandHint(NSString *name);
/// Every registered name, in registration order.
NSArray<NSString *> *FLMCommandNames(void);
/// Forgets a command, for a mod whose start failed: its menu items and shortcuts then run nothing.
void FLMCommandRemove(NSString *name);

NS_ASSUME_NONNULL_END
