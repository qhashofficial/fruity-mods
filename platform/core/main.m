// Fruity Mods: the platform, loaded into FL Studio (OsxFL) through DYLD_INSERT_LIBRARIES.
#import <AppKit/AppKit.h>
#import "paths.h"
#import "project.h"
#import "runstate.h"
#import "commands.h"
#import "clip_render.h"
#import "anchors.h"
#import "bridge.h"
#import "dev.h"
#import "fl_native.h"
#import "fl_geometry.h"
#import "fl_mixer.h"
#import "fl_playlist.h"
#import "fl_undo.h"
#import "hooks.h"
#import "keys.h"
#import "loader.h"
#import "log.h"
#import "menu.h"
#import "settings.h"
#import "track_menu.h"
#ifndef FLM_COMMIT
#define FLM_COMMIT "dev"
#endif

static BOOL envIs(const char *name, const char *value) {
    const char *v = getenv(name);
    return v && strcmp(v, value) == 0;
}

// Dev: an echo whose reply is exactly FLM_MAX_SYSEX bytes (the request is 8 bytes shorter).
static void selftestEcho(void) {
    NSUInteger overhead = FLMEncode(@{@"id": @1000000, @"ok": @YES, @"result": @{@"pad": @""}}).length;
    NSString *pad = [@"" stringByPaddingToLength:FLM_MAX_SYSEX - overhead withString:@"x" startingAtIndex:0];
    [FLMBridge.shared send:@{@"cmd": @"echo", @"pad": pad} reply:^(NSDictionary *result, NSString *error) {
        if (error) FLMLog(@"selftest echo failed: %@", error);
        else if (![result[@"pad"] isEqual:pad]) FLMLog(@"selftest echo failed: the pad came back changed");
        else FLMLog(@"selftest echo ok %lu", (unsigned long)(overhead + pad.length));
    }];
}

static void showStatus(void) {
    [FLMBridge.shared send:@{@"cmd": @"hello"} reply:^(NSDictionary *r, NSString *error) {
        if ([error isEqual:@"timeout"]) FLMAlert(@"The dev script isn't running: bind its MIDI input in F10");
        else if (error) FLMAlert([@"FL Mods script error: " stringByAppendingString:error]);
        else FLMAlert([NSString stringWithFormat:@"FL Mods script is running.\nScripting API %@, %@ mixer tracks, %@ Playlist tracks.",
                                                 r[@"api"], r[@"mixer_tracks"], r[@"playlist_tracks"]]);
    }];
}

// The manager app (Fruity Mods.app), found by its bundle id.
static void openManager(void) {
    NSURL *app = [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:@"org.fruitymods.manager"];
    if (!app) {
        FLMBubble(@"Fruity Mods isn't installed");
        return;
    }
    [NSWorkspace.sharedWorkspace openApplicationAtURL:app configuration:[NSWorkspaceOpenConfiguration configuration] completionHandler:nil];
}

// Mods from <support>/mods (loader.h), turned off by the settings key mods.disabled.
static void loadMods(void) {
    NSString *support = FLMSupportDir();
    NSString *build = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleVersion"] ?: @"unknown";
    FLMModsLoad([support stringByAppendingPathComponent:@"mods"], build, FLMSettings.shared.all[@"mods.disabled"]);
}

// platform.json beside the platform dylib, nil with a log line when missing.
static NSDictionary *manifestBeside(NSString *name) {
    NSData *data = [NSData dataWithContentsOfFile:[FLMPlatformDir() stringByAppendingPathComponent:name]];
    NSDictionary *manifest = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    if ([manifest isKindOfClass:NSDictionary.class]) return manifest;
    FLMLog(@"%@ is missing beside the platform or isn't JSON: its settings have no defaults", name);
    return nil;
}

// The platform alone adds the Mods menu (Settings…, Open Fruity Mods, its version), the MODS badge, the run-state file,
// FL's two FormCreate captures and the main form's FormDestroy; every other hook is in FL only when a loaded mod asked
// for its service.
__attribute__((constructor)) static void flmods_init(void) {
    unsetenv("DYLD_INSERT_LIBRARIES");  // FL's child processes (plugin scanner, bridges) start without mods
    if (strcmp(getprogname(), "OsxFL") != 0) return;
    FLMLog(@"mod loaded (pid %d, build %s %s)", getpid(), FLM_VERSION, FLM_COMMIT);
    NSString *build = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleVersion"] ?: @"unknown";
    FLMRunStateStart(build);
    FLMHooksOnEngineLoaded(^{ FLMRunStateProblems(FLMHooksProblem(), FLMAnchorsProblem()); });
    BOOL dev = envIs("FLMODS_DEV", "1");
    BOOL selftest = dev && envIs("FLMODS_SELFTEST", "echo");
    if (dev)  // the script bridge exists in dev runs only (bridge.h)
        [FLMBridge.shared onScriptReady:^{
            [FLMBridge.shared send:@{@"cmd": @"dev_on"} reply:^(NSDictionary *r, NSString *e) {}];
            if (selftest) selftestEcho();
        }];
    FLMSettingsAddSchema(@"platform", manifestBeside(@"platform.json")[@"settings"] ?: @[]);  // before any setting is read
    FLMCommandRegister(@"settings", @"Fruity Mods settings", ^(int track) { FLMSettingsWindowShow(); });
    FLMHooksStart();  // before FLEngine loads: FL binds form handlers when it creates its forms
    if (dev) FLMDevStart();
    if (FLMDevKeepLinksClosed()) FLMLog(@"dev: the dev instance opens no links");
    [FLMSettings shared];  // reads settings.json
    FLMProjectStart();  // a project the app opens with mods: backed up before FL reads it
    FLMMenuAddCommand(@"Settings…", @"settings", nil);  // the mods window: the mods' switches and settings
    FLMMenuAdd(@"Open Fruity Mods", @"", ^{ openManager(); });
    if (dev) {  // the status items only in dev runs
        FLMMenuAdd(@"Status", @"", ^{ showStatus(); });
        FLMMenuAdd(@"Native status", @"", ^{
            NSString *hooks = FLMHooksProblem() ?: @"Hooks: on";
            NSString *anchors = FLMAnchorsProblem() ?: @"Native actions: on";
            FLMAlert([NSString stringWithFormat:@"%@\n%@", hooks, anchors]);
        });
    }
    loadMods();
    if (dev) FLMDevRegister(@"mods_status", ^(NSDictionary *a, FLMReply reply) { reply(@{@"mods": FLMModsStatus()}, nil); });
}
