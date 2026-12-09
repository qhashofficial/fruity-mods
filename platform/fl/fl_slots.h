// FL's own functions of an effect slot (its mixer's slot list, the right side of its Mixer window) for any strip: each
// that acts through FL's slot list makes the strip FL's current mixer track first, as a click in FL's mixer does, and
// leaves FL's own history entry.
// Slots 0…24; points are screen points (Cocoa's); FL's menus and dialogs are modal: they return once closed. NO / -1 /
// an error text: unavailable (an anchor missing, FL busy, no such slot). Main thread only.
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// YES when a plug-in is loaded in that slot.
BOOL FLMSlotLoaded(int track, int slot);
/// FL's slot menu, popped for FL's own arrow button of that row, so it is the whole menu FL's mixer shows (Move
/// up/down, View editor …); `list`: opened on its plug-in list, as FL's click on an empty slot opens it.
BOOL FLMSlotMenu(int track, int slot, NSPoint at, BOOL list);
/// FL's plug-in picker for the slot (a right click on it).
BOOL FLMSlotPicker(int track, int slot);
/// FL's "more plug-ins" menu (a middle click on it).
BOOL FLMSlotMore(int track, int slot);
/// A loaded slot's editor shown or hidden (FL's click on its name).
BOOL FLMSlotToggleEditor(int track, int slot);
/// 1 when the slot's editor shows, 0 when not, -1 when unknown.
int FLMSlotEditorShown(int track, int slot);
/// FL's name, colour and icon dialog of the slot's plug-in, at `at`.
BOOL FLMSlotRename(int track, int slot, NSPoint at);
/// The slot's switch ("knob tweak (Mute / solo)"); empty slots too. FL's current mixer track stays as it is.
BOOL FLMSlotEnable(int track, int slot, BOOL on);
/// FL's solo of a slot (Command + click on its switch).
BOOL FLMSlotSolo(int track, int slot);
/// The slot kept out of solo, or back (Shift + click on its switch).
BOOL FLMSlotLock(int track, int slot);
/// YES when the slot is kept out of solo.
BOOL FLMSlotLocked(int track, int slot);
/// The plug-in of slot `from` moved to before slot `to` (0…count; count: to the end), FL's "move effect slot" entry. NO
/// when it would stay where it is.
BOOL FLMSlotMove(int track, int from, int to);
/// FL's Shift + wheel step: the slot's plug-in (or emptiness) swapped with slot `with` (-1 and the count wrap to the
/// other end, as FL's wheel does), FL's own entry. Where it is now, -1 when unavailable.
int FLMSlotSwap(int track, int slot, int with);
/// FL's knob menu for the row's own switch (`led`) or mix knob in FL's slot list: FL's WheelMenu popped for that
/// control of FL's, as FL's right click on it pops it (FL's items, FL's Tag and value).
BOOL FLMSlotControlMenu(int track, int slot, BOOL led, NSPoint at);
/// FL's own switch (`led`) or mix knob of row `slot` of its slot list (it shows FL's current mixer track); NULL when
/// unknown.
void *_Nullable FLMSlotListControl(int slot, BOOL led);

/// FL's own test of a file for a slot: YES for an effect plug-in or an effect preset.
BOOL FLMSlotFileIsEffect(NSString *path);
/// FLMSlotDropFile's reasons: not an effect, no free slot (25 slots, all loaded), unavailable (FL busy, an anchor
/// missing).
extern NSString *const FLMSlotNotEffect, *const FLMSlotFull, *const FLMSlotUnavailable;
/// An effect file into slot `slot` as FL's drop on a slot does it ("insert effect plugin", or "replace effect plugin"
/// over a loaded one); slot -1: as FL's drop on the strip ("insert effect plugin" saved first, then the first free
/// slot, one more when none is). nil when done, else why not: FLMSlotNotEffect, FLMSlotFull or FLMSlotUnavailable.
NSString *_Nullable FLMSlotDropFile(int track, int slot, NSString *path);

NS_ASSUME_NONNULL_END
