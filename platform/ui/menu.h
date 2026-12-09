// The Mods menu in FL's menu bar, and the ways the platform tells the user something: FL's hint bar, a message box and
// a note near the mouse.
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Adds an item to the "Mods" menu in the menu bar (created on first use, kept attached when FL rebuilds its menu): one
/// section per mod in order of first use, a disabled header with the section's name over its items, then the platform's
/// items, then the version line. A title "Section/Title" puts the item in that section ("Section/-": a separator
/// there); a title without "/" is the platform's. Safe to call before NSApp exists.
/// key: a key equivalent shown next to the title, @"" for none; the Mods menu never fires items from keys (the key
/// monitor in keys.m runs shortcuts).
void FLMMenuAdd(NSString *title, NSString *key, void (^action)(void));
/// An item running a registered command (commands.h) with track 0: it shows the command's shortcut from the settings
/// (display only, the key monitor runs it), a check mark while `checked` answers YES, and the command's hint in FL's
/// hint bar while highlighted.
void FLMMenuAddCommand(NSString *title, NSString *command, BOOL (^_Nullable checked)(void));
/// Writes FL's hint bar; logs the text instead when the hint bar is unavailable.
void FLMHint(NSString *text);
/// Shows a message box without blocking the caller; the text also goes to the log as "alert: ...". Dev runs
/// (FLMODS_DEV=1) only log it.
void FLMAlert(NSString *text);
/// A short note near the mouse for about 4 s: a small dark borderless window over FL's main window that takes no
/// clicks or focus (a newer note replaces it). For outcomes the user should see without reading the hint bar.
void FLMBubble(NSString *text);

NS_ASSUME_NONNULL_END
