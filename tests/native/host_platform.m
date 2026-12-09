// The platform's own scenarios for the fake FL (tests/native/host.m runs them): FL's engine loading (a fake
// FLEngine_x64.dylib and a map for it, run.sh makes both), FL's open of a project file (tests/native/fake_engine.c), FL
// quitting or exiting, settings.json edge cases, and a shortcut typed into a plug-in's text field.
#import <dlfcn.h>
#import "host_util.h"
#import "settings.h"

static NSString *supportPath(NSString *name) {
    return [NSProcessInfo.processInfo.environment[@"FLMODS_SUPPORT_DIR"] stringByAppendingPathComponent:name];
}

static NSString *runFile(void) { return supportPath([NSString stringWithFormat:@"state/run/%d.json", getpid()]); }

static NSDictionary *runState(void) {
    NSData *data = [NSData dataWithContentsOfFile:runFile()];
    return data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
}

static NSString *contents(NSString *path) { return [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil]; }

static BOOL running(void) {
    return waitFor(3, ^{ return [runState()[@"phase"] isEqual:@"running"]; });
}

// engine (the test mods "fake" and "fails" installed): FL's engine loads with a map that matches it.
static void engine(void) {
    check(running(), @"the run state says running before FL's engine loads");
    __block void *engine;
    onMain(^{ engine = dlopen(getenv("TEST_ENGINE"), RTLD_NOW); });
    check(engine != NULL, [NSString stringWithFormat:@"the fake FLEngine loads (%s)", engine ? "" : dlerror()]);
    NSDictionary *state = runState();
    check(state[@"hooks"] == NSNull.null, [NSString stringWithFormat:@"a healthy start records no hook problem (%@)", state[@"hooks"]]);
    check([state[@"phase"] isEqual:@"running"], [NSString stringWithFormat:@"running again after the mods' engine-loaded blocks (%@)", state[@"phase"]]);
    NSString *fake = contents(supportPath(@"mods/fake/engine"));
    check([fake isEqual:@"phase=own again "],
          [NSString stringWithFormat:@"a mod's engine-loaded block runs while the run state names the mod; one it registers there runs too (%@)", fake]);
    check(!contents(supportPath(@"mods/fails/engine")), @"a mod whose start failed: its engine-loaded block never runs");
    NSArray *(*rows)(NSString *) = (NSArray *(*)(NSString *))dlsym(RTLD_DEFAULT, "FLMSettingRows");
    __block NSUInteger fakeRows, failsRows;
    onMain(^{ fakeRows = [rows(@"fake") count], failsRows = [rows(@"fails") count]; });
    check(fakeRows == 1 && failsRows == 0,
          [NSString stringWithFormat:@"and the mods window shows no page of its settings (fake %lu, fails %lu)", (unsigned long)fakeRows, (unsigned long)failsRows]);
    NSString *log = contents([NSProcessInfo.processInfo.environment[@"FLMODS_LOG_DIR"] stringByAppendingPathComponent:@"fruitymods.log"]);
    check([log containsString:@"[fake] started: Ünï…"], @"a mod's log line with non-ASCII text is written as UTF-8");
    check([log containsString:@"undo_new_entry"],
          @"a mod listening for a project being opened starts what watches FL's history reset (no other mod asked for undo)");
}

// quit: FL destroying its main form (its own quit) removes the run-state file, and nothing writes it again.
static void quit(void) {
    check(running(), @"the run-state file is there while FL runs");
    void (*flQuit)(void) = (void (*)(void))dlsym(RTLD_DEFAULT, "FLMQuit");
    void (*phase)(NSString *) = (void (*)(NSString *))dlsym(RTLD_DEFAULT, "FLMRunStatePhase");
    BOOL (*quitting)(void) = (BOOL (*)(void))dlsym(RTLD_DEFAULT, "FLMQuitting");
    onMain(^{ flQuit(); });
    check(![NSFileManager.defaultManager fileExistsAtPath:runFile()], @"FL's main form going removes the run-state file");
    check(quitting(), @"FLMQuitting says so from then on");
    onMain(^{ phase(@"running"); });
    check(![NSFileManager.defaultManager fileExistsAtPath:runFile()], @"a later write doesn't bring it back");
}

// exit: FL ends through exit() without AppKit's terminate; run.sh checks the run folder is empty afterwards.
static void exitScenario(void) {
    check(running(), @"the run-state file is there while FL runs");
    exit(failures);
}

// settings_edges: settings.json gone while FL runs, and a list another program changed a moment ago.
static void settingsEdges(void) {
    FLMSettings *settings = [NSClassFromString(@"FLMSettings") shared];
    NSString *path = supportPath(@"settings.json");
    onMain(^{ [settings setSetting:@1 forKey:@"x.a"]; });
    [NSFileManager.defaultManager removeItemAtPath:path error:nil];
    onMain(^{ [settings setSetting:@2 forKey:@"x.b"]; });
    NSDictionary *file = [NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:path] ?: NSData.data options:0 error:nil];
    check([file[@"x.a"] isEqual:@1] && [file[@"x.b"] isEqual:@2],
          [NSString stringWithFormat:@"settings.json removed while FL runs: the next change writes every key FL had, not one alone (%@)", file]);
    NSMutableDictionary *other = [file mutableCopy];
    other[@"mods.disabled"] = @[@"other"];
    [[NSJSONSerialization dataWithJSONObject:other options:0 error:nil] writeToFile:path atomically:YES];
    onMain(^{
        [settings updateSetting:@"mods.disabled" with:^id(id now) { return [(now ?: @[]) arrayByAddingObject:@"mine"]; }];
    });
    file = [NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:path] options:0 error:nil];
    check([file[@"mods.disabled"] isEqual:(@[@"other", @"mine"])],
          [NSString stringWithFormat:@"a list another program just changed is changed from the file's value (%@)", file[@"mods.disabled"]]);
}

// A plug-in's own text field: an NSView taking text input, none of FL's.
static NSMutableArray<NSString *> *typed;
@interface FLMTestPluginField : NSView <NSTextInputClient>
@end
@implementation FLMTestPluginField
- (BOOL)acceptsFirstResponder { return YES; }
- (void)keyDown:(NSEvent *)event { [typed addObject:event.charactersIgnoringModifiers]; }
- (void)insertText:(id)string replacementRange:(NSRange)range {}
- (void)doCommandBySelector:(SEL)selector {}
- (void)setMarkedText:(id)string selectedRange:(NSRange)selected replacementRange:(NSRange)range {}
- (void)unmarkText {}
- (NSRange)selectedRange { return NSMakeRange(0, 0); }
- (NSRange)markedRange { return NSMakeRange(NSNotFound, 0); }
- (BOOL)hasMarkedText { return NO; }
- (NSAttributedString *)attributedSubstringForProposedRange:(NSRange)range actualRange:(NSRangePointer)actual { return nil; }
- (NSArray<NSAttributedStringKey> *)validAttributesForMarkedText { return @[]; }
- (NSRect)firstRectForCharacterRange:(NSRange)range actualRange:(NSRangePointer)actual { return NSZeroRect; }
- (NSUInteger)characterIndexForPoint:(NSPoint)point { return NSNotFound; }
@end

@interface FLMTestPluginWindow : NSWindow
@end
@implementation FLMTestPluginWindow
- (BOOL)canBecomeKeyWindow { return YES; }
@end

// keys_plugin: a Control shortcut typed while a plug-in's text field has the keyboard reaches the field.
static void keysPlugin(void) {
    void (*registerCommand)(NSString *, NSString *, void (^)(int)) = dlsym(RTLD_DEFAULT, "FLMCommandRegister");
    __block int ran = 0;
    registerCommand(@"test_b", @"A test command", ^(int track) { ran++; });
    FLMSettings *settings = [NSClassFromString(@"FLMSettings") shared];
    __block NSWindow *window;
    onMain(^{
        [settings setSetting:@{@"test_b": @"ctrl+b"} forKey:@"shortcuts"];
        typed = [NSMutableArray array];
        window = [[FLMTestPluginWindow alloc] initWithContentRect:NSMakeRect(-3000, -3000, 200, 100) styleMask:NSWindowStyleMaskBorderless
                                                          backing:NSBackingStoreBuffered defer:NO];
        window.contentView = [[FLMTestPluginField alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
        [window makeKeyAndOrderFront:nil];
        [window makeFirstResponder:window.contentView];
        for (NSString *key in @[@"b", @"~"])
            [NSApp postEvent:[NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint
                                         modifierFlags:[key isEqual:@"b"] ? NSEventModifierFlagControl : 0 timestamp:0
                                          windowNumber:window.windowNumber context:nil characters:key charactersIgnoringModifiers:key
                                             isARepeat:NO keyCode:0]
                     atStart:NO];
    });
    __block NSArray *got;
    waitFor(2, ^{
        onMain(^{ got = [typed copy]; });
        return [got.lastObject isEqual:@"~"];
    });
    check([got isEqual:(@[@"b", @"~"])] && ran == 0,
          [NSString stringWithFormat:@"Control+B with a plug-in's text field first responder reaches the field, not the command (%@, ran %d)", got, ran]);
}

// open_hook (run.sh: a fake FLEngine with FL's open of a file, and the anchors file naming it): a project opened inside
// FL is backed up before FL reads it, journalled, and FLMProjectOpened carries its path; again unchanged: no second
// copy; the user keeping the open project (FL's open answers 0): no journal, no event; FL's own projects and other
// files: no copy.
static NSMutableArray *gReads;  // FL's reads: @[path, backups of it then, FLMProjectOpening then]

static void fakeReading(const void *name) {
    NSString *(*fpcString)(const void *) = dlsym(RTLD_DEFAULT, "FLMFpcString");
    NSString *(*folderName)(NSString *) = dlsym(RTLD_DEFAULT, "FLMBackupFolderName");
    BOOL (*opening)(void) = dlsym(RTLD_DEFAULT, "FLMProjectOpening");
    NSString *path = fpcString(name);
    NSString *folder = [supportPath(@"Project Backups") stringByAppendingPathComponent:folderName(path)];
    [gReads addObject:@[path, @([[NSFileManager.defaultManager contentsOfDirectoryAtPath:folder error:nil] count]), @(opening())]];
}

static void openHook(void) {
    __block void *engine;
    onMain(^{ engine = dlopen(getenv("TEST_ENGINE"), RTLD_NOW); });
    NSString *log = contents([NSProcessInfo.processInfo.environment[@"FLMODS_LOG_DIR"] stringByAppendingPathComponent:@"fruitymods.log"]);
    check(engine && [log containsString:@"inline hook project_open_ui installed"], @"FL's open of a file is hooked once FL's engine loads");
    if (!engine) return;
    uint64_t (*flOpen)(void *, const void *, uint64_t) = dlsym(engine, "fake_open");
    uint64_t *answer = dlsym(engine, "fake_result");
    *(void (**)(const void *))dlsym(engine, "fake_reading") = fakeReading;
    const void *(*fpc)(NSString *) = dlsym(RTLD_DEFAULT, "FLMFpcConstString");
    NSString *(*folderName)(NSString *) = dlsym(RTLD_DEFAULT, "FLMBackupFolderName");
    gReads = [NSMutableArray array];
    NSMutableArray *events = [NSMutableArray array];  // main thread
    [NSNotificationCenter.defaultCenter addObserverForName:@"FLMProjectOpened" object:nil queue:nil usingBlock:^(NSNotification *n) {
        [events addObject:n.userInfo[@"path"] ?: NSNull.null];
    }];
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *(^make)(NSString *) = ^NSString *(NSString *path) {
        [fm createDirectoryAtPath:path.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
        [path writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
        return path;
    };
    NSArray *(^backups)(NSString *) = ^NSArray *(NSString *path) {
        return [fm contentsOfDirectoryAtPath:[supportPath(@"Project Backups") stringByAppendingPathComponent:folderName(path)] error:nil];
    };
    NSArray *(^seen)(NSUInteger) = ^NSArray *(NSUInteger n) {  // the events once there are n (or 2 s went by)
        __block NSArray *now;
        waitFor(2, ^{
            onMain(^{ now = [events copy]; });
            return (BOOL)(now.count >= n);
        });
        usleep(100000);
        onMain(^{ now = [events copy]; });
        return now;
    };
    NSArray *(^recent)(void) = ^NSArray * {
        return [NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:supportPath(@"state/recent.json")] ?: NSData.data options:0 error:nil];
    };
    __block uint64_t opened;
    void (^open)(NSString *) = ^(NSString *path) { onMain(^{ opened = flOpen(NULL, fpc(path), 1); }); };

    NSString *project = make(supportPath(@"../projects/a b/Ünï \"q\".flp"));
    open(project);
    NSArray *made = backups(project);
    NSPredicate *named = [NSPredicate predicateWithFormat:@"SELF MATCHES %@", @"\\d{4}-\\d{2}-\\d{2} \\d{2}\\.\\d{2}\\.\\d{2}\\.flp"];
    check(opened == 1 && made.count == 1 && [named evaluateWithObject:made[0]],
          [NSString stringWithFormat:@"a project opened inside FL is backed up as <date and time>.flp in its folder (%@)", made]);
    check([gReads.firstObject isEqual:(@[project, @1, @YES])],
          [NSString stringWithFormat:@"before FL reads it, and FL's history reset meanwhile posts nothing (%@)", gReads.firstObject]);
    check([seen(1) isEqual:@[project]], @"FLMProjectOpened carries its path once FL opened it");
    check([recent().firstObject[@"path"] isEqual:project] && [recent().firstObject[@"backup"] hasSuffix:made.firstObject],
          @"state/recent.json names it first, with its backup");
    open(project);
    check(backups(project).count == 1 && [seen(2) isEqual:(@[project, project])], @"opened again unchanged: no second copy, the event again");

    NSString *kept = make(supportPath(@"../projects/Kept.flp"));
    *answer = 0;
    open(kept);
    *answer = 1;
    check(opened == 0 && seen(3).count == 2 && [recent().firstObject[@"path"] isEqual:project],
          @"the user keeps the open project (FL's open answers 0): no event, not a recent project");

    NSString *demo = make([NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:@"open_hook demo.flp"]);
    open(demo);
    check(!backups(demo) && [seen(3).lastObject isEqual:demo] && ![recent().firstObject[@"path"] isEqual:demo],
          @"a project inside FL's app (its demos): opened with its path, no copy, not a recent project");
    [fm removeItemAtPath:demo error:nil];
    NSString *loop = make(supportPath(@"../projects/loop.wav"));
    NSUInteger reads = gReads.count;
    open(loop);
    check(gReads.count == reads + 1 && !backups(loop) && seen(4).count == 3, @"another kind of file: FL opens it, no copy, no event");
}

__attribute__((constructor)) static void registerPlatformScenarios(void) {
    FLMTestScenario(@"keys_plugin", ^{ keysPlugin(); });
    FLMTestScenario(@"settings_edges", ^{ settingsEdges(); });
    FLMTestScenario(@"engine", ^{ engine(); });
    FLMTestScenario(@"open_hook", ^{ openHook(); });
    FLMTestScenario(@"quit", ^{ quit(); });
    FLMTestScenario(@"exit", ^{ exitScenario(); });
}
