// The run-state file (runstate.h): one JSON object per running FL, written again after each step and removed when FL
// quits.
#import "runstate.h"
#import <AppKit/AppKit.h>
#import "hooks.h"
#import "log.h"
#import "paths.h"

#ifndef FLM_VERSION
#define FLM_VERSION "0.0.0"
#endif
#ifndef FLM_COMMIT
#define FLM_COMMIT "dev"
#endif

static NSMutableDictionary *gState;
static NSString *gPath;
static char *gFile;  // gPath for atexit
static BOOL gEnded;

static void writeState(void) {
    if (!gPath || gEnded) return;  // not started (a test, a tool, a process that isn't FL), or FL quits
    NSData *data = [NSJSONSerialization dataWithJSONObject:gState options:NSJSONWritingPrettyPrinted | NSJSONWritingSortedKeys error:nil];
    if (![data writeToFile:gPath atomically:YES]) FLMLog(@"run state: %@ not written", gPath);
}

void FLMRunStateStart(NSString *flBuild) {
    NSString *dir = [FLMSupportDir() stringByAppendingPathComponent:@"state/run"];
    [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    gPath = [dir stringByAppendingPathComponent:[NSString stringWithFormat:@"%d.json", getpid()]];
    NSISO8601DateFormatter *iso = [NSISO8601DateFormatter new];  // UTC, "…Z"
    gState = [@{@"pid": @(getpid()), @"started": [iso stringFromDate:NSDate.date], @"fl_app": NSBundle.mainBundle.bundlePath ?: @"",
                @"fl_build": flBuild, @"platform": @{@"version": @FLM_VERSION, @"commit": @FLM_COMMIT}, @"phase": @"starting",
                @"hooks": NSNull.null, @"anchors": NSNull.null, @"mods": @[]} mutableCopy];
    writeState();
    // Whichever way FL quits: AppKit's terminate, FL's main form going (FL's own quit), exit().
    gFile = strdup(gPath.fileSystemRepresentation);
    atexit(FLMRunStateEnd);
    for (NSString *name in @[NSApplicationWillTerminateNotification, FLMFLQuits])
        [NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:nil usingBlock:^(NSNotification *n) { FLMRunStateEnd(); }];
    // No AppKit before FL's main has made its own NSApplication subclass: the main queue runs after.
    dispatch_async(dispatch_get_main_queue(), ^{ NSApp.dockTile.badgeLabel = @"MODS"; });
}

void FLMRunStateEnd(void) {
    if (!gFile || gEnded) return;
    gEnded = YES;
    unlink(gFile);
}

void FLMRunStatePhase(NSString *phase) {
    gState[@"phase"] = phase;
    writeState();
}

void FLMRunStateMods(NSArray<NSDictionary *> *status) {
    gState[@"mods"] = status;
    writeState();
}

void FLMRunStateProblems(NSString *hooks, NSString *anchors) {
    gState[@"hooks"] = hooks ?: NSNull.null;
    gState[@"anchors"] = anchors ?: NSNull.null;
    writeState();
}
