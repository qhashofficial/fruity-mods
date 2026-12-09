// The settings FL and the manager app share (settings.json), and the rows of the mods window's pages.
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// The settings: <FLMSupportDir()>/settings.json (paths.h). Values are the schemas' defaults (FLMSettingsAddSchema)
/// overlaid by the file's values of the same type; keys nobody declares are kept; a file that isn't a JSON object
/// becomes settings.json.bad. FL and another program (the manager app) both write it: every write is read-merge-write
/// under a lock on settings.json.lock, atomic; a write by the other program is read again at once and its changed keys
/// posted. Main thread only.
@interface FLMSettings : NSObject
/// The one instance; the first call reads the file. Nothing is written until a setting changes (a default stays the
/// schema's).
+ (instancetype)shared;
/// Every setting's value: the defaults overlaid by the file's.
- (NSDictionary *)all;
/// Sets one key in the file (the other keys as the file has them now); value must be JSON (string, number, bool,
/// array, dictionary), else it is logged and dropped; setting the same value does nothing.
- (void)setSetting:(id)value forKey:(NSString *)key;
/// Sets one key from its value in the file as it is now, under the file's lock: another program's change made a moment
/// ago is the one changed (a list FL and the app both edit, mods.disabled).
- (void)updateSetting:(NSString *)key with:(id _Nullable (^)(id _Nullable current))change;
/// Reads the file again now (the folder watcher's call); a missing or broken file keeps the last good values.
- (void)reload;
@end

/// Posted (object: the key) after a key's value changed: set here, or by another program.
extern NSString *const FLMSettingsChanged;

/// A row on a page of the mods window (Mods > Settings…), for the platform or any mod: the window is built from these
/// rows, in registration order. group: "platform" or the mod's id (its page). key: the settings.json key the row shows
/// and sets; "name/entry" is an entry of a dictionary setting (shortcuts/create_bus). kind: @"bool", @"text", @"color"
/// ("#RRGGBB"), a choice @[@[value, label], …], @"section" (a heading over the rows after it; key unused) or @"button"
/// (default {title, run}). defaultValue: what the row shows while settings.json has no value of its type. help: one
/// line under the label. A change saves the file and posts FLMSettingsChanged, as setSetting:forKey: does. Main thread.
void FLMSettingRegister(NSString *group, NSString *_Nullable key, NSString *label, id kind, id _Nullable defaultValue,
                        NSString *_Nullable help);
/// The rows of page `group` as {group, key, label, kind, default?, help}, in registration order.
NSArray<NSDictionary *> *FLMSettingRows(NSString *group);
/// Drops page `group`'s rows, for a mod whose start failed: it gets no page.
void FLMSettingRowsRemove(NSString *group);
/// A manifest's "settings" (sdk/docs/manifest.md): rows {key, label, type, default, help, options, command, title};
/// type bool, text, color, choice (options), shortcut (key shortcuts/<command>), section, action (a button running
/// command), hidden (a default without a row). Each default is the value while the file has none of its type; the rows
/// but hidden make the page `group`.
void FLMSettingsAddSchema(NSString *group, NSArray<NSDictionary *> *rows);

/// Shows the mods window (a single instance): the mods with their state and on/off switch, and each one's settings
/// page.
void FLMSettingsWindowShow(void);

NS_ASSUME_NONNULL_END
