// Mods: folders <dir>/<id>/ with a manifest mod.json (sdk/docs/manifest.md) and the dylib it names, started from the
// platform's constructor through `int fm_mod_main(const FMHost *)` (sdk/include/fruitymods.h).
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Pure: why the mod with `manifest` (nil: none or unreadable) in `folder` can't load here, or nil. The gate's checks
/// before the dylib opens, in order: the manifest, the id and its folder, turned off, the API, the platform version,
/// the internal ABI, the FL build, the dependencies; with the texts the user sees (the manager app tells the same:
/// tests/shared_cases.json). abi: the platform's "major.minor"; internalABI: the platform's header hash; loaded: the
/// ids started before it.
NSString *_Nullable FLMModRefusal(id _Nullable manifest, NSString *folder, NSString *flBuild, NSArray<NSString *> *disabled,
                                  NSSet<NSString *> *loaded, NSString *platformVersion, NSString *abi, NSString *internalABI);

/// Gates and starts every mod under `dir`: dependencies first, then the manifest's `order` (default 100), then id.
/// Before a mod's entry its settings schema, its anchors (<mod>/anchors) and the services its capabilities name are in
/// place. A mod that can't start never stops the others; one whose fm_mod_main returns non-zero is off for the run, its
/// engine-loaded blocks, settings page and commands dropped. Returns one entry per folder: {id, name, version, state,
/// reason}; state loaded, off, refused or failed.
NSArray<NSDictionary *> *FLMModsLoad(NSString *dir, NSString *flBuild, NSArray<NSString *> *_Nullable disabled);
/// What the last FLMModsLoad returned, empty before it ran.
NSArray<NSDictionary *> *FLMModsStatus(void);

/// A mod's name, version and description for the mods window (Mods > Settings…). FLMModsLoad registers every mod whose
/// mod.json it reads, loaded or not; a module without a manifest registers itself. A later call for an id replaces the
/// earlier one. Main thread.
void FLMModInfoRegister(NSString *id, NSString *_Nullable name, NSString *_Nullable version, NSString *_Nullable description);
/// Every registered mod as {id, name, version, description}, in registration order.
NSArray<NSDictionary *> *FLMModInfos(void);

NS_ASSUME_NONNULL_END
