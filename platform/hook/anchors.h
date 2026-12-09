// Non-published FLEngine addresses (functions, globals) and field offsets from the checked-in anchors files of the
// exact running FL build: the platform's anchors/<build>.json and each mod's (docs/dev/anchors.md). Every function
// anchor carries a byte signature; an anchor whose bytes don't match, or a file whose engine sha256 doesn't match, is
// unavailable.
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Loads and verifies the anchors once FLEngine is loaded (called by hooks.m with the engine base).
void FLMAnchorsLoad(const void *engineBase, NSString *enginePath, NSString *engineSha256);

/// A mod's anchors folder: <dir>/<build>.json joins the table, verified the same way, when FL's engine loads (at once
/// after that). A name already in the table is refused and logged. Main thread.
void FLMAnchorsAddDir(NSString *dir);

/// Address of a verified anchor (function or global), or NULL.
void *_Nullable FLMAnchor(NSString *name);

/// Offset of a verified field anchor inside an FL object, or -1.
NSInteger FLMAnchorField(NSString *name);

/// Offsets of several field anchors by name; nil when any is missing.
NSDictionary<NSString *, NSNumber *> *_Nullable FLMAnchorFields(NSArray<NSString *> *names);

/// Why native actions are off (nil when the anchors file loaded), for the Mods menu and the run-state file.
NSString *_Nullable FLMAnchorsProblem(void);

NS_ASSUME_NONNULL_END
