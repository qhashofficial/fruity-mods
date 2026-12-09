// Radial Tools without FL: the ring's geometry, the manifest, and the mod on a fake FMHost (a platform from before the
// paint entries, and one with them). PASS/FAIL lines, then a total.
// Usage: radial_test <radial.dylib> <mods/radial folder>
#import <Foundation/Foundation.h>
#import <dlfcn.h>
#import "fruitymods.h"
#import "geometry.h"
#import "palette.h"
#import "rules.h"

static int passed, failed;
static void check(BOOL ok, NSString *what) {
    printf("%s radial: %s\n", ok ? "PASS" : "FAIL", what.UTF8String);
    if (ok) passed++; else failed++;
}

static void geometry(void) {
    FMRadialRing r = FMRadialRingMake(100, 100, 8, 1, 1);
    check(r.outer > r.inner && r.inner > 0 && r.count == 8, @"ring: inner and outer radius");
    check(FMRadialRingMake(0, 0, 8, 2, 2).outer == 2 * FMRadialRingMake(0, 0, 8, 2, 1).outer, @"ring: scales with FL's pixels");
    check(FMRadialRingMake(0, 0, 8, 0, 1).outer < r.outer && r.outer < FMRadialRingMake(0, 0, 8, 2, 1).outer, @"ring: three sizes");
    check(FMRadialHit(r, 100, 100) == -1 && FMRadialHit(r, 100 + r.inner - 1, 100) == -1, @"hit: center cancels");
    check(FMRadialHit(r, 100, 40) == 0, @"hit: straight up is sector 0");
    check(FMRadialHit(r, 160, 100) == 2 && FMRadialHit(r, 100, 160) == 4 && FMRadialHit(r, 40, 100) == 6, @"hit: clockwise");
    check(FMRadialHit(r, 100, -900) == 0 && FMRadialHit(r, 1000, 100) == 2, @"hit: direction counts beyond the ring");
    // boundaries: sector 0 spans -22.5..22.5 degrees from up
    float d = 60, a = 22.0f * (float)M_PI / 180, b = 23.0f * (float)M_PI / 180;
    check(FMRadialHit(r, 100 + d * sinf(a), 100 - d * cosf(a)) == 0 && FMRadialHit(r, 100 + d * sinf(b), 100 - d * cosf(b)) == 1,
          @"hit: sector edge at half a sector");
    check(FMRadialHit(r, 100 - d * sinf(a), 100 - d * cosf(a)) == 0 && FMRadialHit(r, 100 - d * sinf(b), 100 - d * cosf(b)) == 7,
          @"hit: left of up wraps to the last sector");
    BOOL slots = YES;
    for (int n = 1; n <= 11; n++) {
        FMRadialRing q = FMRadialRingMake(0, 0, n, 1, 2);
        for (int i = 0; i < n; i++) {
            float x, y;
            FMRadialSlot(q, i, &x, &y);
            slots &= FMRadialHit(q, x, y) == i && fabsf(hypotf(x, y) - (q.inner + q.outer) / 2) < 0.01f;
        }
    }
    check(slots, @"slot: every icon center hits its own sector, 1 to 11 tools");
    FMRadialRing one = FMRadialRingMake(0, 0, 1, 1, 1);
    check(FMRadialHit(one, 0, 50) == 0 && FMRadialHit(one, -50, 0) == 0, @"hit: one tool takes every direction");
    FMRadialRing none = FMRadialRingMake(0, 0, 0, 1, 1);
    check(FMRadialHit(none, 0, -50) == -1, @"hit: no tools, nothing to hit");
    check(FMRadialRingMake(0, 0, 9, 0, 1).inner == 24 && r.inner == 28 && FMRadialRingMake(0, 0, 9, 2, 1).inner == 34 &&
          r.outer == 92, @"ring: the cancel zone grows with the size (24, 28, 34 pt), medium's outer radius 92 pt");
    float from, to, prev = 0;
    BOOL tiles = YES;
    FMRadialRing nine = FMRadialRingMake(0, 0, 9, 1, 2);
    FMRadialSector(nine, 0, &from, &to);
    check(fabsf(from + (float)M_PI / 9) < 1e-5f && fabsf(to - (float)M_PI / 9) < 1e-5f, @"sector: wedge 0 spans half a wedge each side of up");
    for (int i = 0; i < 9; i++) {
        FMRadialSector(nine, i, &from, &to);
        float mid = (from + to) / 2, d = 100;
        tiles &= (i == 0 || fabsf(from - prev) < 1e-5f) && FMRadialHit(nine, d * sinf(mid), -d * cosf(mid)) == i;
        prev = to;
    }
    check(tiles && fabsf(prev - (2 * (float)M_PI - (float)M_PI / 9)) < 1e-4f, @"sector: the wedges tile the turn and each hits itself");
    FMRadialSector(one, 0, &from, &to);
    check(fabsf(to - from - 2 * (float)M_PI) < 1e-5f, @"sector: one tool is a full turn");
    check(!FMRadialMoved(10, 10, 10 + 7.9f, 10, 2, 4) && FMRadialMoved(10, 10, 10, 18, 2, 4) && FMRadialMoved(0, 0, 3, 3, 1, 4) &&
              !FMRadialMoved(0, 0, 12, 0, 2, 8), @"moved: the threshold in points from the press, in FL's pixels");
}

static void rules(void) {
    check(FMRadialKeyDown(53, 0) == FMRadialKeyCloseSwallow && FMRadialKeyDown(11, 0) == FMRadialKeyClose &&
              FMRadialKeyDown(53, 1) == FMRadialKeyPass && FMRadialKeyDown(11, 1) == FMRadialKeyPass,
          @"keys: Esc closes and goes no further, another key closes and goes on, a repeat changes nothing");
    char one[32], two[32];
    int a = FMRadialNameLines("Delete", 9, one, two, sizeof one);
    BOOL single = a == 1 && !strcmp(one, "Delete") && !two[0];
    int b = FMRadialNameLines("Drum paint", 9, one, two, sizeof one);
    BOOL split = b == 2 && !strcmp(one, "Drum") && !strcmp(two, "paint");
    int c = FMRadialNameLines("Interpolate", 9, one, two, sizeof one);
    check(single && split && c == 1 && !strcmp(one, "Interpolate") && FMRadialNameLines(NULL, 9, one, two, sizeof one) == 1 && !one[0],
          @"name: one line, or two at the first space when longer than fits; a long word stays one line");
}

static void palette(void) {
    check(FMRadialMix(0xff000000, 0xffffffff, 0.5f) == 0xff808080 && FMRadialMix(0x80102030, 0xff405060, 0) == 0x80102030 &&
          FMRadialMix(0xff102030, 0x00405060, 1) == 0xff405060, @"mix: midpoint rounded, ends exact, the first color's alpha");
    FMRadialPalette p = FMRadialPaletteMake(0xff3f484d, 0xffc9cfd3, 0xff1d262b);
    check(p.hover == 0xff586065 && p.divider == 0xff2c353a, @"palette: FL's default look gives hover #586065, divider #2C353A");
    FMRadialPalette light = FMRadialPaletteMake(0xffd0d4d8, 0xff202428, 0xff808890);
    check((light.hover & 0xff) < (light.ground & 0xff), @"palette: on a light ground with dark text the hover is darker");
}

static void manifest(NSString *dir) {
    NSDictionary *m = [NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:[dir stringByAppendingPathComponent:@"mod.json"]] options:0 error:nil];
    check([m isKindOfClass:NSDictionary.class], @"mod.json is a JSON object");
    check([m[@"manifest"] isEqual:@1] && [m[@"id"] isEqual:@"radial"] && [m[@"id"] isEqual:dir.lastPathComponent] &&
          [m[@"name"] length] && [m[@"version"] length], @"mod.json: manifest, id (the folder's name), name, version");
    check([m[@"api"] isEqual:[NSString stringWithFormat:@"%d.%d", FM_ABI_MAJOR, FM_ABI_MINOR]], @"mod.json: api is the header's");
    check(m[@"internal_abi"] == nil, @"mod.json: no internal_abi (a public-SDK mod)");
    check(![m[@"capabilities"] containsObject:@"raw"] || [m[@"fl_builds"] count] > 0, @"mod.json: raw comes with fl_builds");
    NSSet *types = [NSSet setWithArray:@[@"bool", @"text", @"color", @"choice", @"shortcut", @"section", @"action", @"hidden"]];
    BOOL rows = [m[@"settings"] isKindOfClass:NSArray.class];
    NSMutableSet *keys = [NSMutableSet set];
    for (NSDictionary *row in m[@"settings"]) {
        NSString *type = row[@"type"], *key = row[@"key"];
        rows &= [types containsObject:type] && [row[@"label"] length] > 0;
        if ([type isEqual:@"section"]) continue;
        rows &= [key hasPrefix:@"radial."] && ![keys containsObject:key] && row[@"default"] != nil;
        [keys addObject:key ?: @""];
        if ([type isEqual:@"bool"]) rows &= [row[@"default"] isKindOfClass:NSNumber.class];
        if ([type isEqual:@"choice"]) {
            BOOL found = NO;
            for (NSArray *option in row[@"options"]) found |= [option.firstObject isEqual:row[@"default"]];
            rows &= found;
        }
    }
    check(rows, @"mod.json: every settings row is well-formed (type, label, radial. key, default among the options)");
    check([keys containsObject:@"radial.trigger"] && [keys containsObject:@"radial.size"] && [keys containsObject:@"radial.show_name"] &&
              [keys containsObject:@"radial.shadow"], @"mod.json: trigger, size, name and shadow settings");
    check([m[@"capabilities"] isEqual:@[@"paint"]] &&
              ![NSFileManager.defaultManager fileExistsAtPath:[dir stringByAppendingPathComponent:@"anchors"]],
          @"mod.json: the capability paint alone, no anchors of its own (FL's editors are the platform's)");
}

// ---- a fake platform ----
static NSMutableArray<NSString *> *calls;
static FMTrackCallback commandRun;
static void *commandCtx;
static FMMouseCallback pressCallback, prPressCallback;  // the Playlist's claim and the Piano roll's
static void *plCtx, *prCtx;
static int activeEditor;  // what the fake editor_active answers
static int fakeHas(const FMHost *h, const char *c) { return !strcmp(c, "paint") && FM_HAS(h, theme_color); }
static void fakeLog(const FMHost *h, FMLogLevel l, const char *t) { [calls addObject:[@"log " stringByAppendingString:@(t)]]; }
static NSDictionary<NSString *, NSString *> *settings;  // what the fake settings.json holds
static int fakeBool(const FMHost *h, const char *k, int f) {
    [calls addObject:[@"bool " stringByAppendingString:@(k)]];
    return settings[@(k)] ? settings[@(k)].boolValue : f;
}
static double fakeNumber(const FMHost *h, const char *k, double f) { return f; }
static size_t fakeString(const FMHost *h, const char *k, char *b, size_t c) {
    const char *v = settings[@(k)].UTF8String;
    if (!v) return 0;
    if (c > strlen(v)) memcpy(b, v, strlen(v) + 1);
    return strlen(v);
}
static int fakeSet(const FMHost *h, const char *k, const char *v) { return 1; }
static int fakeCommand(const FMHost *h, const char *n, const char *hint, FMTrackCallback run, void *ctx) {
    [calls addObject:[@"command " stringByAppendingString:@(n)]];
    commandRun = run, commandCtx = ctx;
    return 1;
}
static int fakeMenu(const FMHost *h, const char *t, const char *c, FMTrackPredicate p, void *ctx) {
    [calls addObject:[NSString stringWithFormat:@"menu %s -> %s", t, c]];
    return 1;
}
static int fakeTrackMenu(const FMHost *h, const char *t, const char *c, FMTrackPredicate p, void *ctx) { return 1; }
static int fakeOn(const FMHost *h, FMEvent e, FMEventCallback cb, void *ctx) { return 1; }
static void fakeEngine(const FMHost *h, FMCallback cb, void *ctx) { [calls addObject:@"engine"]; cb(ctx); }
static void fakeText(const FMHost *h, const char *t) { [calls addObject:[@"note " stringByAppendingString:@(t)]]; }
static int fakeUndo(const FMHost *h, const char *n) { return 1; }
static void fakeUndoEnd(const FMHost *h) {}
static NSMutableSet<NSString *> *anchorNames;  // every name the mod asked for
static void *fakeAnchor(const FMHost *h, const char *n) { [anchorNames addObject:@(n)]; return NULL; }
static long fakeField(const FMHost *h, const char *n) { [anchorNames addObject:@(n)]; return -1; }
static void *fakeResolve(const FMHost *h, const char *c, const char *m) { return NULL; }
static int fakeHookMethod(const FMHost *h, const char *c, const char *m, void *r, void **o) { return 0; }
static int fakeHookAnchor(const FMHost *h, const char *n, void *r, void **o) { return 0; }
static int fakeTool(const FMHost *h, FMEditor e) { return 0; }
static int fakeSetTool(const FMHost *h, FMEditor e, int t) {
    [calls addObject:[NSString stringWithFormat:e == FM_EDITOR_PIANO_ROLL ? @"pr_set_tool %d" : @"set_tool %d", t]];
    return 1;
}
static int fakeTools(const FMHost *h, FMEditor e, int *t, int cap) {
    int playlist[] = {0, 1, 2, 9, 8, 6, 4, 5, 7}, pianoRoll[] = {0, 1, 10, 2, 9, 6, 4, 5, 7}, *shown = e == FM_EDITOR_PIANO_ROLL ? pianoRoll : playlist;
    for (int i = 0; i < 9 && i < cap; i++) t[i] = shown[i];
    return 9;
}
static int fakeOnPress(const FMHost *h, FMEditor e, FMMouseCallback cb, void *ctx) {
    if (e == FM_EDITOR_PIANO_ROLL) prPressCallback = cb, prCtx = ctx;
    else pressCallback = cb, plCtx = ctx;
    [calls addObject:[NSString stringWithFormat:@"on_press %d", e]];
    return 1;
}
static float fakeScale(const FMHost *h, FMEditor e) { return 2; }
static int gridHidden;  // the fake editors hidden: their grid empty
static FMRect fakeGrid(const FMHost *h, FMEditor e) { return gridHidden ? (FMRect){0, 0, 0, 0} : (FMRect){300, 100, 1900, 1200}; }
static FMMouseCallback surfaceMouse;
static FMPaintCallback surfacePaint;
static void *surfaceCtx;
static FMSurface *fakeSurfaceNew(const FMHost *h, FMEditor e, FMPaintCallback p, FMMouseCallback m, void *ctx) {
    surfaceMouse = m, surfacePaint = p, surfaceCtx = ctx;  // one mouse and paint function for every editor's surface
    [calls addObject:[NSString stringWithFormat:@"surface %d", e]];
    return (FMSurface *)(intptr_t)e;
}
static NSMutableArray<NSString *> *paints;  // every paint call, in order
static void fakeShow(const FMHost *h, FMSurface *s, FMRect b, int capture) {
    [calls addObject:[NSString stringWithFormat:@"%@show %d %d %d %d %d", (intptr_t)s == FM_EDITOR_PIANO_ROLL ? @"pr" : @"", b.left, b.top,
                                                b.right, b.bottom, capture]];
}
static void fakeHide(const FMHost *h, FMSurface *s) { [calls addObject:@"hide"]; }
static void fakeInvalidate(const FMHost *h, FMSurface *s) {}
static void fakeDisc(const FMHost *h, FMCanvas *c, float x, float y, float i, float r, uint32_t argb) {
    [paints addObject:[NSString stringWithFormat:@"disc %.1f %.1f %08X", i, r, argb]];
}
static void fakePaintTool(const FMHost *h, FMCanvas *c, FMEditor e, int t, int x, int y) { [paints addObject:[NSString stringWithFormat:@"tool %d", t]]; }
static uint32_t fakeTheme(const FMHost *h, const char *k, uint32_t f) { return f; }
static uint32_t fakeColor(const FMHost *h, FMEditor e, FMEditorColor which, uint32_t f) {
    return which == FM_COLOR_TOOLBAR ? 0xff3f484d : which == FM_COLOR_TOOL_ICON ? 0xffc9cfd3 : 0xff1d262b;
}
static void fakeSector(const FMHost *h, FMCanvas *c, float cx, float cy, float i, float o, float from, float to, uint32_t argb) {
    [paints addObject:[NSString stringWithFormat:@"sector %.3f %.3f %08X", from, to, argb]];
}
static void fakeLine(const FMHost *h, FMCanvas *c, float x0, float y0, float x1, float y1, float w, uint32_t argb) {
    [paints addObject:[NSString stringWithFormat:@"line %.0f %08X", w, argb]];
}
static void fakePaintText(const FMHost *h, FMCanvas *c, const char *t, FMRect b, uint32_t argb) {
    [paints addObject:[NSString stringWithFormat:@"text %s %08X", t, argb]];
}
static int fakeActive(const FMHost *h) { return activeEditor; }

static FMHost fakeHost(int paint) {
    FMHost h = {sizeof(FMHost), FM_ABI_MAJOR, FM_ABI_MINOR, "radial", "/tmp/radial", "/tmp/radial-data", "26.2.0.5708", "0.1.0",
                fakeHas, fakeLog, fakeBool, fakeNumber, fakeString, fakeSet, fakeCommand, fakeMenu, fakeTrackMenu, fakeOn,
                fakeEngine, fakeText, fakeText, fakeUndo, fakeUndoEnd, fakeAnchor, fakeField, fakeResolve, fakeHookMethod,
                fakeHookAnchor, fakeTool, fakeSetTool, fakeTools, fakeOnPress, fakeScale, fakeGrid, fakeSurfaceNew, fakeShow,
                fakeHide, fakeInvalidate, fakeDisc, fakePaintTool, fakeTheme, fakeColor, fakeSector, fakeLine, fakePaintText, fakeActive};
    if (paint == 0) h.size = (uint32_t)(offsetof(FMHost, hook_anchor) + sizeof(h.hook_anchor));  // a platform of before paint
    if (paint == 1) h.size = (uint32_t)(offsetof(FMHost, theme_color) + sizeof(h.theme_color));  // paint, not the ring's entries
    if (paint == 2) h.size = (uint32_t)(offsetof(FMHost, paint_text) + sizeof(h.paint_text));    // the ring's, not the Piano roll's
    return h;
}

static BOOL has(NSString *prefix) {
    for (NSString *c in calls) if ([c hasPrefix:prefix]) return YES;
    return NO;
}

static void onHost(NSString *dylib) {
    // Two copies of the dylib: each dlopen of a distinct path gets the mod's statics fresh.
    for (int paint = 0; paint < 4; paint++) {
        NSString *copy = [NSTemporaryDirectory() stringByAppendingFormat:@"radial-%d-%d.dylib", getpid(), paint];
        [NSFileManager.defaultManager removeItemAtPath:copy error:nil];
        [NSFileManager.defaultManager copyItemAtPath:dylib toPath:copy error:nil];
        void *lib = dlopen(copy.fileSystemRepresentation, RTLD_NOW | RTLD_LOCAL);
        int (*entry)(const FMHost *) = lib ? dlsym(lib, "fm_mod_main") : NULL;
        check(entry != NULL, @"the dylib opens and has fm_mod_main");
        if (!entry) return;
        calls = [NSMutableArray array], anchorNames = [NSMutableSet set];
        static FMHost hosts[4];
        hosts[paint] = fakeHost(paint);
        const FMHost *h = &hosts[paint];
        NSString *on = @"a platform with paint";
        if (paint < 3) {
            check(entry(h) != 0 && calls.count == 0 && anchorNames.count == 0,
                  paint == 2 ? @"a platform without editor_active (no Piano roll): its start fails, nothing registered"
                  : paint ? @"a platform with the first paint entries only: its start fails, nothing registered"
                          : @"a platform without the paint entries: its start fails, nothing registered, no anchor asked for");
            continue;
        }
        check(entry(h) == 0, [@"fm_mod_main returns 0 on " stringByAppendingString:on]);
        check([calls containsObject:@"command open"] && [calls containsObject:@"menu Open tool picker -> open"],
              [@"the command open and its menu item, on " stringByAppendingString:on]);
        check([calls containsObject:@"on_press 1"] && [calls containsObject:@"on_press 2"], @"with paint: it claims presses in the Playlist and the Piano roll");
        FMMouse plain = {sizeof(FMMouse), FM_MOUSE_DOWN, FM_BUTTON_MIDDLE, 0, 900, 600};
        FMMouse option = plain, command = plain, ctrl = plain, left = plain;
        option.keys = FM_KEY_OPTION, command.keys = FM_KEY_COMMAND, ctrl.keys = FM_KEY_CONTROL;
        left.button = FM_BUTTON_LEFT, left.keys = FM_KEY_CONTROL;
        calls = [NSMutableArray array];
        check(!pressCallback(plCtx, &plain) && !pressCallback(plCtx, &option) && !pressCallback(plCtx, &command) &&
              !pressCallback(plCtx, &left) && !has(@"show"),
              @"plain middle, Option + middle (FL's time scroller), Command + middle (FL's zoom) and Control + left stay FL's");
        check(pressCallback(plCtx, &ctrl) == 1 && has(@"show"), @"Control + middle is taken and shows the ring");
        NSString *show = nil;
        for (NSString *c in calls) if ([c hasPrefix:@"show"]) show = c;
        NSArray<NSString *> *b = [show componentsSeparatedByString:@" "];
        int cx = (b[1].intValue + b[3].intValue) / 2, cy = (b[2].intValue + b[4].intValue) / 2;
        check(cx == 900 && cy == 600 && [b[5] isEqual:@"1"], @"the ring is centered on the press, with the mouse captured");
        // The surface's own pixels from here: the ring's center is the press minus the box's corner.
        int ox = b[1].intValue, oy = b[2].intValue, rx = cx - ox, ry = cy - oy;
        FMMouse move = {sizeof(FMMouse), FM_MOUSE_MOVE, -1, FM_KEY_CONTROL, rx, ry - 80};
        FMMouse up = {sizeof(FMMouse), FM_MOUSE_UP, FM_BUTTON_MIDDLE, FM_KEY_CONTROL, rx, ry - 80};
        calls = [NSMutableArray array];
        surfaceMouse(surfaceCtx, &move), surfaceMouse(surfaceCtx, &up);
        check([calls containsObject:@"set_tool 0"] && has(@"hide"), @"drag up and release: the first tool (Draw), ring closed");

        // Sector 3 of 9 (120 degrees clockwise from up) is the fourth tool FL shows: Mute (9).
        pressCallback(plCtx, &ctrl);
        FMMouse four = up, toFour = move;
        four.x = toFour.x = rx + 69, four.y = toFour.y = ry + 40;
        calls = [NSMutableArray array];
        surfaceMouse(surfaceCtx, &toFour), surfaceMouse(surfaceCtx, &four);
        check([calls containsObject:@"set_tool 9"], @"sector 3 picks the fourth tool FL shows (Mute, 9)");

        // A press of another button while dragging resolves the ring: FL may never send the middle release.
        pressCallback(plCtx, &ctrl);
        FMMouse other = {sizeof(FMMouse), FM_MOUSE_DOWN, FM_BUTTON_LEFT, FM_KEY_CONTROL, rx - 80, ry}, toOther = move;
        toOther.x = rx - 80, toOther.y = ry;
        calls = [NSMutableArray array];
        surfaceMouse(surfaceCtx, &toOther), surfaceMouse(surfaceCtx, &other);
        check([calls containsObject:@"set_tool 5"] && has(@"hide"), @"the left button pressed while dragging picks the highlighted wedge (sector 7: Zoom)");
        pressCallback(plCtx, &ctrl);
        other.x = rx + 5;
        calls = [NSMutableArray array];
        surfaceMouse(surfaceCtx, &other);
        check(has(@"hide") && !has(@"set_tool"), @"the left button pressed before the pointer moved 4 points cancels");
        pressCallback(plCtx, &ctrl);
        other.x = rx + 600;
        calls = [NSMutableArray array];
        surfaceMouse(surfaceCtx, &other);
        check([calls containsObject:@"set_tool 2"], @"the left button pressed far right while dragging picks by direction (Delete)");
        pressCallback(plCtx, &ctrl);
        FMMouse right = toOther;
        right.kind = FM_MOUSE_DOWN, right.button = FM_BUTTON_RIGHT;
        calls = [NSMutableArray array];
        surfaceMouse(surfaceCtx, &toOther), surfaceMouse(surfaceCtx, &right);
        check(has(@"hide") && !has(@"set_tool"), @"the right button cancels while dragging, over a wedge too");

        // After a tap FL may end the surface's capture: the click then reaches the grid, in the form's pixels.
        pressCallback(plCtx, &ctrl);
        FMMouse tapped = {sizeof(FMMouse), FM_MOUSE_UP, FM_BUTTON_MIDDLE, 0, rx, ry};
        surfaceMouse(surfaceCtx, &tapped);
        FMMouse gridClick = {sizeof(FMMouse), FM_MOUSE_DOWN, FM_BUTTON_LEFT, 0, 900 + 80, 600};
        calls = [NSMutableArray array];
        check(pressCallback(plCtx, &gridClick) == 1 && [calls containsObject:@"set_tool 2"] && has(@"hide"),
              @"after a tap, a click that reached the grid picks by the ring's position (Delete)");

        // The trigger setting: Command + middle instead of Control + middle.
        settings = @{@"radial.trigger": @"command+middle"};
        calls = [NSMutableArray array];
        check(!pressCallback(plCtx, &ctrl) && pressCallback(plCtx, &command) == 1 && has(@"show"),
              @"trigger command+middle: Command + middle opens, Control + middle stays FL's");
        surfaceMouse(surfaceCtx, &other);  // closes it: a press off the ring
        settings = nil;

        pressCallback(plCtx, &ctrl);
        FMMouse tap = {sizeof(FMMouse), FM_MOUSE_UP, FM_BUTTON_MIDDLE, 0, rx, ry};
        calls = [NSMutableArray array];
        surfaceMouse(surfaceCtx, &tap);
        check(!has(@"hide") && !has(@"set_tool") && [calls.lastObject hasPrefix:@"note"] && [calls containsObject:
                  [NSString stringWithFormat:@"show %d %d %d %d 0", b[1].intValue, b[2].intValue, b[3].intValue, b[4].intValue]],
              @"a tap leaves the ring open and lets go of FL's capture (shown again without it)");
        FMMouse down = {sizeof(FMMouse), FM_MOUSE_DOWN, FM_BUTTON_LEFT, 0, rx + 80, ry};
        FMMouse click = {sizeof(FMMouse), FM_MOUSE_UP, FM_BUTTON_LEFT, 0, rx + 80, ry};
        surfaceMouse(surfaceCtx, &down), surfaceMouse(surfaceCtx, &click);
        check([calls containsObject:@"set_tool 2"] && has(@"hide"), @"then a click to the right: the third tool (Delete)");

        pressCallback(plCtx, &ctrl);
        surfaceMouse(surfaceCtx, &tap);
        FMMouse away = down;
        away.x = rx + 600;
        calls = [NSMutableArray array];
        surfaceMouse(surfaceCtx, &away);
        check(has(@"hide") && !has(@"set_tool"), @"after a tap, a click away from the ring: cancelled");

        pressCallback(plCtx, &ctrl);
        FMMouse back = move, center = up;
        back.x = rx, back.y = ry, center.x = rx, center.y = ry;
        calls = [NSMutableArray array];
        surfaceMouse(surfaceCtx, &move), surfaceMouse(surfaceCtx, &back), surfaceMouse(surfaceCtx, &center);
        check(has(@"hide") && !has(@"set_tool"), @"out and back to the center, release: cancelled");

        FMMouse edge = ctrl;
        edge.x = 310, edge.y = 110;
        calls = [NSMutableArray array];
        pressCallback(plCtx, &edge);
        for (NSString *c in calls) if ([c hasPrefix:@"show"]) show = c;
        b = [show componentsSeparatedByString:@" "];
        check(b[1].intValue >= 300 && b[2].intValue >= 100 && b[3].intValue <= 1900 && b[4].intValue <= 1200,
              @"a press at the grid's corner: the ring moved inside the grid");
        // There the pointer rests over a wedge, off the ring's centre: nothing may be picked before it moves.
        FMMouse edgeUp = {sizeof(FMMouse), FM_MOUSE_UP, FM_BUTTON_MIDDLE, 0, 310 - b[1].intValue, 110 - b[2].intValue};
        calls = [NSMutableArray array];
        surfaceMouse(surfaceCtx, &edgeUp);
        check(!has(@"hide") && !has(@"set_tool"), @"a press at the corner released at once: a tap, the ring stays open, no tool");
        FMMouse rdown = {sizeof(FMMouse), FM_MOUSE_DOWN, FM_BUTTON_RIGHT, 0, edgeUp.x, edgeUp.y};
        surfaceMouse(surfaceCtx, &rdown);
        check(has(@"hide") && !has(@"set_tool"), @"after a tap the right button cancels");
        pressCallback(plCtx, &edge);
        surfaceMouse(surfaceCtx, &edgeUp);
        FMMouse again = edgeUp;
        again.kind = FM_MOUSE_DOWN, again.button = FM_BUTTON_LEFT;
        calls = [NSMutableArray array];
        surfaceMouse(surfaceCtx, &again);
        check(has(@"hide") && !has(@"set_tool"), @"after a tap at the corner, a click where the pointer rests picks nothing");
        pressCallback(plCtx, &edge);
        usleep(400000);
        calls = [NSMutableArray array];
        surfaceMouse(surfaceCtx, &edgeUp);
        check(has(@"hide") && !has(@"set_tool"), @"the same press held 0.4 s without moving: cancelled, no tool");
        pressCallback(plCtx, &edge);
        FMMouse m3 = edgeUp, m5 = edgeUp;
        m3.kind = m5.kind = FM_MOUSE_MOVE, m3.button = m5.button = -1, m3.x += 6, m5.x += 10;
        calls = [NSMutableArray array];
        surfaceMouse(surfaceCtx, &m3);
        BOOL quiet = !has(@"note Playback");
        surfaceMouse(surfaceCtx, &m5);
        check(quiet && has(@"note Playback"), @"3 points from the press nothing is highlighted, 5 points: the wedge under it");
        m5.kind = FM_MOUSE_UP, m5.button = FM_BUTTON_MIDDLE;
        surfaceMouse(surfaceCtx, &m5);
        check([calls containsObject:@"set_tool 7"], @"then released: that wedge's tool (Playback)");

        // The paint, FL's colors from editor_color: shadow, ground, the hovered wedge, dividers, centre, outline,
        // icons, name.
        pressCallback(plCtx, &ctrl);
        FMMouse toDelete = move;
        toDelete.x = rx + 80, toDelete.y = ry;
        surfaceMouse(surfaceCtx, &toDelete);
        paints = [NSMutableArray array];
        surfacePaint(surfaceCtx, (FMSurface *)1, (FMCanvas *)1);
        NSArray *want = @[@"disc 180.0 188.0 38000000", @"disc 188.0 193.0 20000000", @"disc 193.0 199.0 10000000",
                          @"disc 0.0 184.0 FF3F484D", @"sector 1.047 1.745 FF586065"];
        BOOL order = paints.count == 5 + 9 + 2 + 9 + 1 && [[paints subarrayWithRange:NSMakeRange(0, 5)] isEqual:want];
        for (int i = 5; i < 14 && order; i++) order = [paints[i] isEqual:@"line 2 FF2C353A"];
        order = order && [paints[14] isEqual:@"disc 54.0 56.0 FF2C353A"] && [paints[15] isEqual:@"disc 182.0 184.0 FF1D262B"] &&
                [paints[16] isEqual:@"tool 0"] && [paints[24] isEqual:@"tool 7"] && [paints[25] isEqual:@"text Delete FFC9CFD3"];
        check(order, [@"the paint in FL's colors, wedge Delete hovered: " stringByAppendingString:[paints componentsJoinedByString:@", "]]);
        settings = @{@"radial.shadow": @"0", @"radial.show_name": @"0"};
        paints = [NSMutableArray array];
        surfacePaint(surfaceCtx, (FMSurface *)1, (FMCanvas *)1);
        check(paints.count == 22 && [paints[0] hasPrefix:@"disc 0.0 184.0"] && ![paints.lastObject hasPrefix:@"text"],
              @"shadow and name off: neither is painted");
        settings = nil;
        FMMouse home = move;
        home.x = rx, home.y = ry;
        surfaceMouse(surfaceCtx, &home);
        paints = [NSMutableArray array];
        surfacePaint(surfaceCtx, (FMSurface *)1, (FMCanvas *)1);
        BOOL bare = YES;
        for (NSString *call in paints) bare &= ![call hasPrefix:@"sector"] && ![call hasPrefix:@"text"];
        check(bare && paints.count == 3 + 1 + 9 + 2 + 9, @"the pointer back in the centre: no wedge, no name");
        surfaceMouse(surfaceCtx, &rdown);

        // After a tap only the ring itself picks: the square's corner, beyond the disc, highlights nothing and cancels.
        pressCallback(plCtx, &ctrl);
        surfaceMouse(surfaceCtx, &tap);
        FMMouse corner = move;
        corner.x = rx + 190, corner.y = ry - 190;
        calls = [NSMutableArray array];
        surfaceMouse(surfaceCtx, &corner);
        BOOL dark = !has(@"note Paint") && !has(@"note Delete");
        corner.kind = FM_MOUSE_DOWN, corner.button = FM_BUTTON_LEFT;
        surfaceMouse(surfaceCtx, &corner);
        check(dark && has(@"hide") && !has(@"set_tool"), @"after a tap, the square's corner off the disc: no highlight, a click cancels");

        // The command opens the ring for a click: no capture, the pointer counts at once.
        calls = [NSMutableArray array];
        commandRun(commandCtx, 0);
        NSString *opened = nil;
        for (NSString *c in calls) if ([c hasPrefix:@"show"]) opened = c;
        check([opened hasSuffix:@" 0"], [@"the command shows the ring without FL's capture: " stringByAppendingString:opened ?: @"none"]);
        surfaceMouse(surfaceCtx, &rdown);

        // After a tap the pointer leaving the ring clears the highlight.
        pressCallback(plCtx, &ctrl);
        surfaceMouse(surfaceCtx, &tap);
        surfaceMouse(surfaceCtx, &toDelete);
        FMMouse leave = {sizeof(FMMouse), FM_MOUSE_LEAVE, -1, 0, 0, 0};
        calls = [NSMutableArray array];
        surfaceMouse(surfaceCtx, &leave);
        check([calls containsObject:@"note Cancel"] && !has(@"hide"), @"after a tap, leaving the ring clears the highlight, the ring stays");
        surfaceMouse(surfaceCtx, &rdown);

        NSMutableDictionary *off = [NSMutableDictionary dictionary];
        for (NSString *t in @[@"draw", @"paint", @"delete", @"mute", @"slip", @"slice", @"select", @"zoom", @"playback"])
            off[[@"radial.show_" stringByAppendingString:t]] = @"0";
        settings = off;
        calls = [NSMutableArray array];
        check(!pressCallback(plCtx, &ctrl) && !has(@"show"), @"every tool turned off: the press stays FL's");
        commandRun(commandCtx, 0);
        check(has(@"note Radial Tools: every tool is turned off"), @"and the command says so");
        settings = nil;

        // The Piano roll: its own claim, surface, tools and current tool; the Playlist's untouched.
        calls = [NSMutableArray array];
        check(prPressCallback(prCtx, &ctrl) == 1 && has(@"surface 2") && has(@"prshow") && !has(@"set_tool"),
              @"Control + middle in the Piano roll opens the Piano roll's ring on its own surface");
        paints = [NSMutableArray array];
        surfacePaint(surfaceCtx, (FMSurface *)2, (FMCanvas *)1);
        NSArray *prTools = [paints filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"SELF BEGINSWITH 'tool'"]];
        check([prTools isEqual:@[@"tool 0", @"tool 1", @"tool 10", @"tool 2", @"tool 9", @"tool 6", @"tool 4", @"tool 5", @"tool 7"]],
              [@"the Piano roll's ring shows its toolbar's tools in order: " stringByAppendingString:[prTools componentsJoinedByString:@", "]]);
        FMMouse third = move, thirdUp = up;  // wedge 2 of 9: Paint in drum sequencer mode (tool 10)
        third.x = thirdUp.x = rx + 79, third.y = thirdUp.y = ry - 14;  // 80 degrees from up
        calls = [NSMutableArray array];
        surfaceMouse(surfaceCtx, &third), surfaceMouse(surfaceCtx, &thirdUp);
        check([calls containsObject:@"pr_set_tool 10"] && !has(@"set_tool") && [calls containsObject:@"note Paint in drum sequencer mode"],
              @"a pick in the Piano roll's ring sets the Piano roll's tool (10), FL's full name in the hint bar, the Playlist's untouched");
        settings = @{@"radial.piano_roll": @"0"};
        calls = [NSMutableArray array];
        check(!prPressCallback(prCtx, &ctrl) && !has(@"prshow") && pressCallback(plCtx, &ctrl) == 1,
              @"Piano roll switched off: its press stays FL's, the Playlist's still opens");
        surfaceMouse(surfaceCtx, &rdown);
        settings = @{@"radial.pr_show_step": @"0", @"radial.show_draw": @"0"};
        prPressCallback(prCtx, &ctrl);
        paints = [NSMutableArray array];
        surfacePaint(surfaceCtx, (FMSurface *)2, (FMCanvas *)1);
        prTools = [paints filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"SELF BEGINSWITH 'tool'"]];
        check(prTools.count == 8 && ![prTools containsObject:@"tool 10"] && [prTools containsObject:@"tool 0"],
              @"the Piano roll's tool switches filter its ring only (the Playlist's Draw switch doesn't)");
        surfaceMouse(surfaceCtx, &rdown);
        settings = nil;
        activeEditor = FM_EDITOR_PIANO_ROLL;
        calls = [NSMutableArray array];
        commandRun(commandCtx, 0);
        check(has(@"prshow") && !has(@"show "), @"the command opens the ring in the editor FL's keys go to (the Piano roll)");
        surfaceMouse(surfaceCtx, &rdown);
        activeEditor = 0;
        calls = [NSMutableArray array];
        commandRun(commandCtx, 0);
        check(has(@"show ") && !has(@"prshow"), @"neither editor focused: the command opens the Playlist's ring");
        surfaceMouse(surfaceCtx, &rdown);

        // A trigger press always opens a fresh ring: in the editor whose ring is open (after a tap), and in the other.
        pressCallback(plCtx, &ctrl);
        surfaceMouse(surfaceCtx, &tap);
        FMMouse again2 = ctrl;
        again2.x = 1000, again2.y = 700;
        calls = [NSMutableArray array];
        check(pressCallback(plCtx, &again2) == 1 && has(@"hide") && has(@"show 7") && !has(@"set_tool"),
              @"after a tap, a trigger press in the same editor closes the ring and opens a fresh one there");
        FMMouse plainPr = ctrl;
        plainPr.keys = 0;
        calls = [NSMutableArray array];
        check(!prPressCallback(prCtx, &plainPr) && !has(@"hide"), @"a plain press in the other editor stays FL's (the ring closes through FL's click)");
        check(prPressCallback(prCtx, &ctrl) == 1 && has(@"hide") && has(@"prshow"), @"a trigger press in the other editor moves the ring there");
        surfaceMouse(surfaceCtx, &rdown);
        settings = @{@"radial.playlist": @"0"};
        calls = [NSMutableArray array];
        check(!pressCallback(plCtx, &ctrl) && !has(@"show"), @"Playlist switched off: its press stays FL's");
        // The tap length and the move to pick are settings.
        settings = @{@"radial.tap": @"200"};
        pressCallback(plCtx, &ctrl);
        usleep(250000);
        calls = [NSMutableArray array];
        surfaceMouse(surfaceCtx, &tap);
        check(has(@"hide"), @"tap length 0.2 s: a release after 0.25 s without moving cancels");
        settings = @{@"radial.threshold": @"8"};
        pressCallback(plCtx, &edge);  // the pointer rests over a wedge (Playback), off the ring's centre
        FMMouse six = edgeUp, ten = edgeUp;  // 6 and 10 points from the press, 2 px a point
        six.kind = ten.kind = FM_MOUSE_MOVE, six.button = ten.button = -1, six.x += 12, ten.x += 20;
        calls = [NSMutableArray array];
        surfaceMouse(surfaceCtx, &six);
        BOOL still = !has(@"note Playback");
        surfaceMouse(surfaceCtx, &ten);
        check(still && has(@"note Playback"), @"move to pick 8 points: 6 points from the press count for nothing, 10 do");
        surfaceMouse(surfaceCtx, &rdown);
        settings = nil;
        // Both editors hidden (FL hides a closed Playlist): the command says so instead of opening an unseen ring.
        gridHidden = 1;
        calls = [NSMutableArray array];
        commandRun(commandCtx, 0);
        check(!has(@"show") && !has(@"prshow") && has(@"note Radial Tools: open the Playlist or the Piano roll first"),
              @"no editor shown: the command opens nothing and says why");
        gridHidden = 0;
    }
}

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc < 3) { fprintf(stderr, "usage: radial_test <radial.dylib> <mods/radial>\n"); return 64; }
        geometry();
        rules();
        palette();
        manifest(@(argv[2]));
        onHost(@(argv[1]));
        printf("radial: %d passed, %d failed\n", passed, failed);
        return failed != 0;
    }
}
