// Mod actions as single steps of FL's undo history (fl_undo.h): the shadow of FL's entries and the hooks on FL's new
// entry and GotoLevel.
#import "fl_undo.h"
#import <Cocoa/Cocoa.h>
#import "anchors.h"
#import "bridge.h"
#import "fpc.h"
#import "inline_hook.h"
#import "log.h"
#import "project.h"

typedef void (*SaveUndoFn)(void *mgr, const void *name, uint64_t areas, int mode);
typedef void (*GotoLevelFn)(void *mgr, int level);
typedef void *(*EntryAtFn)(void *mgr, int level);
typedef void *(*NewEntryFn)(void *mgr);
typedef int (*CapacityFn)(void *mgr);

// One FL history entry as the mod knows it. FL reuses its entry objects (a ring), so `serial`, not
// the pointer, tells entries apart over time.
@interface FLMUndoRecord : NSObject
@property void *entry;
@property uint64_t serial, group;
@property NSMutableArray<NSArray<dispatch_block_t> *> *payloads;  // @[undo, redo], in timeline order
@property NSMutableArray<dispatch_block_t> *afterUndo;  // run once FL has undone the entry (FLMUndoAfterUndo)
@property BOOL intoEmpty;  // made into an empty history: FL's reset entry or its first one (told apart by name)
@end

@implementation FLMUndoRecord
@end

static NSMutableArray<FLMUndoRecord *> *gShadow;  // index = level, 0 = newest
static NewEntryFn origNewEntry;
static GotoLevelFn origGotoLevel;
static uint64_t gSerial, gGroup, gLastGroup, gTravels, gResets;
static BOOL gTraveling;
static NSMutableArray<dispatch_block_t> *gOnTravel, *gOnEntry;
static BOOL gEntryQueued;
static double gGroupSince, gTravelSince;  // uptime when each of the two above began

static double uptime(void) { return NSProcessInfo.processInfo.systemUptime; }

static void *undoManager(void) {
    void **global = FLMAnchor(@"undo_manager");
    return global ? *global : NULL;
}

static int mgrInt(void *mgr, NSString *field) {
    NSInteger off = FLMAnchorField(field);
    return off < 0 ? -1 : *(int *)((uint8_t *)mgr + off);
}

static int level(void *mgr) { return mgrInt(mgr, @"undo_level"); }
static int count(void *mgr) { return mgrInt(mgr, @"undo_count"); }

static BOOL recording(void) {
    int *n = FLMAnchor(@"recording_count");
    return n && *n != 0;
}

static void *entryAt(void *mgr, int lvl) {
    EntryAtFn at = FLMAnchor(@"undo_entry_at");
    return at ? at(mgr, lvl) : NULL;
}

static NSString *entryName(void *entry) {
    NSInteger off = FLMAnchorField(@"undo_entry_name");
    const unichar *s = entry && off >= 0 ? *(const unichar **)((uint8_t *)entry + off) : NULL;
    if (!s) return @"";
    int64_t len = *(const int64_t *)((const uint8_t *)s - 8);  // an FPC string keeps its length 8 bytes before its text
    return (len > 0 && len < 256) ? [NSString stringWithCharacters:s length:(NSUInteger)len] : @"?";
}

// The shadow is checked against FL before every use: it may not hold more records than FL has
// entries, and its three newest records must be FL's three newest entries. Otherwise FL changed its
// history in a way the hook didn't see: no payload may run for a foreign entry, so it starts over.
static BOOL shadowValid(void *mgr) {
    BOOL ok = (int)gShadow.count <= MAX(count(mgr), 0);
    for (NSUInteger i = 0; ok && i < MIN(3, gShadow.count); i++) ok = entryAt(mgr, (int)i) == gShadow[i].entry;
    if (!ok) {
        FLMLog(@"undo shadow reset (%lu records, FL has %d entries)", (unsigned long)gShadow.count, count(mgr));
        [gShadow removeAllObjects];
        gResets++;
    }
    return ok;
}

static FLMUndoRecord *_Nullable recordAt(int lvl) {
    return lvl >= 0 && lvl < (int)gShadow.count ? gShadow[(NSUInteger)lvl] : nil;
}

static NSArray<NSNumber *> *groupIds(void) {
    NSMutableArray *ids = [NSMutableArray arrayWithCapacity:gShadow.count];
    for (FLMUndoRecord *r in gShadow) [ids addObject:@(r.group)];
    return ids;
}

static NSArray<NSNumber *> *modMarks(void) {  // per level: a mod action's entry (in a group or with payloads)
    NSMutableArray *marks = [NSMutableArray arrayWithCapacity:gShadow.count];
    for (FLMUndoRecord *r in gShadow) [marks addObject:@(r.group != 0 || r.payloads.count > 0 || r.afterUndo.count > 0)];
    return marks;
}

// A group or undo/redo FL never came back to (FLMUndoStale) is dropped. The group's entries
// become FL's own steps: after the action died it may have taken the user's entries too.
static void expire(void) {
    if (!gGroup && !gTraveling) return;
    BOOL alert = NSApp.modalWindow != nil, awaited = FLMBridge.shared.awaitingReply;
    double now = uptime();
    if (gGroup && FLMUndoStale(now - gGroupSince, FLMUndoStaleAfter, alert, awaited)) {
        NSUInteger n = 0;
        for (FLMUndoRecord *r in gShadow) {
            if (r.group != gGroup) continue;
            r.group = 0;
            n++;
        }
        FLMLog(@"undo: group %llu open for %.0f s, its action never ended (FL raised?): closed, its %lu entries are FL's own steps",
               gGroup, now - gGroupSince, (unsigned long)n);
        gGroup = 0;
    }
    if (gTraveling && FLMUndoStale(now - gTravelSince, FLMUndoStaleAfter, alert, awaited)) {
        FLMLog(@"undo: an undo/redo began %.0f s ago and FL's GotoLevel never returned (it raised?): over", now - gTravelSince);
        gTraveling = NO;
    }
}

static BOOL compoundOpen(void *mgr) {
    NSInteger compound = FLMAnchorField(@"undo_compound");
    return compound < 0 || *(void **)((uint8_t *)mgr + compound) != NULL;
}

// FL's entry "Mods: <name>" and the group its entries belong to. The caller checked the state.
static BOOL openGroup(void *mgr, NSString *name, uint64_t areas) {
    SaveUndoFn save = (SaveUndoFn)FLMAnchor(@"undo_save");
    uint64_t serial = gSerial;
    gGroup = ++gLastGroup;
    gGroupSince = uptime();
    save(mgr, FLMFpcConstString([@"Mods: " stringByAppendingString:name]), areas, 1);
    if (gSerial == serial) {  // FL's own compound entry is open: the entry went into it
        FLMLog(@"undo: begin \"%@\": FL made no history entry", name);
        gGroup = 0;
        return NO;
    }
    return YES;
}

// ---- hooks ----

// FL's only way to make a history entry (SaveUndo, its history reset, its merging save).
static void *newEntryHook(void *mgr) {
    if (mgr != undoManager() || compoundOpen(mgr)) {
        return origNewEntry(mgr);  // a sub-entry of FL's own compound entry: not in the history ring
    }
    if (!NSThread.isMainThread) {  // not expected; the shadow check resets the shadow if it happens
        FLMLog(@"undo: FL made an entry off the main thread; not tracked");
        return origNewEntry(mgr);
    }
    if (gTraveling) FLMLog(@"undo: FL made an entry during undo/redo (a payload must not)");
    int before = level(mgr), countBefore = count(mgr);
    void *entry = origNewEntry(mgr);
    // FL dropped the redo tail (the `before` newest entries) and put `entry` at level 0.
    [gShadow removeObjectsInRange:NSMakeRange(0, MIN((NSUInteger)MAX(before, 0), gShadow.count))];
    FLMUndoRecord *r = [FLMUndoRecord new];
    r.entry = entry;
    r.serial = ++gSerial;
    r.group = gGroup;
    r.payloads = [NSMutableArray array];
    r.afterUndo = [NSMutableArray array];
    r.intoEmpty = countBefore <= 0;  // FL's reset zeroes the history first, then names its entry "Last reset"
    [gShadow insertObject:r atIndex:0];
    // FL's history reset for a project (or its very first entry): once FL's handler has returned; a project FL opens
    // through its hooked open is posted by that hook, with the path.
    if (r.intoEmpty && !FLMProjectOpening())
        dispatch_async(dispatch_get_main_queue(), ^{
            [NSNotificationCenter.defaultCenter postNotificationName:FLMProjectOpened object:nil];
        });
    if (!gGroup && !gTraveling && gOnEntry.count && !gEntryQueued) {  // FL's own entry: once FL's handler has returned
        gEntryQueued = YES;
        dispatch_async(dispatch_get_main_queue(), ^{
            gEntryQueued = NO;
            for (dispatch_block_t block in [gOnEntry copy]) block();
        });
    }
    int n = MAX(count(mgr), 0);
    while ((int)gShadow.count > n) {  // the ring's oldest entry, or everything after FL's history reset
        FLMUndoRecord *old = gShadow.lastObject;
        if (old.group || old.payloads.count) FLMLog(@"undo: FL dropped entry %llu (group %llu)", old.serial, old.group);
        [gShadow removeLastObject];
    }
    return entry;
}

static void runPayloads(FLMUndoRecord *_Nullable r, BOOL undo) {
    NSArray *list = r.payloads ?: @[];
    for (NSArray<dispatch_block_t> *p in undo ? list.reverseObjectEnumerator.allObjects : list) (undo ? p[0] : p[1])();
}

// Single path of FL's undo, redo and History clicks.
static void gotoLevelHook(void *mgr, int target) {
    expire();
    if (gGroup) {
        FLMLog(@"undo: GotoLevel %d ignored while a mod action runs", target);
        return;
    }
    if (gTraveling || mgr != undoManager() || recording()) {  // FL says "Cannot undo while recording."
        origGotoLevel(mgr, target);
        return;
    }
    shadowValid(mgr);
    int start = level(mgr);
    int goal = FLMUndoSnap(groupIds(), start, target, count(mgr) - 1);
    if (goal == start) {
        origGotoLevel(mgr, start);  // changes nothing; FL shows "Nothing to undo"
        return;
    }
    BOOL stepwise = FLMUndoCrossesMod(modMarks(), start, goal);
    gTraveling = YES;
    gTravelSince = uptime();
    if (!stepwise) origGotoLevel(mgr, goal);  // FL's own entries only: FL's GotoLevel takes the whole way
    while (stepwise && level(mgr) != goal) {
        int at = level(mgr);
        BOOL undo = goal > at;
        FLMUndoRecord *r = recordAt(undo ? at : at - 1);  // undo crosses the entry at `at`, redo the one above
        if (undo) runPayloads(r, YES);
        origGotoLevel(mgr, undo ? at + 1 : at - 1);
        if (level(mgr) == at) {  // FL didn't move: put back what the payloads changed
            if (undo) runPayloads(r, NO);
            break;
        }
        if (!undo) runPayloads(r, NO);
        for (dispatch_block_t block in undo ? r.afterUndo.reverseObjectEnumerator.allObjects : @[]) block();
    }
    gTraveling = NO;
    if (level(mgr) != start) {
        gTravels++;
        for (dispatch_block_t block in [gOnTravel copy]) block();
    }
    if (stepwise) FLMLog(@"undo: level %d -> %d (asked %d)", start, level(mgr), target);
    else FLMLogDebug(@"undo: level %d -> %d (asked %d), FL's own entries", start, level(mgr), target);
}

// ---- public ----

static BOOL startUndoStart(void);

// A second call returns at once (every service's Start is idempotent).
BOOL FLMUndoStart(void) {
    static BOOL started, ok;
    if (!started) {
        started = YES;
        ok = startUndoStart();
    }
    return ok;
}

static BOOL startUndoStart(void) {
    gShadow = [NSMutableArray array];
    // The undo manager itself is created later by FL; it is looked up on every call.
    BOOL entries = FLMInlineHookAnchor(@"undo_new_entry", (void *)newEntryHook, (void **)&origNewEntry);
    BOOL levels = FLMInlineHookAnchor(@"undo_goto_level", (void *)gotoLevelHook, (void **)&origGotoLevel);
    return entries && levels;
}

BOOL FLMUndoBegin(NSString *name, uint64_t areas) {
    expire();
    void *mgr = undoManager();
    if (!FLMAnchor(@"undo_save") || !mgr || !origNewEntry || !origGotoLevel || gGroup || gTraveling) {
        FLMLog(@"undo: begin \"%@\" refused (%@)", name, gGroup ? @"a mod action is running" : @"undo unavailable");
        return NO;
    }
    shadowValid(mgr);
    return openGroup(mgr, name, areas);
}

BOOL FLMUndoJoinNewest(void) {
    expire();
    void *mgr = undoManager();
    if (!mgr || !origNewEntry || !origGotoLevel || gGroup || gTraveling || !shadowValid(mgr) || !gShadow.count ||
        level(mgr) != 0) {
        FLMLog(@"undo: joining FL's newest entry refused");
        return NO;
    }
    gGroup = gShadow[0].group ?: ++gLastGroup;
    gShadow[0].group = gGroup;
    gGroupSince = uptime();
    return YES;
}

BOOL FLMUndoNewestStep(void) {
    void *mgr = undoManager();
    GotoLevelFn go = FLMAnchor(@"undo_goto_level");  // the hooked function: snapping and payloads as for Cmd+Z
    if (!mgr || !go || gGroup || gTraveling || !shadowValid(mgr) || !gShadow.count || level(mgr) != 0) return NO;
    int n = 1;
    while (gShadow[0].group && n < (int)gShadow.count && gShadow[(NSUInteger)n].group == gShadow[0].group) n++;
    go(mgr, n);
    return level(mgr) == n;
}

BOOL FLMUndoGroupedSince(uint64_t serial) {
    void *mgr = undoManager();
    if (!mgr || !shadowValid(mgr)) return NO;
    // serial 0 (a baseline taken after an undo): the newest entry, once a new one was made (level 0 again)
    if (!serial) return level(mgr) == 0 && gShadow.count && gShadow[0].group;
    for (FLMUndoRecord *r in gShadow) {  // newest first
        if (r.serial <= serial) break;
        if (r.group) return YES;
    }
    return NO;
}

static uint64_t gEnds;  // mod steps closed (FLMUndoEndCount)

BOOL FLMUndoGroupSince(uint64_t serial) {
    void *mgr = undoManager();
    if (!mgr || gGroup || gTraveling || !shadowValid(mgr) || level(mgr) != 0) return NO;
    NSUInteger n = 0;
    while (n < gShadow.count && gShadow[n].serial > serial && !gShadow[n].group) n++;
    if (n < 2) return NO;
    uint64_t group = ++gLastGroup;
    for (NSUInteger i = 0; i < n; i++) gShadow[i].group = group;
    gEnds++;
    FLMLog(@"undo: FL's %lu entries of one gesture made one step (group %llu)", (unsigned long)n, group);
    return YES;
}

uint64_t FLMUndoEndCount(void) { return gEnds; }

void FLMUndoEnd(void) {
    if (!gGroup) return;
    gEnds++;
    NSUInteger n = 0;
    for (FLMUndoRecord *r in gShadow) n += r.group == gGroup;
    FLMLog(@"undo: group %llu closed with %lu entries", gGroup, (unsigned long)n);
    gGroup = 0;
}

BOOL FLMUndoPayload(dispatch_block_t undo, dispatch_block_t redo) {
    void *mgr = undoManager();
    if (!mgr || !shadowValid(mgr) || !gShadow.count || level(mgr) != 0) return NO;
    [gShadow[0].payloads addObject:@[[undo copy], [redo copy]]];
    return YES;
}

BOOL FLMUndoAfterUndo(dispatch_block_t block) {
    void *mgr = undoManager();
    if (!mgr || !shadowValid(mgr) || !gShadow.count || level(mgr) != 0) return NO;
    [gShadow[0].afterUndo addObject:[block copy]];
    return YES;
}

uint64_t FLMUndoSerialAt(int lvl) {
    void *mgr = undoManager();
    if (!mgr || !shadowValid(mgr)) return 0;
    return recordAt(lvl < 0 ? level(mgr) : lvl).serial;
}

uint64_t FLMUndoNewestSerial(void) {
    void *mgr = undoManager();
    if (!mgr || !shadowValid(mgr) || !gShadow.count || level(mgr) != 0) return 0;
    return gShadow[0].serial;
}

BOOL FLMUndoGotoPlain(int level) {
    void *mgr = undoManager();
    if (!mgr || !origGotoLevel || gGroup || gTraveling || recording()) return NO;
    origGotoLevel(mgr, level);
    return YES;
}

NSString *FLMUndoNewestName(void) {
    void *mgr = undoManager();
    return mgr && level(mgr) == 0 && count(mgr) > 0 ? entryName(entryAt(mgr, 0)) : nil;
}

uint64_t FLMUndoTravelCount(void) { return gTravels; }
// FL's history reset names its entry after making it; FL skips its first reset, so FL's very first entry also goes into
// an empty history. Told apart by name once FL is done.
uint64_t FLMUndoResetCount(void) {
    for (FLMUndoRecord *r in gShadow) {
        if (!r.intoEmpty) continue;
        r.intoEmpty = NO;
        if ([entryName(r.entry) isEqual:@"Last reset"]) gResets++;
    }
    return gResets;
}

int FLMUndoEntryCount(void) {
    void *mgr = undoManager();
    return mgr ? count(mgr) : -1;
}

BOOL FLMUndoOnlyReset(void) {
    void *mgr = undoManager();
    return mgr && count(mgr) == 1 && [entryName(entryAt(mgr, 0)) isEqual:@"Last reset"];
}

void FLMUndoOnEntry(dispatch_block_t block) {
    if (!gOnEntry) gOnEntry = [NSMutableArray array];
    [gOnEntry addObject:[block copy]];
}

void FLMUndoOnTravel(dispatch_block_t block) {
    if (!gOnTravel) gOnTravel = [NSMutableArray array];
    [gOnTravel addObject:[block copy]];
}

BOOL FLMUndoBusy(void) {
    expire();
    return gGroup != 0 || gTraveling;
}

BOOL FLMUndoCrossesMod(NSArray<NSNumber *> *marked, int start, int goal) {
    for (int l = MAX(MIN(start, goal), 0); l < MAX(start, goal) && l < (int)marked.count; l++)  // the entries crossed
        if (marked[(NSUInteger)l].boolValue) return YES;
    return NO;
}

BOOL FLMUndoStale(double age, double limit, BOOL alertUp, BOOL replyAwaited) {
    return age > limit && !alertUp && !replyAwaited;
}

int FLMUndoSnap(NSArray<NSNumber *> *groups, int current, int target, int maxLevel) {
    if (maxLevel < 0) return current;
    int t = MAX(0, MIN(target, maxLevel));
    int n = (int)groups.count;
    // Inside a group: the entries just above and below the level belong to the same group.
    if (t == current || t < 1 || t >= n || !groups[t - 1].longLongValue || ![groups[t - 1] isEqual:groups[t]]) return t;
    NSNumber *g = groups[t];
    int a = t - 1, b = t;
    while (a > 0 && [groups[a - 1] isEqual:g]) a--;
    while (b + 1 < n && [groups[b + 1] isEqual:g]) b++;
    return t > current && b + 1 <= maxLevel ? b + 1 : a;
}

NSDictionary *FLMUndoState(void) { return FLMUndoStateNames(16); }

NSDictionary *FLMUndoStateNames(int namesWanted) {
    void *mgr = undoManager();
    CapacityFn capacity = FLMAnchor(@"undo_capacity");
    if (!mgr || !capacity) return @{@"error": @"FL's undo history is unavailable"};
    shadowValid(mgr);
    NSMutableArray<NSMutableArray *> *groups = [NSMutableArray array];
    for (NSUInteger i = 0; i < gShadow.count; i++) {
        if (!gShadow[i].group) continue;
        if (i > 0 && gShadow[i - 1].group == gShadow[i].group) groups.lastObject[1] = @(i);
        else [groups addObject:[@[@(i), @(i)] mutableCopy]];
    }
    NSMutableArray *names = [NSMutableArray array];
    for (int i = 0; i < MIN(namesWanted, count(mgr)); i++) [names addObject:entryName(entryAt(mgr, i))];
    return @{@"level": @(level(mgr)), @"count": @(count(mgr)), @"capacity": @(capacity(mgr)),
             @"serial": @(FLMUndoNewestSerial()), @"recording": @(recording()), @"groups": groups, @"names": names};
}
