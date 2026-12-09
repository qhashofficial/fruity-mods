// The mod loader (platform/core/loader.m) against fake mods on the public SDK (fakemods/fake.c), in a temporary mods
// folder. Linked against build/platform/fruitymods.dylib and run from the repo root.
// Usage: loader <fake.dylib> <fake-noentry.dylib>
#import <Foundation/Foundation.h>
#import "loader.h"

static int failures;

static void check(BOOL ok, NSString *what) {
    printf("%s %s\n", ok ? "PASS" : "FAIL", what.UTF8String);
    if (!ok) failures++;
}

static NSString *gDir;

static NSString *folderOf(NSString *name) { return [gDir stringByAppendingPathComponent:name]; }

// A mod folder: `manifest` as mod.json (a string is written as it is), the dylib as <name>.dylib.
static void mod(NSString *name, id manifest, NSString *dylib) {
    NSString *folder = folderOf(name);
    [NSFileManager.defaultManager createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:nil];
    NSData *json = [manifest isKindOfClass:NSString.class] ? [manifest dataUsingEncoding:NSUTF8StringEncoding]
                                                         : [NSJSONSerialization dataWithJSONObject:manifest options:0 error:nil];
    [json writeToFile:[folder stringByAppendingPathComponent:@"mod.json"] atomically:YES];
    [NSFileManager.defaultManager copyItemAtPath:dylib toPath:[folder stringByAppendingPathComponent:[name stringByAppendingString:@".dylib"]]
                                           error:nil];
}

static NSDictionary *manifest(NSString *id, NSDictionary *more) {
    NSMutableDictionary *m = [@{@"manifest": @1, @"id": id, @"name": id, @"version": @"1.0.0", @"api": @"0.2"} mutableCopy];
    [m addEntriesFromDictionary:more];
    return m;
}

static NSString *text(NSString *path) {
    return [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil];
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc < 3) return 2;
        NSString *dylib = @(argv[1]), *noentry = @(argv[2]);
        gDir = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"flmods-loader-%d", getpid()]];
        NSString *build = @"26.2.0.5708";
        mod(@"good", manifest(@"good", @{@"name": @"Good mod", @"version": @"1.2.0", @"fl_builds": @[build]}), dylib);
        mod(@"oldfl", manifest(@"oldfl", @{@"fl_builds": @[@"25.1.0.1000"]}), dylib);
        mod(@"newapi", manifest(@"newapi", @{@"api": @"0.9"}), dylib);
        mod(@"off", manifest(@"off", @{}), dylib);
        mod(@"fails", manifest(@"fails", @{}), dylib);
        mod(@"noentry", manifest(@"noentry", @{}), noentry);
        mod(@"a_dep", manifest(@"a_dep", @{@"depends": @[@"base"]}), dylib);
        mod(@"base", manifest(@"base", @{}), dylib);
        mod(@"z_first", manifest(@"z_first", @{@"order": @1}), dylib);
        mod(@"a_last", manifest(@"a_last", @{}), dylib);
        mod(@"broken", @"{not json", dylib);
        mod(@"renamed", manifest(@"other", @{}), dylib);

        NSArray<NSDictionary *> *status = FLMModsLoad(gDir, build, @[@"off"]);
        NSMutableDictionary<NSString *, NSDictionary *> *byId = [NSMutableDictionary dictionary];
        for (NSDictionary *s in status) byId[s[@"id"]] = s;
        NSString *(^state)(NSString *) = ^NSString *(NSString *name) { return byId[name][@"state"]; };
        NSString *(^reason)(NSString *) = ^NSString *(NSString *name) { return byId[name][@"reason"]; };
        NSString *line = text([folderOf(@"good") stringByAppendingPathComponent:@"started"]);
        check([state(@"good") isEqual:@"loaded"] && [line isEqual:@"good 26.2.0.5708 0.2"],
              [NSString stringWithFormat:@"a mod for this FL build loads; fm_mod_main gets its id, FL's build and the ABI (%@)", line]);
        check([state(@"oldfl") isEqual:@"refused"] && [reason(@"oldfl") isEqual:@"made for FL 25.1.0.1000, this is FL 26.2.0.5708"],
              [NSString stringWithFormat:@"another FL build: refused (%@)", reason(@"oldfl")]);
        check([state(@"newapi") isEqual:@"refused"] && [reason(@"newapi") isEqual:@"needs Fruity Mods API 0.9, this is 0.2"],
              [NSString stringWithFormat:@"another API: refused (%@)", reason(@"newapi")]);
        check([state(@"off") isEqual:@"off"] && [reason(@"off") isEqual:@"turned off"] && !text([folderOf(@"off") stringByAppendingPathComponent:@"started"]),
              [NSString stringWithFormat:@"turned off: off, not opened (%@)", reason(@"off")]);
        check([state(@"fails") isEqual:@"failed"] && [reason(@"fails") isEqual:@"its start returned 3"],
              [NSString stringWithFormat:@"an entry returning 3: failed (%@)", reason(@"fails")]);
        check([state(@"noentry") isEqual:@"failed"] && [reason(@"noentry") containsString:@"has no fm_mod_main"],
              [NSString stringWithFormat:@"no entry point: failed (%@)", reason(@"noentry")]);
        check([state(@"broken") isEqual:@"refused"] && [reason(@"broken") isEqual:@"no mod.json"],
              [NSString stringWithFormat:@"a mod.json that doesn't parse: refused (%@)", reason(@"broken")]);
        check([state(@"renamed") isEqual:@"refused"] && [reason(@"renamed") isEqual:@"its id other isn't the folder's name"],
              [NSString stringWithFormat:@"an id that isn't the folder's name: refused (%@)", reason(@"renamed")]);
        NSArray<NSString *> *order = [(text([gDir stringByAppendingPathComponent:@"order"]) ?: @"")
            componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        NSUInteger (^at)(NSString *) = ^NSUInteger(NSString *name) { return [order indexOfObject:name]; };
        check(at(@"base") != NSNotFound && at(@"a_dep") != NSNotFound && at(@"base") < at(@"a_dep"),
              [NSString stringWithFormat:@"a mod starts after the mod it depends on (%@)", [order componentsJoinedByString:@" "]]);
        check(at(@"z_first") != NSNotFound && at(@"a_last") != NSNotFound && at(@"z_first") < at(@"a_last") && at(@"z_first") == 0,
              @"a lower order starts first, whatever its id");
        check([state(@"a_dep") isEqual:@"loaded"] && [state(@"base") isEqual:@"loaded"] && [state(@"z_first") isEqual:@"loaded"] &&
                  [state(@"a_last") isEqual:@"loaded"],
              @"the mods that fail or are refused leave every other mod loading");
        check(status.count == 12 && [FLMModsStatus() isEqual:status] && [byId[@"good"][@"name"] isEqual:@"Good mod"] &&
                  [byId[@"good"][@"version"] isEqual:@"1.2.0"],
              @"one status entry per folder with its name and version, kept for the status command");
        NSDictionary *infos = [NSDictionary dictionaryWithObjects:FLMModInfos() forKeys:[FLMModInfos() valueForKey:@"id"]];
        check([infos[@"good"] isEqual:(@{@"id": @"good", @"name": @"Good mod", @"version": @"1.2.0", @"description": @""})] &&
                  [infos[@"oldfl"][@"name"] isEqual:@"oldfl"],
              @"every mod.json read gives the mods window its name and version, refused ones too");
        [NSFileManager.defaultManager removeItemAtPath:gDir error:nil];
        printf("mod loader: %d failed\n", failures);
    }
    return failures ? 1 : 0;
}
