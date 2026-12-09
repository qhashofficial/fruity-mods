// What the fake FL's scenarios share (tests/native/host.m and every mods/*/tests/host_*.m): the PASS/FAIL count, waits,
// the main thread, finding views by identifier, pictures. A host_*.m file adds its scenarios with FLMTestScenario from
// a constructor. A scenario runs on its own thread and reaches AppKit through onMain.
#import <Cocoa/Cocoa.h>

/// The scenario's FAIL lines so far (defined in host.m); the fake FL exits with it.
extern int failures;

/// Registers a scenario that `OsxFL <name>` runs (defined in host.m). Call it from a constructor.
void FLMTestScenario(NSString *name, void (^run)(void));

/// Prints "PASS <what>" or "FAIL <what>" and counts a failure.
static inline void check(BOOL ok, NSString *what) {
    printf("%s %s\n", ok ? "PASS" : "FAIL", what.UTF8String);
    fflush(stdout);
    if (!ok) failures++;
}

/// Polls `cond` every 20 ms; NO when `seconds` pass without it holding.
static inline BOOL waitFor(double seconds, BOOL (^cond)(void)) {
    NSDate *end = [NSDate dateWithTimeIntervalSinceNow:seconds];
    while (!cond()) {
        if (end.timeIntervalSinceNow < 0) return NO;
        usleep(20000);
    }
    return YES;
}

/// Runs `block` on the main thread and waits for it; never call it from the main thread (it would deadlock).
static inline void onMain(dispatch_block_t block) { dispatch_sync(dispatch_get_main_queue(), block); }

/// The first view under `root`, itself included, that `match` accepts (depth first), or nil. Main thread only.
static inline NSView *findView(NSView *root, BOOL (^match)(NSView *view)) {
    if (match(root)) return root;
    for (NSView *sub in root.subviews) {
        NSView *found = findView(sub, match);
        if (found) return found;
    }
    return nil;
}

/// Checks that the fake FL never became the active app: nothing in a scenario may take the focus.
static inline void neverActive(void) {
    __block BOOL active;
    onMain(^{ active = NSApp.active; });
    check(!active, @"the fake FL never became the active app");
}

/// Presses `view` through its accessibility action, on the main thread.
static inline void press(NSView *view) {
    onMain(^{ [view accessibilityPerformPress]; });
}

/// The view under `root` with this identifier that isn't hidden, or nil.
static inline NSView *part(NSView *root, NSString *identifier) {
    __block NSView *found;
    onMain(^{
        found = findView(root, ^BOOL(NSView *v) { return [v.identifier isEqual:identifier] && !v.hiddenOrHasHiddenAncestor; });
    });
    return found;
}

/// The view's accessibility label, read on the main thread.
static inline NSString *label(NSView *view) {
    __block NSString *s;
    onMain(^{ s = view.accessibilityLabel; });
    return s;
}

/// The view drawn into a bitmap at 2x, as the pictures are. Main thread only.
static inline NSBitmapImageRep *render(NSView *view) {
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:2 * NSWidth(view.frame)
                                                                     pixelsHigh:2 * NSHeight(view.frame) bitsPerSample:8
                                                                samplesPerPixel:4 hasAlpha:YES isPlanar:NO
                                                                 colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
    rep.size = view.frame.size;
    [view cacheDisplayInRect:view.bounds toBitmapImageRep:rep];
    return rep;
}

/// Writes `rep` to `path` as a PNG; NO when it can't.
static inline BOOL savePNG(NSBitmapImageRep *rep, NSString *path) {
    return [[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:path atomically:YES];
}
