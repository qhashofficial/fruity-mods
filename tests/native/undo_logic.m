// Pure native tests of the platform's undo level snapping and staleness (fl_undo.h) and of Sync's executor and actions
// (mods/sync/actions.h): no FL, no fake FL. Linked against the platform and Sync's test build and run from the repo
// root. Prints PASS/FAIL lines; exit status = number of failures.
#import <Foundation/Foundation.h>
#import "actions.h"
#import "fl_undo.h"

static int failures;

static void check(BOOL ok, NSString *what) {
    printf("%s %s\n", ok ? "PASS" : "FAIL", what.UTF8String);
    if (!ok) failures++;
}

// Levels 0…6, newest first: group 7 at levels 1…3, group 9 at levels 5…6 (6 = FL's oldest entry).
static NSArray<NSNumber *> *groups(void) { return @[@0, @7, @7, @7, @0, @9, @9]; }

static void snap(NSArray<NSNumber *> *g, int current, int target, int expected) {
    int got = FLMUndoSnap(g, current, target, 6);
    check(got == expected, [NSString stringWithFormat:@"undo snap: %d -> %d lands on %d (got %d)", current, target, expected, got]);
}

static void test_snap_undo(void) {
    snap(groups(), 0, 1, 1);
    snap(groups(), 0, 2, 4);
    snap(groups(), 0, 3, 4);
    snap(groups(), 4, 6, 5);   // undoing group 9 would undo FL's oldest entry: stays above it
    snap(groups(), 0, 99, 5);
}

static void test_snap_redo(void) {
    snap(groups(), 4, 3, 1);
    snap(groups(), 4, 2, 1);
    snap(groups(), 4, 0, 0);
    snap(groups(), 4, -3, 0);
}

static void test_snap_plain(void) {
    NSArray *none = @[@0, @0, @0, @0, @0, @0, @0];
    snap(none, 0, 3, 3);
    snap(none, 3, 1, 1);
    snap(@[], 0, 2, 2);  // entries older than the mod's shadow belong to no group
}

// Only a way that crosses a mod action's entry (in a group or carrying payloads) goes level by level; FL's own
// GotoLevel takes any other way in one call.
static void test_crosses_mod(void) {
    NSArray *marked = @[@NO, @YES, @YES, @NO, @NO];  // levels 0…4: a mod action at 1…2
    struct { int start, goal; BOOL want; } cases[] = {
        {0, 1, NO}, {1, 3, YES}, {0, 2, YES}, {3, 5, NO}, {3, 1, YES}, {5, 3, NO}, {4, 9, NO}, {2, 2, NO},
    };
    for (size_t i = 0; i < sizeof cases / sizeof cases[0]; i++) {
        BOOL got = FLMUndoCrossesMod(marked, cases[i].start, cases[i].goal);
        check(got == cases[i].want, [NSString stringWithFormat:@"undo %d -> %d %@ (got %@)", cases[i].start, cases[i].goal,
                                                               cases[i].want ? @"crosses the mod action: level by level" : @"is FL's own: one call",
                                                               got ? @"YES" : @"NO"]);
    }
    check(!FLMUndoCrossesMod(@[], 0, 4), @"undo 0 -> 4 past the mod's shadow (entries before it started) is FL's own: one call");
}

// A group or pending begin FL never came back from (it raised) expires; a running action, always waiting on an alert or
// a script reply between its steps, never does.
static void test_stale(void) {
    check(!FLMUndoStale(3, 10, NO, NO), @"stale: 3 s, nothing in flight: still the action's");
    check(FLMUndoStale(11, 10, NO, NO), @"stale: 11 s, no alert, no reply awaited: FL never came back, dropped");
    check(!FLMUndoStale(60, 10, YES, NO), @"stale: 60 s with an alert up (the user deciding): still the action's");
    check(!FLMUndoStale(60, 10, NO, YES), @"stale: 60 s with a script reply awaited: still the action's");
}

// Without FL no anchor is loaded, so every native op refuses: the executor must stop at the first one.
static void test_ops_stop_at_first_failure(void) {
    __block NSString *error = @"(done not called)";
    FLMOpsRun(@[@{@"op": @"pl_grouped", @"first": @5, @"last": @6, @"on": @YES}, @{@"op": @"mx_separator", @"track": @2, @"on": @YES}],
              ^(NSString *e) { error = e; });
    check([error isEqual:@"pl_grouped failed"], [NSString stringWithFormat:@"executor: stops at the first failing op (%@)", error]);
    FLMOpsRun(@[@{@"op": @"pl_mode", @"track": @4, @"mode": @"drums"}], ^(NSString *e) { error = e; });
    check([error isEqual:@"pl_mode failed"], @"executor: an unknown Track mode fails");
    FLMOpsRun(@[], ^(NSString *e) { error = e ?: @"nil"; });
    check([error isEqual:@"nil"], @"executor: no ops is done at once");
}

// Without FL the preflight refuses: an action changes nothing, says why, and calls done exactly once.
static void test_action_refused_before_anything(void) {
    __block int calls = 0;
    __block NSString *error;
    FLMCreateBus(4, 5, ^(NSString *e) {
        calls++;
        error = e;
    });
    check(calls == 1 && [error isEqual:@"FLEngine not loaded yet"],
          [NSString stringWithFormat:@"action: refused by the preflight, done called once (%d, %@)", calls, error]);
    calls = 0;
    FLMRemoveBus(4, ^(NSString *e) {
        calls++;
        error = e;
    });
    check(calls == 1 && [error isEqual:@"FLEngine not loaded yet"],
          [NSString stringWithFormat:@"remove bus: refused by the preflight, done called once (%d, %@)", calls, error]);
}

int main(void) {
    // No MIDI port named like the real one, and alerts only logged (a test never shows a modal).
    setenv("FLMODS_MIDI_NAME", "FL Mods Test undo_logic", 1);
    setenv("FLMODS_DEV", "1", 1);
    @autoreleasepool {
        test_action_refused_before_anything();
        test_snap_undo();
        test_snap_redo();
        test_snap_plain();
        test_crosses_mod();
        test_stale();
        test_ops_stop_at_first_failure();
    }
    return failures;
}
