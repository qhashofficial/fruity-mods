// FL's plugin database (the user's own, under the FL home) as the ARA mod reads it: which entries are ARA plug-ins,
// found without loading anything. Any thread; file reads only.
#import <Foundation/Foundation.h>
#import "ara_plug.h"

NS_ASSUME_NONNULL_BEGIN

/// The ARA-capable effects in FL's plugin database, by their database names: first the VST3s (modules FL loaded with
/// ARA's factory class, remembered in `cacheFile`, or listing that class in their moduleinfo.json), then the Audio
/// Units whose component the system tags "ARA". Marks them for FLMARAPreferredFile.
NSArray<NSString *> *FLMARADatabasePlugins(NSString *cacheFile);
/// The VST3 entries of FL's plugin database: database name → module path.
NSDictionary<NSString *, NSString *> *FLMARADatabaseModules(void);
/// Adds `module` to the modules known to offer ARA's factory class, kept in `cacheFile`.
void FLMARARememberModule(NSString *module, NSString *cacheFile);

/// The preset file of the database entry `name` in the format's folder (Installed/Effects/VST3 or AudioUnit); nil
/// when there is none. FL's own lookup by name takes one of two entries of the same name (Melodyne is both).
NSString *_Nullable FLMARADatabaseFile(NSString *name, FLMARAFormat format);
/// The entry's file in the format the setting `ara.format` prefers, else in the other, of the formats known as ARA
/// for that name (the scan, FL's loads); nil when there is none.
NSString *_Nullable FLMARAPreferredFile(NSString *name);
/// Records that these names' entries of `format` are ARA plug-ins.
void FLMARADatabaseMarkARA(NSArray<NSString *> *names, FLMARAFormat format);

NS_ASSUME_NONNULL_END
