// Control-key shortcuts: FL on macOS uses Command and Option, Control is nearly free. The shortcuts
// live in settings[@"shortcuts"], command -> text such as "ctrl+shift+g".
#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

/// "ctrl+shift+g" -> @{@"mods": @(NSEventModifierFlagControl | NSEventModifierFlagShift), @"key": @"g"}.
/// nil unless the text starts with "ctrl+" and names one key (one character), optionally after "shift+".
NSDictionary *_Nullable FLMShortcutParse(NSString *_Nullable text);

/// YES when keyDown is that key with exactly Control (+ Shift when the shortcut names it): no Command, no Option.
BOOL FLMShortcutMatches(NSString *_Nullable text, NSEvent *keyDown);

/// Local keyDown monitor (it sees only keys sent to FL itself): a key matching the shortcut of a registered command
/// (commands.h; in registration order when two share a key) runs it on the main thread and is swallowed; a held key's
/// repeats are swallowed without running it again. Keys go on to FL as usual while a modal window is up, while a text
/// view or one of FL's own text fields has the keyboard, and for a shortcut naming no registered command. Started by
/// the first FLMCommandRegister; a later call does nothing.
void FLMKeysStart(void);

NS_ASSUME_NONNULL_END
