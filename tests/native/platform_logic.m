// Pure native tests of the platform's own services: no FL, no fake FL, no MIDI. Linked against
// build/platform/fruitymods.dylib and run from the repo root. Prints PASS/FAIL lines; exit status = number of failures.
#import <Foundation/Foundation.h>
#import "paths.h"
#import "strip_rule.h"
#import "commands.h"
#import "hooks.h"
#import "loader.h"
#import "project.h"
#import "settings.h"
#import "fl_vector.h"

static int failures;

static void check(BOOL ok, NSString *what) {
    printf("%s %s\n", ok ? "PASS" : "FAIL", what.UTF8String);
    if (!ok) failures++;
}

// This binary run as `platform_logic <unset-support | unset-logs>` with that variable unset: what the path reads then.
static int pathsChild(const char *which) {
    printf("%s\n", (strcmp(which, "unset-support") ? FLMLogDir() : FLMSupportDir()).fileSystemRepresentation);
    return 0;
}

// Runs this binary as above with both variables unset: its exit status and what it wrote.
static int unsetRun(NSString *which, NSString **output) {
    NSTask *task = [NSTask new];
    task.executableURL = [NSURL fileURLWithPath:NSProcessInfo.processInfo.arguments[0]];
    task.arguments = @[which];
    NSMutableDictionary *env = [NSProcessInfo.processInfo.environment mutableCopy];
    [env removeObjectsForKeys:@[@"FLMODS_SUPPORT_DIR", @"FLMODS_LOG_DIR"]];
    task.environment = env;
    NSPipe *pipe = [NSPipe pipe];
    task.standardOutput = pipe;
    task.standardError = pipe;
    [task launchAndReturnError:nil];
    NSData *data = [pipe.fileHandleForReading readDataToEndOfFile];
    [task waitUntilExit];
    *output = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    return task.terminationStatus;
}

static void test_paths(void) {
    NSString *support = NSProcessInfo.processInfo.environment[@"FLMODS_SUPPORT_DIR"];
    NSString *logs = NSProcessInfo.processInfo.environment[@"FLMODS_LOG_DIR"];
    NSString *out;
    int status = unsetRun(@"unset-support", &out);
    check(status == 70 && [out containsString:@"/Library/Application Support/Fruity Mods\n"] && [out hasPrefix:@"fruitymods: FLMODS_SUPPORT_DIR is unset"],
          [NSString stringWithFormat:@"paths: outside FL an unset FLMODS_SUPPORT_DIR stops the process before the real Application Support/Fruity Mods "
                                     @"(status %d: %@)", status, [out stringByTrimmingCharactersInSet:NSCharacterSet.newlineCharacterSet]]);
    status = unsetRun(@"unset-logs", &out);
    check(status == 70 && [out containsString:@"/Library/Logs/Fruity Mods\n"],
          [NSString stringWithFormat:@"paths: and an unset FLMODS_LOG_DIR before the real Logs/Fruity Mods (status %d)", status]);
    NSString *tmp = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"fm-paths-%d", getpid()]];
    setenv("FLMODS_SUPPORT_DIR", [tmp stringByAppendingPathComponent:@"support"].fileSystemRepresentation, 1);
    setenv("FLMODS_LOG_DIR", [tmp stringByAppendingPathComponent:@"logs"].fileSystemRepresentation, 1);
    check([FLMSupportDir() isEqual:[tmp stringByAppendingPathComponent:@"support"]], @"paths: FLMODS_SUPPORT_DIR names the support folder");
    check([FLMLogDir() isEqual:[tmp stringByAppendingPathComponent:@"logs"]], @"paths: FLMODS_LOG_DIR names the log folder");
    NSString *data = FLMModDataDir(@"ara");
    BOOL dir = NO;
    check([data isEqual:[tmp stringByAppendingPathComponent:@"support/data/ara"]] &&
              [NSFileManager.defaultManager fileExistsAtPath:data isDirectory:&dir] && dir,
          [NSString stringWithFormat:@"paths: a mod's data folder is <support>/data/<id> and exists (%@)", data]);
    check([FLMPlatformDir() hasSuffix:@"build/platform"],
          [NSString stringWithFormat:@"paths: the platform folder is the loaded dylib's (%@)", FLMPlatformDir()]);
    [NSFileManager.defaultManager removeItemAtPath:tmp error:nil];
    if (support) setenv("FLMODS_SUPPORT_DIR", support.fileSystemRepresentation, 1); else unsetenv("FLMODS_SUPPORT_DIR");
    if (logs) setenv("FLMODS_LOG_DIR", logs.fileSystemRepresentation, 1); else unsetenv("FLMODS_LOG_DIR");
}

static void test_strip_rule(void) {
    check(FLMTrackStripResolve(3) == -1 && !FLMTrackStripHasResolver(), @"strip rule: none set: track 3 has no strip, no rule");
    FLMTrackStripSetResolver(^int(int track) { return track + 1; });
    check(FLMTrackStripResolve(3) == 4 && FLMTrackStripHasResolver(), @"strip rule: a rule set: track 3 shows its answer, 4");
    FLMTrackStripSetResolver(nil);
    check(FLMTrackStripResolve(3) == -1 && !FLMTrackStripHasResolver(), @"strip rule: cleared: no strip, no rule again");
}

// Runs first: FLMSettings reads its folder once, when first used.
static void test_settings(void) {
    NSString *dir = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"fm-settings-%d", getpid()]];
    [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    setenv("FLMODS_SUPPORT_DIR", dir.fileSystemRepresentation, 1);
    NSArray *options = @[@[@"a", @"First"], @[@"b", @"Second"]];
    FLMSettingsAddSchema(@"t", @[@{@"key": @"t.flag", @"label": @"A flag", @"type": @"bool", @"default": @YES, @"help": @"Its help."},
                                 @{@"key": @"t.mode", @"label": @"A mode", @"type": @"choice", @"default": @"a", @"options": options},
                                 @{@"key": @"t.secret", @"type": @"hidden", @"default": @3},
                                 @{@"type": @"shortcut", @"command": @"t_cmd", @"label": @"Run it", @"default": @"ctrl+t"}]);
    NSDictionary *all = FLMSettings.shared.all;
    check([all[@"t.flag"] isEqual:@YES] && [all[@"t.mode"] isEqual:@"a"] && [all[@"t.secret"] isEqual:@3] &&
              [all[@"shortcuts"][@"t_cmd"] isEqual:@"ctrl+t"],
          [NSString stringWithFormat:@"settings: with an empty folder every row's default is the value, a shortcut's in shortcuts (%@)", all]);
    [@"{\"t.flag\": \"x\", \"t.mode\": \"b\", \"other\": 1}" writeToFile:[dir stringByAppendingPathComponent:@"settings.json"]
                                                              atomically:YES encoding:NSUTF8StringEncoding error:nil];
    [FLMSettings.shared reload];
    all = FLMSettings.shared.all;
    check([all[@"t.flag"] isEqual:@YES] && [all[@"t.mode"] isEqual:@"b"] && [all[@"other"] isEqual:@1],
          @"settings: a file value of the wrong type falls back to the default, the others and unknown keys are read");
    NSArray *rows = FLMSettingRows(@"t");
    check(rows.count == 3 && [rows[0][@"key"] isEqual:@"t.flag"] && [rows[0][@"kind"] isEqual:@"bool"] && [rows[0][@"help"] isEqual:@"Its help."] &&
              [rows[1][@"kind"] isEqual:options] && [rows[2][@"key"] isEqual:@"shortcuts/t_cmd"] && [rows[2][@"kind"] isEqual:@"text"],
          [NSString stringWithFormat:@"settings: the page's rows: a bool, the choice with its options as its kind, the shortcut a text row on "
                                     @"shortcuts/<command>; no row for a hidden one (%@)", [rows valueForKey:@"key"]]);
}

static void test_commands(void) {
    __block int ranA = 0, ranB = -1;
    FLMCommandRegister(@"a", @"Hint of a", ^(int track) { ranA++; });
    FLMCommandRegister(@"b", @"Hint of b", ^(int track) { ranB = track; });
    check([FLMCommandNames() isEqual:(@[@"a", @"b"])], @"commands: names in registration order");
    check(FLMCommandRun(@"b", 7) && ranB == 7 && ranA == 0, @"commands: running b runs its block with the track, 7");
    check(!FLMCommandRun(@"x", 0), @"commands: an unknown command doesn't run (NO)");
    check([FLMCommandHint(@"a") isEqual:@"Hint of a"] && [FLMCommandHint(@"x") isEqual:@""], @"commands: a's hint; \"\" for an unknown one");
}

// The loader's gate on the cases the manager app is tested on too (tests/shared_cases.json).
static void test_gate(void) {
    NSDictionary *cases = [NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:@"tests/shared_cases.json"] options:0 error:nil];
    check([cases[@"gate"] count] > 0, @"gate: tests/shared_cases.json read");
    id (^value)(id) = ^id(id v) { return [v isEqual:NSNull.null] ? nil : v; };
    for (NSDictionary *c in cases[@"gate"]) {
        NSDictionary *p = c[@"platform"] ?: cases[@"platform"];
        NSString *got = FLMModRefusal(value(c[@"manifest"]), c[@"folder"], p[@"fl_build"], c[@"disabled"], [NSSet setWithArray:c[@"loaded"]],
                                      p[@"version"], p[@"abi"], p[@"internal_abi"]);
        NSString *want = value(c[@"refusal"]);
        check(want ? [got isEqual:want] : got == nil,
              [NSString stringWithFormat:@"gate %@: %@ (got %@)", c[@"name"], want ?: @"loads", got ?: @"loads"]);
    }
}

// Project backups' names and rules; the names on the cases the manager app is tested on too (tests/shared_cases.json).
static void test_backups(void) {
    NSDictionary *cases = [NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:@"tests/shared_cases.json"] options:0 error:nil];
    for (NSDictionary *c in cases[@"backup_names"])
        check([FLMBackupFolderName(c[@"path"]) isEqual:c[@"folder"]],
              [NSString stringWithFormat:@"backups: %@ goes to \"%@\" (got \"%@\")", c[@"path"], c[@"folder"], FLMBackupFolderName(c[@"path"])]);
    check(![FLMBackupFolderName(@"/a/Song.flp") isEqual:FLMBackupFolderName(@"/b/Song.flp")], @"backups: two Song.flp in two folders: two folders");
    NSDateComponents *at = [NSDateComponents new];
    at.year = 2026, at.month = 12, at.day = 8, at.hour = 6;
    NSDate *six = [NSCalendar.currentCalendar dateFromComponents:at];
    check([FLMBackupFileName(six, @"flp") isEqual:@"2026-12-08 06.00.00.flp"], @"backups: a backup made at 06:00 local is \"2026-12-08 06.00.00.flp\"");
    NSArray *names = @[@"2026-12-08 06.00.00.flp", @"2026-12-06 06.00.00.flp", @"2026-12-07 06.00.00.flp", @"2026-12-05 06.00.00.flp",
                       @"2026-12-09 06.00.00.flp"];
    check([[NSSet setWithArray:FLMBackupsToPrune(names, 2)] isEqual:[NSSet setWithArray:@[@"2026-12-05 06.00.00.flp", @"2026-12-06 06.00.00.flp",
                                                                                         @"2026-12-07 06.00.00.flp"]]] &&
              FLMBackupsToPrune(names, 0).count == 0,
          @"backups: keeping 2 of 5 prunes the three oldest; keeping all (0) prunes none");
    NSArray *mixed = [names arrayByAddingObjectsFromArray:@[@"my copy.flp", @"zz notes.txt", @".DS_Store"]];
    check([[NSSet setWithArray:FLMBackupsToPrune(mixed, 2)] isEqual:[NSSet setWithArray:FLMBackupsToPrune(names, 2)]] &&
              FLMBackupsToPrune(@[@"2026-12-08 06.00.00.flp", @"my copy.flp", @"zz.flp"], 1).count == 0,
          @"backups: other files in the folder are neither pruned nor counted");
    NSDate *d = [NSDate dateWithTimeIntervalSince1970:1000];
    NSDictionary *file = @{NSFileSize: @10, NSFileModificationDate: d};
    check(!FLMBackupNeeded(file, file) && FLMBackupNeeded(nil, file) && FLMBackupNeeded(@{NSFileSize: @11, NSFileModificationDate: d}, file),
          @"backups: none needed when the newest has the file's size and date; needed without one or with another size");
}

static void replacement(void) {}

static void test_hooks(void) {
    void *original = NULL;
    BOOL early = FLMHookMethod(@"EarlyClick", @"TTestForm", (void *)replacement, &original);
    BOOL earlyAgain = FLMHookMethod(@"EarlyClick", @"TTestForm", (void *)replacement, &original);
    FLMHooksStart();
    BOOL afterStart = FLMHookMethod(@"EarlyClick", @"TTestForm", (void *)replacement, &original);
    check(early && !earlyAgain && !afterStart, @"hooks: a hook asked for before FLMHooksStart is kept (a second one is refused)");
    BOOL first = FLMHookMethod(@"TestClick", @"TTestForm", (void *)replacement, &original);
    BOOL second = FLMHookMethod(@"TestClick", @"TTestForm", (void *)replacement, &original);
    check(first && !second, @"hooks: a second hook on the same method is refused");
}

// FL's vector renderer gets a ring sector as two arcs: the outer one clockwise, the inner one back (fl_vector.h).
static void test_vector(void) {
    FLMSectorPath q = FLMVectorSectorPath(100, 100, 20, 60, 0, (float)M_PI / 2);
    check(fabsf(q.x[0] - 100) < 1e-3f && fabsf(q.y[0] - 40) < 1e-3f && fabsf(q.x[1] - 160) < 1e-3f && fabsf(q.y[1] - 100) < 1e-3f &&
              fabsf(q.x[2] - 120) < 1e-3f && fabsf(q.y[2] - 100) < 1e-3f && fabsf(q.x[3] - 100) < 1e-3f && fabsf(q.y[3] - 80) < 1e-3f && !q.large,
          @"vector: a quarter from straight up to the right, outer then inner corners, not a large arc");
    check(FLMVectorSectorPath(0, 0, 10, 50, -0.2f, (float)M_PI).large, @"vector: a wedge over half a turn is a large arc");
    check(q.outerSweep == 1 && q.innerSweep == 0, @"vector: the outer arc sweeps clockwise on screen, the inner one back");
    FLMSectorPath pie = FLMVectorSectorPath(10, 10, 0, 30, 0, 1);
    check(pie.x[2] == 10 && pie.y[2] == 10 && pie.x[3] == 10 && pie.y[3] == 10, @"vector: inner radius 0: the inner corners are the center");
}

int main(int argc, const char **argv) {
    if (argc > 1) return pathsChild(argv[1]);
    setenv("FLMODS_MIDI_NAME", "FL Mods Test platform_logic", 1);
    @autoreleasepool {
        test_settings();
        test_paths();
        test_strip_rule();
        test_commands();
        test_hooks();
        test_gate();
        test_backups();
        test_vector();
    }
    return failures;
}
