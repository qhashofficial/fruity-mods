// The one place that knows where Fruity Mods keeps its files. The environment names them for tests and dev runs.
// The defaults (the user's real folders) hold only inside FL itself, an app bundle's OsxFL: anywhere else (a test, the
// fake FL, a tool) an unset variable stops the process with a message, so nothing but FL can reach the real folders.
#import <Foundation/Foundation.h>

/// $FLMODS_SUPPORT_DIR, else ~/Library/Application Support/Fruity Mods. Outside FL an unset variable exits (status 70).
NSString *FLMSupportDir(void);
/// $FLMODS_LOG_DIR, else ~/Library/Logs/Fruity Mods; outside FL the same exit.
NSString *FLMLogDir(void);
/// The folder of the loaded platform dylib (dladdr); FLMSupportDir() when dladdr can't tell.
NSString *FLMPlatformDir(void);
/// <support>/data/<id>, created on first use.
NSString *FLMModDataDir(NSString *modId);
