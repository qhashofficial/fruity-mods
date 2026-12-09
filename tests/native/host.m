// Fake FL for the native tests: a Cocoa app named OsxFL that gets build/platform/fruitymods.dylib through
// DYLD_INSERT_LIBRARIES as FL does, runs one scenario against the platform and exits by itself (within 15 s).
// It never takes focus (accessory app) and closes the platform's alerts (their text is in fruitymods.log).
// Usage: OsxFL <scenario>. Prints PASS/FAIL lines; exit status = number of failures.
#import <Cocoa/Cocoa.h>
#import <CoreMIDI/CoreMIDI.h>
#import <dlfcn.h>
#import "bridge.h"
#import "settings.h"

#import "host_util.h"

int failures;

static NSMutableDictionary<NSString *, void (^)(void)> *gScenarios;

void FLMTestScenario(NSString *name, void (^run)(void)) {
    if (!gScenarios) gScenarios = [NSMutableDictionary dictionary];
    gScenarios[name] = [run copy];
}




static NSString *env(NSString *name) { return NSProcessInfo.processInfo.environment[name] ?: @""; }

static NSString *text(NSString *path) {
    return [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil] ?: @"";
}

static NSString *logPath(void) { return [env(@"FLMODS_LOG_DIR") stringByAppendingPathComponent:@"fruitymods.log"]; }

static BOOL logSays(NSString *s, double seconds) {
    return waitFor(seconds, ^{ return [text(logPath()) containsString:s]; });
}

static BOOL peerSays(NSString *s, double seconds) {
    return waitFor(seconds, ^{ return [text(env(@"TEST_PEER_OUT")) containsString:s]; });
}

static FLMBridge *bridge(void) { return [NSClassFromString(@"FLMBridge") shared]; }
static FLMSettings *settingsObject(void) { return [NSClassFromString(@"FLMSettings") shared]; }

static NSString *supportFile(NSString *name) { return [env(@"FLMODS_SUPPORT_DIR") stringByAppendingPathComponent:name]; }

static NSDictionary *fileJSON(NSString *path) {
    NSData *data = [NSData dataWithContentsOfFile:path];
    return data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
}

// JSON true/false exactly (NSNumber's isEqual: would also accept 1/0).
static BOOL isBool(id value, BOOL expected) {
    return value && CFGetTypeID((__bridge CFTypeRef)value) == CFBooleanGetTypeID() && [value boolValue] == expected;
}

static NSDictionary *allSettings(void) {
    __block NSDictionary *all;
    onMain(^{ all = settingsObject().all; });
    return all;
}

// platform.json's and Sync's defaults (mods/sync/mod.json): the values with Sync installed.
static NSDictionary *expectedDefaults(void) {
    return @{
        @"ableton_mode": @YES, @"bus_name_template": @"Group {n}", @"bus_color": @"#9C3D65", @"bus_dock": @"middle", @"group_colors": @"children",
        @"group_separators": @YES, @"group_color_mode": @"rotate", @"new_project_mixer_tracks": @"50", @"log_level": @"info",
        @"platform.backup_on_open": @YES, @"platform.backup_keep": @"10",
        @"chain_panel": @YES, @"panel_keep_master": @YES, @"header_knobs": @YES, @"track_meters": @YES, @"unsync_mark": @YES,
        @"panel_pick_with": @"menu", @"panel_slot_right_click": @"fl",
        @"sync.add_button": @YES, @"sync.fl_instrument_tracks": @YES, @"sync.instrument_colors": @"palette",
        @"sync.open_instrument": @YES, @"sync.recent_shown": @"5", @"sync.picker_on_track": @YES, @"sync.pattern_icons": @YES, @"sync.pattern_guard": @YES,
        @"sync.ghost": @YES, @"sync.save_pattern_sync": @YES, @"sync.copy_with_preset": @YES, @"sync.used_track": @"below",
        @"sync.old_projects": @"keep",
        @"shortcuts": @{
            @"create_bus": @"ctrl+g", @"remove_bus": @"ctrl+shift+g", @"ableton_mode": @"ctrl+shift+a", @"automation": @"ctrl+a",
            @"chain_panel": @"ctrl+d", @"layout": @"ctrl+l", @"settings": @"ctrl+,",
            @"add_sync_track": @"", @"add_unsync_track": @"", @"toggle_unsync": @"", @"add_instrument": @"",
            @"duplicate_track": @"", @"duplicate_track_empty": @"", @"copy_track": @"ctrl+c", @"copy_track_empty": @"ctrl+shift+c",
            @"paste_track": @"ctrl+v", @"sync_pattern": @"",
        },
    };
}


static NSWindow *settingsWindow(void) {
    __block NSWindow *window;
    waitFor(2, ^{
        onMain(^{
            for (NSWindow *w in NSApp.windows)
                if ([w.title isEqual:@"Mods"] && w.visible) window = w;
        });
        return (BOOL)(window != nil);
    });
    return window;
}

// Sends through the platform's bridge, waits for the reply; *seconds = time until the callback ran.
static NSDictionary *request(NSDictionary *cmd, NSString **error, double *seconds) {
    __block NSDictionary *result;
    __block NSString *err = @"no reply callback in 5 s";
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    NSDate *start = [NSDate date];
    [bridge() send:cmd reply:^(NSDictionary *r, NSString *e) {
        result = r;
        err = e;
        dispatch_semaphore_signal(done);
    }];
    dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC));
    *seconds = -start.timeIntervalSinceNow;
    *error = err;
    return result;
}

static NSMenuItem *modsItem(NSString *title, double seconds) {
    __block NSMenuItem *item;
    waitFor(seconds, ^{
        onMain(^{ item = [[NSApp.mainMenu itemWithTitle:@"Mods"].submenu itemWithTitle:title]; });
        return (BOOL)(item != nil);
    });
    return item;
}

static void click(NSMenuItem *item) {
    onMain(^{ [item.menu performActionForItemAtIndex:[item.menu indexOfItem:item]]; });
}


static void guard(void) {
    check(![NSFileManager.defaultManager fileExistsAtPath:supportFile(@"state/run")], @"no run-state folder outside OsxFL");
    check(NSClassFromString(@"FLMBridge") != nil, @"dylib is loaded into a process not named OsxFL");
    check(getenv("DYLD_INSERT_LIBRARIES") == NULL, @"DYLD_INSERT_LIBRARIES is removed there too");
    usleep(500000);
    check(![NSFileManager.defaultManager fileExistsAtPath:logPath()], @"the mod stays off outside OsxFL (no log)");
    check(modsItem(@"Status", 0) == nil, @"no Mods menu outside OsxFL");
}

static void hello(void) {
    FLMBridge *b = bridge();
    check(getenv("DYLD_INSERT_LIBRARIES") == NULL, @"DYLD_INSERT_LIBRARIES removed for FL's child processes");
    check(logSays(@"mod loaded", 1), @"fruitymods.log has \"mod loaded\"");
    check(waitFor(10, ^{ return b.scriptReady; }), @"script_ready from the script sets scriptReady");

    NSString *err;
    double t;
    NSDictionary *r = request(@{@"cmd": @"hello", @"name": @"Bas ü 🥁"}, &err, &t);
    check(!err && [r[@"name"] isEqual:@"Bas ü 🥁"] && [r[@"api"] isEqual:@42],
          [NSString stringWithFormat:@"hello round trip keeps \"Bas ü 🥁\" (error %@)", err]);
    check(peerSays(@"ascii ok", 1), @"the request reached the script as 7-bit ASCII with \\u escapes");

    NSData *(*encode)(NSDictionary *) = (NSData * (*)(NSDictionary *)) dlsym(RTLD_DEFAULT, "FLMEncode");
    NSString *odd = [NSString stringWithFormat:@"Bas ü 🥁 /\"\\\t%C%C", (unichar)1, (unichar)0x7F];
    NSMutableString *hex = [NSMutableString new];
    NSData *bytes = encode ? encode(@{@"a": @1, @"name": odd}) : nil;
    for (NSUInteger i = 0; i < bytes.length; i++) [hex appendFormat:@"%02x", ((const uint8_t *)bytes.bytes)[i]];
    check([hex isEqual:env(@"TEST_PY_HEX")], @"FLMEncode gives the same bytes as the script's encode");

    NSString *pad = [@"" stringByPaddingToLength:2000 withString:@"x" startingAtIndex:0];
    request(@{@"cmd": @"echo", @"pad": pad}, &err, &t);
    check([err isEqual:@"request too large"] && t < 0.5, @"a request over 1024 bytes is refused at once");

    check(peerSays(@"got dev_on", 2), @"dev_on is sent on script_ready with FLMODS_DEV=1");
    check(![text(env(@"TEST_PEER_OUT")) containsString:@"got echo"], @"the refused request never reached the script");

    __block NSArray *results;
    __block NSString *allError = @"(done not called)";
    dispatch_semaphore_t all = dispatch_semaphore_create(0);
    [b sendAll:@[@{@"cmd": @"echo", @"pad": @"a"}, @{@"cmd": @"echo", @"pad": @"b"}, @{@"cmd": @"echo", @"pad": pad}, @{@"cmd": @"echo", @"pad": @"c"}]
          done:^(NSArray *r, NSString *e) {
              results = r;
              allError = e;
              dispatch_semaphore_signal(all);
          }];
    dispatch_semaphore_wait(all, dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC));
    check(!results && [allError isEqual:@"echo: request too large"], [NSString stringWithFormat:@"sendAll stops at the first error (%@)", allError]);
    [b sendAll:@[@{@"cmd": @"echo", @"pad": @"a"}, @{@"cmd": @"echo", @"pad": @"b"}] done:^(NSArray *r, NSString *e) {
        results = r;
        allError = e;
        dispatch_semaphore_signal(all);
    }];
    dispatch_semaphore_wait(all, dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC));
    check(!allError && [[results valueForKey:@"pad"] isEqual:(@[@"a", @"b"])], @"sendAll gives every reply in order");

    NSMenuItem *status = modsItem(@"Status", 3);
    check(status != nil, @"Mods menu has Status");
    click(status);
    check(logSays(@"alert: FL Mods script is running", 3), @"Mods > Status shows the script's hello");
    neverActive();
}

static void timeout(void) {
    FLMBridge *b = bridge();
    check(waitFor(10, ^{ return b.scriptReady; }), @"script_ready sets scriptReady");
    usleep(1100000);  // past the first second after script_ready, when requests wait (scenario stale)
    NSString *err;
    double t;
    request(@{@"cmd": @"hello"}, &err, &t);
    check([err isEqual:@"timeout"] && t >= 1.9 && t <= 2.5,
          [NSString stringWithFormat:@"a silent script gives \"timeout\" after %.2f s (error %@)", t, err]);
    check(!b.scriptReady, @"scriptReady is NO after the timeout");
    check(waitFor(3, ^{ return b.scriptReady; }), @"the next valid reply sets scriptReady again");

    click(modsItem(@"Status", 3));
    check(logSays(@"alert: The dev script isn't running: bind its MIDI input in F10", 3),
          @"Mods > Status alerts when the script doesn't answer");
    neverActive();
}

// stale (peer nohello): FL hands the script what the platform sends only once the script's OnInit has returned, so a
// request made within a second of script_ready waits out that second; a timeout sets scriptReady to NO only when
// no reply has come since that request went out.
static void stale(void) {
    FLMBridge *b = bridge();
    check(waitFor(10, ^{ return b.scriptReady; }), @"script_ready sets scriptReady");
    NSDate *ready = [NSDate date];
    NSString *err;
    double t;
    request(@{@"cmd": @"echo", @"pad": @"x"}, &err, &t);
    check(!err && -ready.timeIntervalSinceNow >= 0.8,
          [NSString stringWithFormat:@"a request right after script_ready waits out its first second (answered after %.2f s)", -ready.timeIntervalSinceNow]);
    __block NSString *helloError = @"(no callback)";
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    [b send:@{@"cmd": @"hello"} reply:^(NSDictionary *r, NSString *e) {
        helloError = e;
        dispatch_semaphore_signal(done);
    }];
    usleep(300000);
    request(@{@"cmd": @"echo", @"pad": @"y"}, &err, &t);
    dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC));
    check([helloError isEqual:@"timeout"] && b.scriptReady, @"an unanswered hello times out, but the echo answered after it was sent keeps scriptReady");
    request(@{@"cmd": @"hello"}, &err, &t);
    check([err isEqual:@"script not answering"] && b.scriptReady, @"right after a timeout a hello is held back, not sent (the back-off)");
    usleep(2100000);
    request(@{@"cmd": @"hello"}, &err, &t);
    check([err isEqual:@"timeout"] && !b.scriptReady,
          [NSString stringWithFormat:@"after the back-off, a timeout with no reply since its request went out sets scriptReady to NO (%@)", err]);
}

// restart (peer restart): a request lost because the script started again (FL re-inits it after loading a
// project) fails with "script restarted" and leaves scriptReady alone.
static void restart(void) {
    FLMBridge *b = bridge();
    check(waitFor(10, ^{ return b.scriptReady; }), @"script_ready sets scriptReady");
    NSString *err;
    double t;
    request(@{@"cmd": @"hello"}, &err, &t);
    check([err isEqual:@"script restarted"] && b.scriptReady,
          [NSString stringWithFormat:@"a request the script lost by starting again fails with \"script restarted\", scriptReady stays (%@)", err]);
    check(![text(logPath()) containsString:@"no reply from the script"], @"and the log at level info doesn't call it a missing reply");
}

static void selftest(void) {
    check(logSays(@"selftest echo ok 1024", 10), @"FLMODS_SELFTEST=echo logs \"selftest echo ok 1024\"");
    check(peerSays(@"split 1024 bytes into 3 packets", 1), @"that 1024-byte reply came in 3 packets and was reassembled");
}

// Readers for the mods window's parts (platform/ui/mods_view.h), which `part` (host_util.h) finds by identifier.

static id valueOf(NSView *view) {
    __block id value;
    onMain(^{ value = view.accessibilityValue; });
    return value;
}


static NSView *contentOf(NSWindow *window) {
    __block NSView *view;
    onMain(^{ view = window.contentView; });
    return view;
}

static CGFloat topOf(NSView *view) {
    __block CGFloat y;
    onMain(^{ y = view ? NSMinY(view.frame) : -1; });
    return y;
}

static void settings(void) {
    NSString *path = supportFile(@"settings.json");
    check(![NSFileManager.defaultManager fileExistsAtPath:path],
          @"nothing is written on first start: a default stays the platform's own until the setting is changed");
    check([allSettings() isEqual:expectedDefaults()], @"the values: the platform's and Sync's defaults");
    onMain(^{ [settingsObject() setSetting:@NO forKey:@"ableton_mode"]; });
    check(isBool(fileJSON(path)[@"ableton_mode"], NO), @"setSetting saves the file");

    click(modsItem(@"Settings…", 3));
    NSWindow *window = settingsWindow();
    check(window != nil, @"Mods > Settings… opens the mods window");
    NSView *root = contentOf(window);
    check([label(part(root, @"log_level=info")) isEqual:@"info"] && [label(part(root, @"log_level=debug")) isEqual:@"debug"] &&
              isBool(valueOf(part(root, @"log_level=info")), YES),
          @"it opens on the Fruity Mods page: its log levels are info and debug, info selected");
    press(part(root, @"mod.sync"));
    NSView *box = part(root, @"ableton_mode");
    NSTextField *busName = (NSTextField *)part(root, @"bus_name_template");
    check([label(part(root, @"label.ableton_mode")) isEqual:@"Sync mode"] && isBool(valueOf(box), NO) && [label(box) isEqual:@"Off"] &&
              [busName.stringValue isEqual:@"Group {n}"],
          @"Sync Workflow's page shows the current values (Sync mode Off, the bus name)");
    press(box);
    check(isBool(fileJSON(path)[@"ableton_mode"], YES) && isBool(valueOf(box), YES), @"its Sync mode box saves the setting and shows it");
    onMain(^{
        busName.stringValue = @"GRP {n}";
        [busName sendAction:busName.action to:busName.target];
    });
    check([fileJSON(path)[@"bus_name_template"] isEqual:@"GRP {n}"], @"its bus name field saves the setting");
    NSView *chainBox = part(root, @"chain_panel"), *knobsBox = part(root, @"header_knobs");
    check(isBool(valueOf(chainBox), YES) && isBool(valueOf(knobsBox), YES), @"its Chain panel and Track knobs boxes show the defaults, on");
    press(chainBox);
    press(knobsBox);
    check(isBool(fileJSON(path)[@"chain_panel"], NO) && isBool(fileJSON(path)[@"header_knobs"], NO), @"its Chain panel and Track knobs boxes save the settings");
    NSTextField *create = (NSTextField *)part(root, @"shortcuts/create_bus");
    onMain(^{
        create.stringValue = @"ctrl+b ";
        [create sendAction:create.action to:create.target];
    });
    NSMutableDictionary *expected = [expectedDefaults()[@"shortcuts"] mutableCopy];
    expected[@"create_bus"] = @"ctrl+b";
    check([fileJSON(path)[@"shortcuts"] isEqual:@{@"create_bus": @"ctrl+b"}] && [allSettings()[@"shortcuts"] isEqual:expected],
          [NSString stringWithFormat:@"a shortcut field saves its entry of shortcuts alone, the others keep their defaults (%@)",
                                     fileJSON(path)[@"shortcuts"]]);
    onMain(^{ [settingsObject() setSetting:@NO forKey:@"ableton_mode"]; });
    check(isBool(valueOf(box), NO), @"a change made elsewhere (the Mods menu, a shortcut) shows at once");

    press(part(root, @"close"));
    __block BOOL visible;
    onMain(^{ visible = window.visible; });
    check(window != nil && !visible, @"its close button closes it");
    onMain(^{ [settingsObject() setSetting:@YES forKey:@"ableton_mode"]; });
    click(modsItem(@"Settings…", 0));
    press(part(root, @"mod.sync"));
    check(window != nil && settingsWindow() == window && isBool(valueOf(part(root, @"ableton_mode")), YES),
          @"it opens again as the same window with current values (Sync mode on, as set while it was closed)");
    press(part(root, @"close"));
    neverActive();
}

// mods: the mods window with two mods in the support folder (run.sh): "fake" (tests/native/fakemods/fake.c, on the
// public SDK) loads, registers a command and reads its flag; its manifest declares two settings; "old" is made for
// another FL build.
static void mods(void) {
    NSString *path = supportFile(@"settings.json");
    NSArray<NSString *> *(*names)(void) = dlsym(RTLD_DEFAULT, "FLMCommandNames");
    check(names && [names() containsObject:@"fake.hello"], @"the fake mod's command is fake.hello");
    NSArray<NSDictionary *> *(*status)(void) = dlsym(RTLD_DEFAULT, "FLMModsStatus");
    NSArray *loaded = [[status() filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"state == 'loaded'"]] valueForKey:@"id"];
    check([loaded isEqual:(@[@"sync", @"fake"])], [NSString stringWithFormat:@"Sync (order 10) and the fake mod loaded, in that order (%@)", loaded]);
    // FL's build; the fake FL's comes from host.plist
    NSString *build = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleVersion"] ?: @"unknown";
    check([text(supportFile(@"mods/fake/started")) isEqual:[NSString stringWithFormat:@"fake %@ 0.2 flag=1", build]],
          [NSString stringWithFormat:@"its entry ran with its host table; its flag read its manifest default, true (%@)",
                                     text(supportFile(@"mods/fake/started"))]);
    NSMutableArray<NSString *> *posted = [NSMutableArray array];  // main thread
    onMain(^{
        [NSNotificationCenter.defaultCenter addObserverForName:@"FLMSettingsChanged" object:nil queue:nil
                                                    usingBlock:^(NSNotification *n) { [posted addObject:n.object]; }];
    });
    click(modsItem(@"Settings…", 3));
    NSWindow *window = settingsWindow();
    check(window != nil, @"Mods > Settings… opens the mods window");
    NSView *root = contentOf(window), *core = part(root, @"mod.platform"), *fake = part(root, @"mod.fake"), *old = part(root, @"mod.old");
    check(core && fake && old && topOf(core) < topOf(fake) && topOf(fake) < topOf(old) && !part(root, @"switch.platform"),
          @"the list: Fruity Mods first (no switch), then the support folder's mods");
    check([label(fake) isEqual:@"Fake mod 1.2.0"] && [valueOf(fake) isEqual:@"on"] && isBool(valueOf(part(root, @"switch.fake")), YES),
          [NSString stringWithFormat:@"a loaded mod: name and version from its mod.json, on, its switch on (%@, %@)", label(fake), valueOf(fake)]);
    check([valueOf(old) hasPrefix:@"refused: made for FL 25.1.0.1000, this is FL "],
          [NSString stringWithFormat:@"a refused mod shows its reason (%@)", valueOf(old)]);

    press(fake);
    NSView *flag = part(root, @"fake.flag");
    check([label(part(root, @"page.title")) isEqual:@"Fake mod"] && [label(part(root, @"label.fake.flag")) isEqual:@"A flag"] &&
              [label(part(root, @"help.fake.flag")) isEqual:@"Help of the flag."] && isBool(valueOf(flag), YES) &&
              isBool(valueOf(part(root, @"fake.mode=a")), YES) && !fileJSON(path)[@"fake.flag"],
          @"its page: its settings with label and help, showing their defaults (nothing in settings.json yet)");
    press(flag);
    __block NSArray *keys;
    onMain(^{ keys = [posted copy]; });
    check(isBool(fileJSON(path)[@"fake.flag"], NO) && [keys isEqual:@[@"fake.flag"]] && isBool(valueOf(flag), NO),
          @"its checkbox writes settings.json, posts FLMSettingsChanged and shows the new value");
    press(part(root, @"fake.mode=b"));
    check([fileJSON(path)[@"fake.mode"] isEqual:@"b"] && isBool(valueOf(part(root, @"fake.mode=b")), YES) &&
              isBool(valueOf(part(root, @"fake.mode=a")), NO),
          @"a choice writes its value and shows it");

    press(part(root, @"switch.fake"));
    check([fileJSON(path)[@"mods.disabled"] isEqual:@[@"fake"]] && [valueOf(part(root, @"mod.fake")) isEqual:@"needs restart"] &&
              isBool(valueOf(part(root, @"switch.fake")), NO),
          @"the mod's switch writes mods.disabled; the mod still runs: needs restart");
    press(part(root, @"switch.fake"));
    check([fileJSON(path)[@"mods.disabled"] isEqual:@[]] && [valueOf(part(root, @"mod.fake")) isEqual:@"on"], @"switched back: on");
    press(part(root, @"mod.old"));
    check([label(part(root, @"page.state")) isEqual:valueOf(part(root, @"mod.old"))] &&
              [label(part(root, @"page.message")) isEqual:@"Its settings show while it runs."],
          @"the refused mod's page: the reason, and no settings");
    press(part(root, @"switch.old"));
    check([fileJSON(path)[@"mods.disabled"] isEqual:@[@"old"]] && [valueOf(part(root, @"mod.old")) isEqual:@"off"], @"a refused mod switched off: off");

    press(part(root, @"mod.fake"));
    __block BOOL saved;
    onMain(^{ saved = savePNG(render(root), @"build/test/mods-window-host.png"); });
    check(saved, @"the window is rendered to build/test/mods-window-host.png");
    press(part(root, @"close"));
    neverActive();
}

static void corrupt(void) {
    check([text(supportFile(@"settings.json.bad")) isEqual:@"{not json"], @"a corrupt settings.json is kept as settings.json.bad");
    check(![NSFileManager.defaultManager fileExistsAtPath:supportFile(@"settings.json")], @"and nothing written in its place");
    check([allSettings() isEqual:expectedDefaults()], @"the mod runs on the defaults");
    check(logSays(@"settings.json.bad", 1), @"the log says so");
}

static void unknown(void) {
    NSDictionary *all = allSettings();
    check(isBool(all[@"ableton_mode"], YES) && [all[@"future_option"] isEqual:@7], @"file values and unknown keys are loaded");
    check([all[@"shortcuts"][@"create_bus"] isEqual:@"ctrl+b"] && [all[@"shortcuts"][@"remove_bus"] isEqual:@"ctrl+shift+g"] &&
              [all[@"shortcuts"][@"future_cmd"] isEqual:@"ctrl+f"],
          @"shortcuts from the file are merged into the defaults");
    check([all[@"bus_color"] isEqual:@"#9C3D65"], @"a value of the wrong type falls back to the default");
    onMain(^{ [settingsObject() setSetting:@"GRP {n}" forKey:@"bus_name_template"]; });
    NSDictionary *file = fileJSON(supportFile(@"settings.json"));
    check([file[@"bus_name_template"] isEqual:@"GRP {n}"] && [file[@"future_option"] isEqual:@7] &&
              [file[@"shortcuts"][@"future_cmd"] isEqual:@"ctrl+f"],
          @"saving keeps the unknown keys");
    check(![NSFileManager.defaultManager fileExistsAtPath:supportFile(@"settings.json.bad")], @"a valid file is not moved away");
}

// keys: an offscreen window made key for AppKit's routing (the app itself never becomes active),
// whose first responder records every keyDown that reaches it.
@interface FLMTestKeyWindow : NSWindow
@end
@implementation FLMTestKeyWindow
- (BOOL)canBecomeKeyWindow { return YES; }
@end

static NSMutableArray<NSString *> *received;  // "view g" / "text g"; main thread

@interface FLMTestKeyView : NSView
@end
@implementation FLMTestKeyView
- (BOOL)acceptsFirstResponder { return YES; }
- (void)keyDown:(NSEvent *)event { [received addObject:[@"view " stringByAppendingString:event.charactersIgnoringModifiers]]; }
@end

@interface FLMTestTextView : NSTextView
@end
@implementation FLMTestTextView
- (void)keyDown:(NSEvent *)event { [received addObject:[@"text " stringByAppendingString:event.charactersIgnoringModifiers]]; }
@end

static NSEvent *keyEvent(NSWindow *window, NSString *key, NSEventModifierFlags mods, BOOL repeat) {
    return [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:mods timestamp:0
                        windowNumber:window.windowNumber context:nil characters:key charactersIgnoringModifiers:key
                           isARepeat:repeat keyCode:0];
}

// Posts a keyDown to the event queue, where the platform's key monitor sees it, and a plain "~" behind it.
// Returns what reached the first responder once the "~" has (so the key itself is fully handled).
static NSArray<NSString *> *typeKey(NSWindow *window, NSString *key, NSEventModifierFlags mods, BOOL repeat) {
    onMain(^{
        [received removeAllObjects];
        [NSApp postEvent:keyEvent(window, key, mods, repeat) atStart:NO];
        [NSApp postEvent:keyEvent(window, @"~", 0, NO) atStart:NO];
    });
    __block NSArray<NSString *> *got;
    if (!waitFor(2, ^{
            onMain(^{ got = [received copy]; });
            return [got.lastObject hasSuffix:@" ~"];
        }))
        return @[@"the \"~\" behind it never arrived"];
    return [got subarrayWithRange:NSMakeRange(0, got.count - 1)];
}

static void keys(void) {
    NSDictionary *(*parse)(NSString *) = dlsym(RTLD_DEFAULT, "FLMShortcutParse");
    BOOL (*matches)(NSString *, NSEvent *) = dlsym(RTLD_DEFAULT, "FLMShortcutMatches");
    void (*registerCommand)(NSString *, NSString *, void (^)(int)) = dlsym(RTLD_DEFAULT, "FLMCommandRegister");
    void (*menuAdd)(NSString *, NSString *, void (^)(void)) = dlsym(RTLD_DEFAULT, "FLMMenuAdd");
    check(parse && matches && registerCommand && menuAdd, @"the dylib has FLMShortcutParse, FLMShortcutMatches, FLMCommandRegister");
    if (!(parse && matches && registerCommand && menuAdd)) return;
    NSEventModifierFlags ctrl = NSEventModifierFlagControl, shift = NSEventModifierFlagShift;
    check([parse(@"ctrl+shift+g") isEqual:(@{@"mods": @(ctrl | shift), @"key": @"g"})], @"\"ctrl+shift+g\" is Control+Shift and g");
    check([parse(@"ctrl+,") isEqual:(@{@"mods": @(ctrl), @"key": @","})], @"\"ctrl+,\" is Control and ,");
    check(!parse(@"cmd+g") && !parse(@"ctrl+") && !parse(@""), @"\"cmd+g\", \"ctrl+\" and \"\" are not shortcuts");
    NSEvent *ctrlShiftG = keyEvent(nil, @"G", ctrl | shift, NO), *ctrlCmdG = keyEvent(nil, @"g", ctrl | NSEventModifierFlagCommand, NO);
    check(matches(@"ctrl+shift+g", ctrlShiftG) && !matches(@"ctrl+g", ctrlShiftG), @"Control+Shift+G matches \"ctrl+shift+g\", not \"ctrl+g\"");
    check(!matches(@"ctrl+g", ctrlCmdG) && !matches(@"ctrl+shift+g", ctrlCmdG), @"Control+Command+G matches nothing");

    NSMutableArray<NSString *> *commands = [NSMutableArray new];  // main thread
    __block int probeFired = 0;
    registerCommand(@"test_b", @"A test command", ^(int track) { [commands addObject:[NSString stringWithFormat:@"test_b %d", track]]; });
    onMain(^{
        NSMutableDictionary *shortcuts = [settingsObject().all[@"shortcuts"] mutableCopy];
        shortcuts[@"test_b"] = @"ctrl+b";
        shortcuts[@"nobody"] = @"ctrl+y";
        [settingsObject() setSetting:shortcuts forKey:@"shortcuts"];
    });
    menuAdd(@"Probe", @"", ^{ probeFired++; });
    __block FLMTestKeyWindow *window;
    __block FLMTestKeyView *view;
    __block FLMTestTextView *textView;
    onMain(^{
        received = [NSMutableArray new];
        window = [[FLMTestKeyWindow alloc] initWithContentRect:NSMakeRect(-3000, -3000, 200, 100) styleMask:NSWindowStyleMaskBorderless
                                                        backing:NSBackingStoreBuffered defer:NO];
        view = [[FLMTestKeyView alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
        textView = [[FLMTestTextView alloc] initWithFrame:NSMakeRect(0, 0, 100, 50)];
        [view addSubview:textView];
        window.contentView = view;
        [window makeKeyAndOrderFront:nil];
        [window makeFirstResponder:view];
    });
    // The Mods menu shows each command's shortcut on its item: an item showing Control+B must never fire from the key,
    // which already ran the command.
    NSMenuItem *probe = modsItem(@"Probe", 3);
    onMain(^{
        probe.keyEquivalent = @"b";
        probe.keyEquivalentModifierMask = ctrl;
    });
    __block NSArray<NSString *> *ran;
    NSArray<NSString *> *(^commandsSoFar)(void) = ^{
        onMain(^{ ran = [commands copy]; });
        return ran;
    };

    NSArray<NSString *> *got = typeKey(window, @"b", ctrl, NO);
    check([commandsSoFar() isEqual:@[@"test_b 0"]] && got.count == 0,
          [NSString stringWithFormat:@"Control+B runs the registered test_b once and is swallowed (first responder got [%@])",
                                     [got componentsJoinedByString:@", "]]);
    got = typeKey(window, @"x", ctrl, NO);
    check([got isEqual:@[@"view x"]] && commandsSoFar().count == 1, @"Control+X, no shortcut, reaches the first responder");
    got = typeKey(window, @"y", ctrl, NO);
    check([got isEqual:@[@"view y"]] && commandsSoFar().count == 1, @"Control+Y, a shortcut naming no registered command, is passed on");
    got = typeKey(window, @"a", ctrl, NO);
    check([got isEqual:@[@"view a"]] && commandsSoFar().count == 1, @"Control+A (automation, no command) is passed on to FL");
    got = typeKey(window, @"l", ctrl, NO);
    check([got isEqual:@[@"view l"]] && commandsSoFar().count == 1, @"Control+L (layout, no command) is passed on to FL");
    got = typeKey(window, @"b", ctrl, YES);
    check(got.count == 0 && commandsSoFar().count == 1, @"a held Control+B repeats: swallowed, test_b doesn't run again");
    got = typeKey(window, @"A", ctrl | shift, NO);
    check(got.count == 0 && logSays(@"command ableton_mode (track 0)", 2) && isBool(allSettings()[@"ableton_mode"], NO),
          [NSString stringWithFormat:@"Control+Shift+A runs Sync's ableton_mode: Sync mode off (got [%@])", [got componentsJoinedByString:@", "]]);
    onMain(^{ [window makeFirstResponder:textView]; });
    got = typeKey(window, @"b", ctrl, NO);
    check([got isEqual:@[@"text b"]] && commandsSoFar().count == 1,
          [NSString stringWithFormat:@"with a text view first responder Control+B goes to the text view (got [%@])", [got componentsJoinedByString:@", "]]);
    check(probe != nil && probeFired == 0, @"a Mods item showing Control+B never fires from the key");
    neverActive();
}



// The Mods menu's titles in order: "-" for a separator, "#" before a disabled item's title.
static NSArray<NSString *> *modsTitles(void) {
    __block NSArray<NSString *> *titles;
    onMain(^{
        NSMutableArray *t = [NSMutableArray array];
        for (NSMenuItem *item in [NSApp.mainMenu itemWithTitle:@"Mods"].submenu.itemArray)
            [t addObject:item.separatorItem ? @"-" : item.enabled ? item.title : [@"#" stringByAppendingString:item.title]];
        titles = t;
    });
    return titles;
}

// menu (no FLMODS_DEV: no Dev items): the Mods menu as the platform builds it in FL: one section per mod (a disabled
// header with its name, its items), then the platform's items, then the version.
static void menu(void) {
    void (*add)(NSString *, NSString *, void (^)(void)) = dlsym(RTLD_DEFAULT, "FLMMenuAdd");
    modsItem(@"Settings…", 3);
    add(@"One/A", @"", ^{});
    add(@"Two/B", @"", ^{});
    add(@"One/C", @"", ^{});
    add(@"P", @"", ^{});
    modsItem(@"P", 3);
    NSArray<NSString *> *titles = modsTitles();
    NSArray<NSString *> *want = @[@"#Sync Workflow", @"Create channel group", @"Ungroup channels", @"-", @"Sync mode", @"Sync pattern",
                                  @"Show chain panel", @"Show track knobs", @"#One", @"A", @"C", @"#Two", @"B", @"-", @"Settings…", @"Open Fruity Mods", @"P", @"-"];
    check(titles.count == want.count + 1 && [[titles subarrayWithRange:NSMakeRange(0, want.count)] isEqual:want] &&
              [titles.lastObject hasPrefix:@"#Fruity Mods 0.1.0"],
          [NSString stringWithFormat:@"sections in order of first use under their headers, then the platform's items, then the version [%@]",
                                     [titles componentsJoinedByString:@", "]]);
    __block NSControlStateValue knobs;
    __block NSMenuItem *create, *ableton;
    onMain(^{
        NSMenu *mods = [NSApp.mainMenu itemWithTitle:@"Mods"].submenu;
        knobs = [mods itemWithTitle:@"Show track knobs"].state;
        create = [mods itemWithTitle:@"Create channel group"];
        ableton = [mods itemWithTitle:@"Sync mode"];
    });
    check(knobs == NSControlStateValueOn, @"Show track knobs follows Show chain panel and is checked by default");
    check([create.keyEquivalent isEqual:@"g"] && create.keyEquivalentModifierMask == NSEventModifierFlagControl,
          @"Create bus shows its shortcut, Control+G");
    __block NSControlStateValue before, after;
    onMain(^{
        before = ableton.state;
        [settingsObject() setSetting:@NO forKey:@"ableton_mode"];
        after = ableton.state;
    });
    check(before == NSControlStateValueOn && after == NSControlStateValueOff, @"Sync mode is checked while the setting is on (the default)");
    NSArray<NSString *> *(*names)(void) = dlsym(RTLD_DEFAULT, "FLMCommandNames");
    check(names && [names() isEqual:(@[@"settings", @"create_bus", @"remove_bus", @"convert_to_instrument_tracks", @"ableton_mode",
                                       @"chain_panel", @"sync_mixer", @"header_knobs", @"clear_separators", @"add_sync_track",
                                       @"add_unsync_track", @"toggle_unsync", @"add_instrument", @"duplicate_track",
                                       @"duplicate_track_empty", @"copy_track", @"copy_track_empty", @"paste_track",
                                       @"sync_pattern"])],
          [NSString stringWithFormat:@"the platform's command, then Sync's in their registration order [%@]",
                                     names ? [names() componentsJoinedByString:@", "] : @"no FLMCommandNames"]);
    neverActive();
}

static BOOL midiNamed(ItemCount (*count)(void), MIDIEndpointRef (*at)(ItemCount), NSString *name) {
    for (ItemCount i = 0; i < count(); i++) {
        CFStringRef n = NULL;
        MIDIObjectGetStringProperty(at(i), kMIDIPropertyName, &n);
        BOOL same = n && [(__bridge NSString *)n isEqual:name];
        if (n) CFRelease(n);
        if (same) return YES;
    }
    return NO;
}

// noports (no FLMODS_DEV): a release run has no script bridge: no MIDI port named FLMODS_MIDI_NAME, requests answer
// "no script".
static void noports(void) {
    usleep(1000000);
    NSString *name = env(@"FLMODS_MIDI_NAME");
    check(!midiNamed(MIDIGetNumberOfSources, MIDIGetSource, name) && !midiNamed(MIDIGetNumberOfDestinations, MIDIGetDestination, name),
          @"no MIDI source or destination of the mod's name in a release run");
    NSString *error;
    double seconds;
    request(@{@"cmd": @"hello"}, &error, &seconds);
    check([error isEqual:@"no script"] && seconds < 0.5,
          [NSString stringWithFormat:@"a request answers \"no script\" at once (%@ after %.2f s)", error, seconds]);
    check(!bridge().scriptReady, @"scriptReady stays NO");
}

// settings_external: another program (run.sh, as the manager app would) rewrites settings.json while FL runs: FL sees
// its change, and FL's own change afterwards keeps it.
static void settingsExternal(void) {
    NSString *path = supportFile(@"settings.json");
    __block BOOL changed = NO;
    onMain(^{
        [NSNotificationCenter.defaultCenter addObserverForName:@"FLMSettingsChanged" object:nil queue:nil usingBlock:^(NSNotification *n) {
            if ([n.object isEqual:@"log_level"]) changed = YES;
        }];
    });
    allSettings();
    // run.sh waits for this file, then rewrites settings.json.
    [@"" writeToFile:supportFile(@"ready") atomically:YES encoding:NSUTF8StringEncoding error:nil];
    check(waitFor(3, ^{ return changed; }) && [allSettings()[@"log_level"] isEqual:@"debug"],
          @"another program's write is seen: FLMSettingsChanged for log_level, its new value read");
    onMain(^{ [settingsObject() setSetting:@NO forKey:@"ableton_mode"]; });
    NSDictionary *file = fileJSON(path);
    check([file[@"x.y"] isEqual:@1] && [file[@"log_level"] isEqual:@"debug"] && isBool(file[@"ableton_mode"], NO),
          [NSString stringWithFormat:@"FL's own change afterwards keeps the other program's keys (%@)", file]);
}

// runstate (the fake mod in the support folder): the platform describes the running FL in state/run/<pid>.json, wears a
// MODS badge in the Dock, and removes the file when FL quits.
static void runstate(void) {
    NSString *file = supportFile([NSString stringWithFormat:@"state/run/%d.json", getpid()]);
    __block NSDictionary *state;
    waitFor(3, ^{
        state = fileJSON(file);
        return [state[@"phase"] isEqual:@"running"];
    });
    NSDictionary *fake = [[state[@"mods"] filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"id == 'fake'"]] firstObject];
    check([state[@"pid"] isEqual:@(getpid())] && [state[@"phase"] isEqual:@"running"] && [fake[@"state"] isEqual:@"loaded"] &&
              [state[@"platform"][@"version"] isEqual:@"0.1.0"] && [state[@"fl_app"] length] && [state[@"started"] hasSuffix:@"Z"],
          [NSString stringWithFormat:@"the run-state file: this pid, running, the fake mod loaded, the platform's version (%@)", state]);
    __block NSString *badge;
    waitFor(2, ^{
        onMain(^{ badge = NSApp.dockTile.badgeLabel; });
        return [badge isEqual:@"MODS"];
    });
    check([badge isEqual:@"MODS"], [NSString stringWithFormat:@"the Dock badge says MODS (%@)", badge]);
    onMain(^{
        [NSNotificationCenter.defaultCenter addObserverForName:NSApplicationWillTerminateNotification object:nil queue:nil
                                                    usingBlock:^(NSNotification *n) {
                                                        check(![NSFileManager.defaultManager fileExistsAtPath:file],
                                                              @"FL quitting removes the run-state file");
                                                        fflush(stdout);
                                                    }];
        [NSApp terminate:nil];
    });
}

// plain (no mods folder): the platform alone is plain FL with a Mods menu: no Sync, no strip rule, one command, three
// items.
static void plain(void) {
    BOOL (*has)(void) = dlsym(RTLD_DEFAULT, "FLMTrackStripHasResolver");
    NSArray<NSString *> *(*names)(void) = dlsym(RTLD_DEFAULT, "FLMCommandNames");
    check(NSClassFromString(@"FLMChainView") == nil && has && !has(), @"no Sync in the process: no chain view class, no strip rule");
    check(names && [names() isEqual:@[@"settings"]], [NSString stringWithFormat:@"one command, settings (%@)", names ? names() : @"?"]);
    modsItem(@"Open Fruity Mods", 3);
    NSArray<NSString *> *titles = modsTitles();
    check(titles.count == 4 && [[titles subarrayWithRange:NSMakeRange(0, 3)] isEqual:(@[@"Settings…", @"Open Fruity Mods", @"-"])] &&
              [titles[3] hasPrefix:@"#Fruity Mods 0.1.0"],
          [NSString stringWithFormat:@"the Mods menu: Settings…, Open Fruity Mods and the version line [%@]", [titles componentsJoinedByString:@", "]]);
    check(![text(logPath()) containsString:@"inline hook"], @"no inline hook in FL");
    neverActive();
}

// radial (Radial Tools from build/mods/radial, on the public SDK): it loads on the platform's paint entries, registers
// its command and setting, and without FL's editors (no FLEngine here) its command says why instead of opening.
static void radial(void) {
    NSArray<NSDictionary *> *(*status)(void) = dlsym(RTLD_DEFAULT, "FLMModsStatus");
    NSArray<NSString *> *(*names)(void) = dlsym(RTLD_DEFAULT, "FLMCommandNames");
    NSArray<NSDictionary *> *(*rows)(NSString *) = dlsym(RTLD_DEFAULT, "FLMSettingRows");
    BOOL (*run)(NSString *, int) = dlsym(RTLD_DEFAULT, "FLMCommandRun");
    NSDictionary *r = [[status() filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"id == 'radial'"]] firstObject];
    check([r[@"state"] isEqual:@"loaded"], [NSString stringWithFormat:@"Radial Tools loaded (%@: %@)", r[@"state"], r[@"reason"]]);
    NSArray *keys = [rows(@"radial") valueForKey:@"key"];
    BOOL rowsThere = YES;
    for (NSString *k in @[@"radial.trigger", @"radial.size", @"radial.tap", @"radial.threshold", @"radial.show_name", @"radial.shadow",
                          @"radial.playlist", @"radial.piano_roll", @"radial.show_slip", @"radial.pr_show_step"])
        rowsThere &= [keys containsObject:k];
    check([names() containsObject:@"radial.open"] && rowsThere, @"its command radial.open and its settings (trigger, size, tap, threshold, name, shadow, editors, tools)");
    __block BOOL ran;
    onMain(^{ ran = run(@"radial.open", 0); });
    check(ran && logSays(@"[radial] open", 2) && logSays(@"bubble: Radial Tools: ", 2),
          @"radial.open runs, logs as [radial] and says in a bubble why no ring opens without FL's editors");
    neverActive();
}

// backup (FLMODS_OPEN_PROJECT names <support>/../projects/a b/Ünï "q".flp, run.sh): a project the app opens with mods
// is backed up before FL reads it, listed in recent.json; again unchanged: no second copy; off: none; an unwritable
// backups folder: a log line, FL runs on; a file inside the backups folder: never backed up.
static void backup(void) {
    NSString *path = env(@"FLMODS_OPEN_PROJECT"), *backups = supportFile(@"Project Backups");
    BOOL (*save)(NSString *, NSString **) = dlsym(RTLD_DEFAULT, "FLMProjectBackup");
    NSString *(*folderName)(NSString *) = dlsym(RTLD_DEFAULT, "FLMBackupFolderName");
    NSString *folder = [backups stringByAppendingPathComponent:folderName(path)];
    NSArray *(^files)(void) = ^NSArray * { return [NSFileManager.defaultManager contentsOfDirectoryAtPath:folder error:nil] ?: @[]; };
    NSArray *made = files();
    NSString *copy = made.count ? text([folder stringByAppendingPathComponent:made[0]]) : nil;
    check(made.count == 1 && [copy isEqual:text(path)], [NSString stringWithFormat:@"the project opened with mods is backed up (%@)", made]);
    NSArray *recent = [NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:supportFile(@"state/recent.json")] ?: NSData.data
                                                     options:0 error:nil];
    check([[recent.firstObject objectForKey:@"path"] isEqual:path] && [recent.firstObject[@"backup"] hasPrefix:folder],
          @"state/recent.json names it first, with its backup");
    __block BOOL again;
    __block NSString *why;
    onMain(^{ again = save(path, &why); });
    check(again && files().count == 1, @"opened again unchanged: still one backup");
    NSString *other = [[path stringByDeletingLastPathComponent] stringByAppendingPathComponent:@"Other.flp"];
    [@"other" writeToFile:other atomically:YES encoding:NSUTF8StringEncoding error:nil];
    onMain(^{
        [settingsObject() setSetting:@NO forKey:@"platform.backup_on_open"];
        again = save(other, &why);
        [settingsObject() setSetting:@YES forKey:@"platform.backup_on_open"];
    });
    NSArray *journal = [NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:supportFile(@"state/recent.json")] ?: NSData.data
                                                       options:0 error:nil];
    check(again && ![NSFileManager.defaultManager fileExistsAtPath:[backups stringByAppendingPathComponent:folderName(other)]] &&
              [[journal.firstObject objectForKey:@"path"] isEqual:other],
          @"with Back up projects off: no backup, still a recent project");
    [NSFileManager.defaultManager setAttributes:@{NSFilePosixPermissions: @0555} ofItemAtPath:backups error:nil];
    onMain(^{ again = save(other, &why); });
    [NSFileManager.defaultManager setAttributes:@{NSFilePosixPermissions: @0755} ofItemAtPath:backups error:nil];
    check(!again && why.length && logSays(@"project backup failed", 1),
          [NSString stringWithFormat:@"an unwritable backups folder: no backup, a log line, FL runs on (%@)", why]);
    NSString *inside = [folder stringByAppendingPathComponent:made.firstObject ?: @"x.flp"];
    onMain(^{ again = save(inside, &why); });
    check(again && files().count == 1 && ![NSFileManager.defaultManager fileExistsAtPath:[backups stringByAppendingPathComponent:folderName(inside)]],
          @"a backup opened from the backups folder isn't backed up again");
}

// FL's delegate as far as the open request needs it: the files it was asked to open.
@interface FLMTestDelegate : NSObject <NSApplicationDelegate>
@property NSMutableArray<NSString *> *opened;  // main thread
@end

@implementation FLMTestDelegate
- (BOOL)application:(NSApplication *)app openFile:(NSString *)path {
    [self.opened addObject:path];
    return YES;
}
@end

static FLMTestDelegate *gDelegate;

// open_request: the manager app asks a running modded FL to open a project (a distributed notification naming the pid):
// the platform backs it up and hands it to FL's own application:openFile:; a request for another pid does nothing.
static void openRequest(void) {
    NSString *project = supportFile(@"../projects/Song.flp");
    [NSFileManager.defaultManager createDirectoryAtPath:project.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
    [@"song" writeToFile:project atomically:YES encoding:NSUTF8StringEncoding error:nil];
    NSDistributedNotificationCenter *center = NSDistributedNotificationCenter.defaultCenter;
    [center postNotificationName:@"org.fruitymods.open-project" object:@"1" userInfo:@{@"path": project} deliverImmediately:YES];
    [center postNotificationName:@"org.fruitymods.open-project" object:[NSString stringWithFormat:@"%d", getpid()]
                        userInfo:@{@"path": project} deliverImmediately:YES];
    __block NSArray *opened;
    NSPredicate *song = [NSPredicate predicateWithFormat:@"SELF ENDSWITH 'Song.flp'"];  // AppKit also hands it argv[1]
    waitFor(3, ^{
        onMain(^{ opened = [gDelegate.opened filteredArrayUsingPredicate:song]; });
        return (BOOL)(opened.count > 0);
    });
    usleep(300000);  // the other pid's request, had it gone through, would be here by now
    onMain(^{ opened = [gDelegate.opened filteredArrayUsingPredicate:song]; });
    NSString *(*folderName)(NSString *) = dlsym(RTLD_DEFAULT, "FLMBackupFolderName");
    NSString *folder = [supportFile(@"Project Backups") stringByAppendingPathComponent:folderName(project)];
    check([opened isEqual:@[project]], [NSString stringWithFormat:@"FL's application:openFile: got the project once, not the other pid's (%@)", opened]);
    check([[NSFileManager.defaultManager contentsOfDirectoryAtPath:folder error:nil] count] == 1, @"and it was backed up first");
}

// strip_rule (Sync installed, ableton_mode on at start): Sync sets the strip rule only while Sync mode is on.
static void stripRule(void) {
    BOOL (*has)(void) = dlsym(RTLD_DEFAULT, "FLMTrackStripHasResolver");
    check(has && waitFor(2, ^{ return has(); }), @"Sync mode on at start: a strip rule is set");
    onMain(^{ [settingsObject() setSetting:@NO forKey:@"ableton_mode"]; });
    check(has && waitFor(2, ^{ return (BOOL)!has(); }), @"Sync mode off: no strip rule (FL's routing)");
    onMain(^{ [settingsObject() setSetting:@YES forKey:@"ableton_mode"]; });
    check(has && waitFor(2, ^{ return has(); }), @"Sync mode on again: the rule is back");
}

int main(int argc, const char **argv) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        NSApp.activationPolicy = NSApplicationActivationPolicyAccessory;
        NSApp.mainMenu = [NSMenu new];
        gDelegate = [FLMTestDelegate new];
        gDelegate.opened = [NSMutableArray array];
        NSApp.delegate = gDelegate;
        [NSApp.mainMenu addItemWithTitle:@"OsxFL" action:nil keyEquivalent:@""];
        NSTimer *closeAlerts = [NSTimer timerWithTimeInterval:0.1 repeats:YES block:^(NSTimer *timer) {
            if (NSApp.modalWindow) [NSApp abortModal];
        }];
        [NSRunLoop.mainRunLoop addTimer:closeAlerts forMode:NSRunLoopCommonModes];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 15 * NSEC_PER_SEC), dispatch_get_global_queue(0, 0), ^{
            puts("FAIL the scenario did not finish in 15 s");
            fflush(stdout);
            _exit(99);
        });
        // The scenarios the host_*.m files registered (FLMTestScenario), then this file's.
        NSMutableDictionary<NSString *, void (^)(void)> *scenarios = [gScenarios mutableCopy] ?: [NSMutableDictionary dictionary];
        [scenarios addEntriesFromDictionary:@{
            @"guard": ^{ guard(); },
            @"hello": ^{ hello(); },
            @"timeout": ^{ timeout(); },
            @"selftest": ^{ selftest(); },
            @"stale": ^{ stale(); },
            @"restart": ^{ restart(); },
            @"settings": ^{ settings(); },
            @"mods": ^{ mods(); },
            @"corrupt": ^{ corrupt(); },
            @"unknown": ^{ unknown(); },
            @"keys": ^{ keys(); },
            @"menu": ^{ menu(); },
            @"strip_rule": ^{ stripRule(); },
            @"noports": ^{ noports(); },
            @"settings_external": ^{ settingsExternal(); },
            @"runstate": ^{ runstate(); },
            @"plain": ^{ plain(); },
            @"radial": ^{ radial(); },
            @"backup": ^{ backup(); },
            @"open_request": ^{ openRequest(); },
        }];
        NSString *name = argc > 1 ? @(argv[1]) : @"";
        [NSThread detachNewThreadWithBlock:^{
            if (scenarios[name]) scenarios[name]();
            else check(NO, [@"unknown scenario " stringByAppendingString:name]);
            fflush(stdout);
            _exit(failures);
        }];
        [NSApp run];
    }
    return 0;
}
