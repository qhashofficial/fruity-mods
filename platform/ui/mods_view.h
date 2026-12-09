// The content view of the mods window (Mods > Settings…), in FL's dark look.
#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

/// A title bar, the list of mods on the left (each with its version, its state and, for the loader's mods, an on/off
/// switch) and the selected mod's settings page on the right, built from its FLMSettingRows. No settings or loader
/// access: the window (settings_window.m) feeds it and runs its callbacks. Main thread only.
///
/// Its parts are subviews with these identifiers, for tests: title, close, mod.<id> (accessibilityValue: the state),
/// switch.<id>, page.title, page.version, page.state, page.description, page.message (a page without rows); per row
/// label.<key>, help.<key> and the control: <key> (a bool's box, a text field, a color well) or <key>=<value> (a
/// choice's options). A box's and an option's accessibilityValue is @YES while on; accessibilityPerformPress clicks a
/// part.
@interface FLMModsView : NSView
@property (copy, nullable) void (^onSelect)(NSString *mod);            ///< a mod's row in the list was clicked
@property (copy, nullable) void (^onSwitch)(NSString *mod);            ///< a mod's on/off switch was clicked
/// A control set its row's setting (a bool arrives as true/false).
@property (copy, nullable) void (^onChange)(NSString *key, id value);
@property (copy, nullable) dispatch_block_t onClose;                   ///< the title bar's close button
/// The window's size for these mods (as showMods: takes them) and every page's rows: fixed, so it never jumps.
+ (NSSize)sizeForMods:(NSArray<NSDictionary *> *)mods pages:(NSArray<NSArray<NSDictionary *> *> *)pages;
/// mods: {id, name, version, description, state ("on", "off", "refused: <why>", "failed: <why>", "needs restart"),
/// running, on?}; with "on" the row has a switch showing it. rows: the selected mod's FLMSettingRows; values: their
/// keys' values (a row without one shows its default). Rebuilds both sides; a field being edited is saved first.
- (void)showMods:(NSArray<NSDictionary *> *)mods selected:(NSString *)selected rows:(NSArray<NSDictionary *> *)rows
          values:(NSDictionary *)values;
/// Shows `values` in the page's controls in place; a field being edited keeps its text.
- (void)setValues:(NSDictionary *)values;
@end

NS_ASSUME_NONNULL_END
