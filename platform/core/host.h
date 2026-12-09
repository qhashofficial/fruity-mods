// The public SDK's host table (sdk/include/fruitymods.h) over the platform's services: one FMHost per mod.
#import <Foundation/Foundation.h>
#import "fruitymods.h"

NS_ASSUME_NONNULL_BEGIN

/// The mod's table: its commands are "<id>.<name>", its menu items go to the section named like the mod, its settings
/// keys must start with "<id>.", its log lines carry "[id]", its anchors resolve as "<id>.<name>" first. The platform
/// owns it and it lives as long as FL. capabilities: the manifest's, for has() and the raw and paint calls.
const FMHost *FLMHostMake(NSString *modId, NSString *modDir, NSString *flBuild, NSArray<NSString *> *capabilities);

NS_ASSUME_NONNULL_END
