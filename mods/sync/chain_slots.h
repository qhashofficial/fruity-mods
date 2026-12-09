// The chain panel's slot actions: the view's slot callbacks run FL's own slot functions (fl_slots.h) as FL's mixer runs
// them for a press on its slot list, with the panel's settings (panel_pick_with, panel_slot_right_click), and files
// dropped on the panel go into slots through FL's own drop functions (fl_drop.h). FL's menus and dialogs run one
// run-loop turn after the press (the press and a dev command's reply return first), then the panel reads the strip
// again. Main thread only.
#import <Foundation/Foundation.h>
#import "chain_view.h"
#import "fl_drop.h"

NS_ASSUME_NONNULL_BEGIN

/// Wires `view`'s slot callbacks to FL and the panel's drop zone to FL's drag hooks. `refresh`: the panel reads its
/// strips again; `shown(mixer)`: the `mixer_track` result shown for that strip (plug-in names for hints);
/// `zone(screen)`: is that screen point (Cocoa's) on the panel's lists now, and the panel's point there.
void FLMChainSlotsWire(FLMChainView *view, void (^refresh)(void), NSDictionary *_Nullable (^shown)(int mixer),
                       BOOL (^zone)(NSPoint screen, NSPoint *panelPoint));

/// Dev: files dropped as on the panel at slot `slot` of `mixer` (-1: the strip's "+"): the drop's own path, without a
/// drag. nil when done, else what the panel's hint says.
NSString *_Nullable FLMChainSlotsDrop(int mixer, int slot, NSArray<NSString *> *files);
/// Dev: the panel's drop zone as FL's drag hooks call it (Over, Leave, Done with the files), at a screen point
/// (Cocoa's). Returns the zone's answer: YES when the panel takes the drag there.
BOOL FLMChainSlotsZoneEvent(FLMDropPhase phase, NSPoint screen, NSArray<NSString *> *_Nullable files);

NS_ASSUME_NONNULL_END
