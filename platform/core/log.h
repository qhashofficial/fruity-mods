// The log file the platform and the mods write: fruitymods.log in the log folder.
#import <Foundation/Foundation.h>

/// Appends a timestamped line to <FLMLogDir()>/fruitymods.log (paths.h). Past 2 MB fruitymods.log becomes
/// fruitymods.log.1 (the older one goes) and a new fruitymods.log starts. Safe from any thread.
void FLMLog(NSString *fmt, ...) NS_FORMAT_FUNCTION(1, 2);

/// The same for lines written per event, click or refresh: only with the setting log_level "debug", or with
/// FLMODS_DEV=1.
void FLMLogDebug(NSString *fmt, ...) NS_FORMAT_FUNCTION(1, 2);
/// Turns FLMLogDebug's lines on or off; the settings call it with whether log_level is "debug". Safe from any thread.
void FLMLogSetDebug(BOOL on);
