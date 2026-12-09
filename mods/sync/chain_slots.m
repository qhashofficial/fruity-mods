// The chain panel's slot actions (chain_slots.h): presses run FL's own slot functions a run-loop turn later, the
// dry/wet knob writes through FL's own event gesture, and files dropped on the panel go through FL's drop functions.
#import "chain_slots.h"
#import <Cocoa/Cocoa.h>
#import "fl_drop.h"
#import "fl_events.h"
#import "fl_mixer.h"
#import "fl_paint.h"
#import "fl_slots.h"
#import "fl_undo.h"
#import "log.h"
#import "menu.h"
#import "settings.h"

static FLMChainView *gView;
static void (^gRefresh)(void);
static NSDictionary *(^gShown)(int);
static BOOL gMixOpen;  // a dry/wet gesture began in FL
static BOOL (^gZone)(FLMDropPhase, NSPoint, NSArray<NSString *> *);  // the panel's drop zone

static NSString *setting(NSString *key, NSString *fallback) {
    id v = FLMSettings.shared.all[key];
    return [v isKindOfClass:NSString.class] ? v : fallback;
}

// FL's own menus, dialogs and functions one run-loop turn after the press (the press and a dev command's reply return
// first: FL's menu loop is modal), then the panel reads the strip again (a plug-in picked, a slot renamed or moved).
// What FL answers one press with is one undo step, however many entries FL made (its solo makes one per slot it
// switches).
static void later(NSString *what, BOOL (^run)(void)) {
    dispatch_async(dispatch_get_main_queue(), ^{
        uint64_t before = FLMUndoSerialAt(-1);
        if (!run()) FLMHint([NSString stringWithFormat:@"FL can't %@ now", what]);
        if (gRefresh) gRefresh();
        // FL runs a picked menu item once its menu has closed, a moment after the popup returned, so its entries are
        // grouped 0.3 s on (a dialog the item opens holds the main queue until it closes). Entries FL makes later than
        // that stay steps of their own; hooking FL's own end of the item would be exact.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ FLMUndoGroupSince(before); });
    });
}

static NSString *pluginName(int mixer, int slot) {
    NSArray *slots = gShown ? gShown(mixer)[@"slots"] : nil;
    id s = [slots isKindOfClass:NSArray.class] && slot >= 0 && slot < (int)slots.count ? slots[(NSUInteger)slot] : nil;
    return [s isKindOfClass:NSDictionary.class] ? [NSString stringWithFormat:@"%@", s[@"name"]] : [NSString stringWithFormat:@"slot %d", slot + 1];
}

static void action(FLMChainAction a, int mixer, int slot, NSPoint at) {
    BOOL picker = [setting(@"panel_pick_with", @"menu") isEqual:@"picker"], menu = [setting(@"panel_slot_right_click", @"fl") isEqual:@"menu"];
    switch (a) {
        case FLMChainOpen:  // FL's release on a loaded slot: its editor shown or hidden
            later(@"show that plug-in", ^BOOL { return FLMSlotToggleEditor(mixer, slot); });
            break;
        case FLMChainPick:  // FL's press on an empty slot: its plug-in list (or, as set, FL's picker)
            later(@"pick a plug-in", ^BOOL { return picker ? FLMSlotPicker(mixer, slot) : FLMSlotMenu(mixer, slot, at, YES); });
            break;
        case FLMChainMenu:
            later(@"open the slot menu", ^BOOL { return FLMSlotMenu(mixer, slot, at, NO); });
            break;
        case FLMChainPicker:
            later(@"open the plug-in picker", ^BOOL { return FLMSlotPicker(mixer, slot); });
            break;
        case FLMChainMore:
            later(@"open its plug-in menu", ^BOOL { return FLMSlotMore(mixer, slot); });
            break;
        case FLMChainRename:
            later(@"rename that plug-in", ^BOOL { return FLMSlotRename(mixer, slot, at); });
            break;
        case FLMChainContext:  // a right click on a slot: what FL's mixer does (the picker; a loaded one's editor), or FL's slot menu
            later(@"do that on the slot", ^BOOL {
                if (menu) return FLMSlotMenu(mixer, slot, at, NO);
                return FLMSlotLoaded(mixer, slot) ? FLMSlotToggleEditor(mixer, slot) : FLMSlotPicker(mixer, slot);
            });
            break;
        case FLMChainSolo:
            later(@"solo that slot", ^BOOL { return FLMSlotSolo(mixer, slot); });
            break;
        case FLMChainLock:
            later(@"keep that slot out of solo", ^BOOL { return FLMSlotLock(mixer, slot); });
            break;
        case FLMChainKnobMenu:
        case FLMChainLedMenu:  // FL's knob menu of the row's own mix knob or switch in FL's mixer
            later(@"open the knob menu", ^BOOL { return FLMSlotControlMenu(mixer, slot, a == FLMChainLedMenu, at); });
            break;
    }
}

// One FL "knob tweak" entry per gesture through FL's own event function; FL shows its hint only for the strip its mixer
// shows, so the panel writes its own.
static void mixed(int mixer, int slot, FLMMixPhase phase, double value) {
    uint32_t event = FLMEventSlotMix(mixer, slot);
    if (phase == FLMMixBegin) {
        gMixOpen = FLMEventGestureBegin(event);  // NO while a mod action's group is busy: the drag writes nothing
        return;
    }
    if (!gMixOpen) return;
    if (phase == FLMMixEnd) {
        FLMEventGestureEnd();
        gMixOpen = NO;
        FLMLogDebug(@"knob: mixer %d slot %d mix to %.3f", mixer, slot, FLMEventGet(event));
        return;
    }
    FLMEventGestureSet(value);
    FLMHint([NSString stringWithFormat:@"Mix level of %@: %.0f%%", pluginName(mixer, slot), round(FLMEventGet(event) * 100)]);
}

// ---- files dropped on the panel ----

static BOOL isSlotFile(NSString *path) { return [path.pathExtension.lowercaseString isEqual:@"fxslot"]; }  // FL's own slot, dragged

// What the panel's hint says of files left out, by why.
static NSString *refusal(NSString *why) {
    if ([why isEqual:FLMSlotNotEffect]) return @"Only effects go into a slot";
    if ([why isEqual:FLMSlotFull]) return @"There are no available effect slots on the mixer track";
    if ([why isEqual:@"slot"]) return @"FL's slot moves only within the strip its mixer shows, to another place";
    return @"FL can't load that now";
}

// FL's drop of files on its slot list: the first into the slot under the mouse (replacing a loaded one), each next one
// into the next slot below that is empty; past the strip's last slot (and on its "+") into its first free slot, one
// more when none is. Files that are no effects take no slot. The whole drop is one undo step.
NSString *FLMChainSlotsDrop(int mixer, int slot, NSArray<NSString *> *files) {
    NSMutableArray<NSString *> *left = [NSMutableArray array];
    NSString *why = nil;
    int count = FLMMixerSlotCount(mixer), at = slot;
    uint64_t before = FLMUndoSerialAt(-1);
    for (NSUInteger i = 0; i < files.count; i++) {
        NSString *path = files[i], *refused = nil;
        if (isSlotFile(path)) {  // FL's own slot dragged from its mixer: a move within that strip
            int from = path.lastPathComponent.stringByDeletingPathExtension.intValue;
            refused = FLMMixerCurrent() == mixer && slot >= 0 && FLMSlotMove(mixer, from, slot) ? nil : @"slot";
        } else {
            if (at >= 0 && i > 0)
                while (at < count && FLMSlotLoaded(mixer, at)) at++;  // only the first file replaces a plug-in
            if (at >= count) at = count < 25 ? -1 : -2;  // past the last slot: the strip's way, or FL's "no available slots" at 25
            refused = at == -2 ? FLMSlotFull : FLMSlotDropFile(mixer, at, path);
            if (!refused && at >= 0) at++;
        }
        if (refused) {
            [left addObject:path.lastPathComponent];
            why = why ?: refused;
            FLMLog(@"panel: drop of %@ on mixer %d: %@", path.lastPathComponent, mixer, refused);
        }
    }
    FLMUndoGroupSince(before);  // FL's entry per file: the drop is one undo step
    if (gRefresh) gRefresh();
    if (!left.count) return nil;
    return files.count > 1 ? [NSString stringWithFormat:@"%@: %@ left out", refusal(why), [left componentsJoinedByString:@", "]] : refusal(why);
}

// The drag holds an effect or FL's own slot (FL's test per file, once per drag: the same list comes on every move). A
// drag whose files FL hasn't given yet is taken: the drop decides.
static BOOL takesSome(NSArray<NSString *> *files) {
    static NSArray *seen;
    static BOOL some;
    if (files == seen) return some;
    seen = files;
    some = !files.count;
    for (NSString *path in files) some = some || isSlotFile(path) || FLMSlotFileIsEffect(path);
    return some;
}

void FLMChainSlotsWire(FLMChainView *view, void (^refresh)(void), NSDictionary *(^shown)(int), BOOL (^zone)(NSPoint, NSPoint *)) {
    gView = view;
    gRefresh = [refresh copy];
    gShown = [shown copy];
    view.onAction = ^(FLMChainAction a, int mixer, int slot, NSPoint at) { action(a, mixer, slot, at); };
    view.onToggle = ^(int mixer, int slot, BOOL enable) {  // the panel's tick reads FL's switch once FL applied it
        if (FLMSlotEnable(mixer, slot, enable)) return;
        FLMHint(@"FL can't switch that slot now");
        refresh();
    };
    view.onMix = ^(int mixer, int slot, FLMMixPhase phase, double value) { mixed(mixer, slot, phase, value); };
    view.onMove = ^(int mixer, int from, int to) {
        if (!FLMSlotMove(mixer, from, to)) FLMHint(@"FL can't move that plug-in now");
        refresh();
    };
    view.onSwap = ^int(int mixer, int slot, int with) {
        int now = FLMSlotSwap(mixer, slot, with);
        if (now < 0) FLMHint(@"FL can't move that plug-in now");
        refresh();
        return now;
    };
    view.onPlus = ^(int mixer, int button, BOOL shift, NSPoint at) {
        later(@"add an effect slot", ^BOOL { return FLMMixerAddSlotClick(mixer, button, shift, at); });
    };
    view.onClock = ^(int mixer, NSPoint at) {
        later(@"open the latency menu", ^BOOL { return FLMMixerLatencyMenu(mixer, at); });
    };
    BOOL (^hit)(NSPoint) = ^BOOL(NSPoint screen) {
        NSPoint p;
        return zone(screen, &p);
    };
    gZone = ^BOOL(FLMDropPhase phase, NSPoint screen, NSArray<NSString *> *files) {
        NSPoint p = NSZeroPoint;
        BOOL in = zone(screen, &p), some = phase != FLMDropLeave && takesSome(files);
        if (phase == FLMDropLeave || (phase == FLMDropOver && !some)) {  // nothing of it goes into a slot: no row lit
            [gView dragLeave];
            return NO;
        }
        if (phase == FLMDropOver) return in && [gView dragOver:p];
        [gView dragLeave];
        int mixer, slot;
        if (!in || ![gView dropTarget:p mixer:&mixer slot:&slot]) return NO;
        if (!some || !files.count) {
            if (files.count) FLMHint(refusal(FLMSlotNotEffect));
            return NO;
        }
        dispatch_async(dispatch_get_main_queue(), ^{  // FL's drop returns first; FL queues its own loads so too
            NSString *why = FLMChainSlotsDrop(mixer, slot, files);
            if (why) FLMHint(why);
        });
        return YES;
    };
    FLMDropZoneAdd(hit, gZone);
    FLMDropStart();
}

BOOL FLMChainSlotsZoneEvent(FLMDropPhase phase, NSPoint screen, NSArray<NSString *> *files) {
    return gZone && gZone(phase, screen, files ?: @[]);
}
