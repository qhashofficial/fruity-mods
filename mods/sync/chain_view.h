// The chain panel's state, paint and mouse: the parts of chain_layout.h painted natively inside FL's paint of the
// panel's FL paint box (fl_paint.h: FL's fills, FL's text in FL's name font, FL's slot mix knob and LED), the mouse
// from FL's events for that box, as FL's mixer slot list takes it. No FL access but through fl_paint: the panel
// (chain_panel.m, chain_slots.m) feeds it `mixer_track` results and runs its callbacks. Main thread only.
#import <Cocoa/Cocoa.h>
#import "chain_layout.h"

NS_ASSUME_NONNULL_BEGIN

/// The phases of one dry/wet knob gesture (onMix): FL makes one undo entry from Begin to End.
typedef NS_ENUM(int, FLMMixPhase) { FLMMixBegin, FLMMixSet, FLMMixEnd };
/// What a press on a slot asks of FL (chain_slots.m runs it): its editor shown or hidden, FL's plug-in list or picker
/// for an empty one, FL's slot menu, picker, "more plug-ins", rename dialog, what a right click does (a setting), solo,
/// lock, FL's knob menu for the mix knob or the switch.
typedef NS_ENUM(int, FLMChainAction) {
    FLMChainOpen, FLMChainPick, FLMChainMenu, FLMChainPicker, FLMChainMore, FLMChainRename, FLMChainContext, FLMChainSolo,
    FLMChainLock, FLMChainKnobMenu, FLMChainLedMenu
};

/// The chain panel's view: the parts laid out from `mixer_track` results, painted into FL's bitmap, and FL's mouse
/// events for the panel's box turned into the callbacks below.
@interface FLMChainView : NSObject
@property (nonatomic) NSSize size;                                              ///< points; a new one lays it out again
@property (copy, nullable) void (^onDirty)(void);                              ///< FL must paint the panel again
@property (copy, nullable) NSPoint (^screenPoint)(NSPoint point);              ///< a panel point on screen (Cocoa's)
@property (copy, nullable) void (^onAction)(FLMChainAction action, int mixer, int slot, NSPoint at);  ///< at: on screen
@property (copy, nullable) void (^onToggle)(int mixer, int slot, BOOL enable);  ///< a slot's LED clicked
/// A slot's dry/wet knob: Begin at the first drag that moves, Set per drag (value 0…1), End at the release; a
/// double-click, Option or the middle button: Begin, Set 1, End at the release; a wheel notch: Begin, Set, End.
@property (copy, nullable) void (^onMix)(int mixer, int slot, FLMMixPhase phase, double value);
/// A row dragged: its plug-in to before slot `to`.
@property (copy, nullable) void (^onMove)(int mixer, int from, int to);
/// Shift + wheel over a row: its plug-in swapped with slot `with` (the row above or below as shown; -1 or the count
/// wrap as FL's do); returns the slot it is on now, -1 when it didn't move.
@property (copy, nullable) int (^onSwap)(int mixer, int slot, int with);
/// The "+" under a list pressed (button 0 left, 1 right, 2 middle; shift: Shift held), `at` on the screen.
@property (copy, nullable) void (^onPlus)(int mixer, int button, BOOL shift, NSPoint at);
/// The strip's latency clock pressed.
@property (copy, nullable) void (^onClock)(int mixer, NSPoint at);
/// A header button pressed: @"ableton_mode" or @"chain_panel".
@property (copy, nullable) void (^onButton)(NSString *command);
/// A hint for the control the mouse came onto.
@property (copy, nullable) void (^onHint)(NSString *text);
/// A knob or a row is held: FL's mouse capture, and rebuilds wait for the release.
@property (readonly) BOOL capturing;
/// FL's mouse capture for the panel's box: on when a knob or a row is held, off however the hold ends (the release,
/// Esc, a project opened, a press while held).
@property (copy, nullable) void (^onCapture)(BOOL on);

/// track, master: `mixer_track` results ({"i", "name", "db", "slots": [{"name", "on", "locked"} | null, one per slot
/// FL shows], "mix": [0…1 | null, per slot], …}). The header shows "<i> · <name>" (just the name when track has no
/// "i"). A message replaces the slot rows; Master stays.
- (void)showTrack:(nullable NSDictionary *)track master:(nullable NSDictionary *)master message:(nullable NSString *)message;
@property (nonatomic) BOOL keepMaster;                    ///< collapsed: Master still in sight below the bar
/// collapsed: the header only; on: the Sync button shows Sync mode on.
- (void)setCollapsed:(BOOL)collapsed abletonOn:(BOOL)on;
/// The height that shows everything whole (FLMChainInfo).
- (CGFloat)preferredHeight;
/// A knob's value in place, unless it is held.
- (void)setMix:(double)value part:(NSString *)identifier;
/// FL's theme changed: the colors computed again.
- (void)themeChanged;
/// A held knob or row let go (a project opened, Esc): a row moves nothing, a knob's gesture ends where it is.
- (void)cancel;

/// Inside FL's paint of the panel's box: every part, `k` FL pixels per point.
- (void)paint:(void *)dib box:(void *)box pixels:(CGFloat)k;
/// FL's mouse events for the box (fl_paint.h's kinds, button, shift bits; a wheel's delta in `button`: 120 a notch,
/// smaller ones add up to a notch), at a point of the panel (points, y down).
- (void)mouse:(int)kind button:(int)button shift:(uint32_t)shift at:(NSPoint)p;
/// A file held over the panel at p (points): the row or "+" under it lit; YES when the panel takes it there.
- (BOOL)dragOver:(NSPoint)p;
/// Nothing lit any more: the file left the panel or was dropped.
- (void)dragLeave;
/// Where a file dropped at p goes: the strip (`mixer`) and slot (-1: the strip's "+"); NO outside the lists.
- (BOOL)dropTarget:(NSPoint)p mixer:(int *)mixer slot:(int *)slot;

/// Its parts (chain_layout.h's identifiers), for checks and dev commands.
@property (readonly) NSArray<FLMChainPart *> *parts;
/// The part named `identifier`, nil when the layout has none.
- (nullable FLMChainPart *)part:(NSString *)identifier;
/// As a left click on it (press and release); NO when it does nothing.
- (BOOL)pressPart:(NSString *)identifier;
@end

NS_ASSUME_NONNULL_END
