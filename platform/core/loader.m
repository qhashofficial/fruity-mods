// The loader and its gate (loader.h): reads each mod folder's mod.json, refuses a mod with a reason the user sees, and
// starts the rest through fm_mod_main.
#import "loader.h"
#import "anchors.h"
#import "clip_render.h"
#import "commands.h"
#import "fl_native.h"
#import "fl_paint.h"
#import "fl_undo.h"
#import "fruitymods.h"
#import "hooks.h"
#import "host.h"
#import "log.h"
#import "runstate.h"
#import "settings.h"
#import "track_menu.h"

#import <dlfcn.h>

#ifndef FLM_VERSION
#define FLM_VERSION "0.0.0"
#endif
#ifndef FLM_INTERNAL_ABI
#define FLM_INTERNAL_ABI ""
#endif

static NSArray<NSDictionary *> *gStatus;
static NSMutableArray<NSDictionary *> *gInfos;

NSArray<NSDictionary *> *FLMModsStatus(void) { return gStatus ?: @[]; }

void FLMModInfoRegister(NSString *id, NSString *name, NSString *version, NSString *description) {
    if (!id.length) return;
    if (!gInfos) gInfos = [NSMutableArray array];
    NSDictionary *info = @{@"id": id, @"name": name.length ? name : id, @"version": version ?: @"", @"description": description ?: @""};
    NSUInteger at = [[gInfos valueForKey:@"id"] indexOfObject:id];
    if (at == NSNotFound) [gInfos addObject:info];
    else gInfos[at] = info;
}

NSArray<NSDictionary *> *FLMModInfos(void) { return [gInfos copy] ?: @[]; }

static NSString *textOf(NSDictionary *m, NSString *key) { return [m[key] isKindOfClass:NSString.class] ? m[key] : nil; }

static NSArray<NSString *> *listOf(NSDictionary *m, NSString *key) {
    NSArray *a = [m[key] isKindOfClass:NSArray.class] ? m[key] : @[];
    return [a filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(id x, NSDictionary *b) { return [x isKindOfClass:NSString.class]; }]];
}

// "0.2" -> {0, 2}; NO for anything else.
static BOOL majorMinor(NSString *text, int *major, int *minor) {
    NSArray<NSString *> *parts = [text componentsSeparatedByString:@"."];
    NSCharacterSet *digits = NSCharacterSet.decimalDigitCharacterSet.invertedSet;
    if (parts.count != 2 || !parts[0].length || !parts[1].length || [parts[0] rangeOfCharacterFromSet:digits].length ||
        [parts[1] rangeOfCharacterFromSet:digits].length)
        return NO;
    *major = parts[0].intValue;
    *minor = parts[1].intValue;
    return YES;
}

static NSComparisonResult versionCompare(NSString *a, NSString *b) { return [a compare:b options:NSNumericSearch]; }

NSString *FLMModRefusal(id manifest, NSString *folder, NSString *flBuild, NSArray<NSString *> *disabled, NSSet<NSString *> *loaded,
                        NSString *platformVersion, NSString *abi, NSString *internalABI) {
    if (!manifest) return @"no mod.json";
    if (![manifest isKindOfClass:NSDictionary.class]) return @"mod.json isn't a JSON object";
    NSDictionary *m = manifest;
    NSString *id = textOf(m, @"id") ?: @"?";
    NSRegularExpression *valid = [NSRegularExpression regularExpressionWithPattern:@"^[a-z][a-z0-9_]{1,23}$" options:0 error:nil];
    if (![valid firstMatchInString:id options:0 range:NSMakeRange(0, id.length)])
        return [NSString stringWithFormat:@"its id %@ isn't a valid mod id", id];
    if (![id isEqual:folder]) return [NSString stringWithFormat:@"its id %@ isn't the folder's name", id];
    if ([disabled containsObject:id]) return @"turned off";
    // While the major is 0 the minor must match; from 1.0 on the platform's minor must be at least the mod's.
    NSString *api = textOf(m, @"api") ?: @"?";
    int want, wantMinor, have, haveMinor;
    BOOL fits = majorMinor(api, &want, &wantMinor) && majorMinor(abi, &have, &haveMinor) && want == have &&
                (have == 0 ? wantMinor == haveMinor : wantMinor <= haveMinor);
    if (!fits) return [NSString stringWithFormat:@"needs Fruity Mods API %@, this is %@", api, abi];
    NSString *minimum = textOf(m, @"platform");
    if (minimum && versionCompare(minimum, platformVersion) == NSOrderedDescending)
        return [NSString stringWithFormat:@"needs Fruity Mods %@ or later, this is %@", minimum, platformVersion];
    NSString *internal = textOf(m, @"internal_abi");
    if (internal && ![internal isEqual:internalABI]) return @"built for another Fruity Mods build: update it";
    NSArray<NSString *> *builds = listOf(m, @"fl_builds");  // empty: any build, as with none listed
    if (!builds.count && [listOf(m, @"capabilities") containsObject:@FM_CAP_RAW]) return @"uses FL internals but lists no FL builds";
    if (builds.count && ![builds containsObject:flBuild])
        return [NSString stringWithFormat:@"made for FL %@, this is FL %@", [builds componentsJoinedByString:@", "], flBuild];
    for (NSString *dep in listOf(m, @"depends"))
        if (![loaded containsObject:dep]) return [NSString stringWithFormat:@"needs the mod %@, which isn't loaded", dep];
    return nil;
}

// The services a capability names, started before the mod's entry (each Start is idempotent).
static void startCapabilities(NSArray<NSString *> *capabilities) {
    if ([capabilities containsObject:@FM_CAP_TRACK_MENU]) FLMTrackMenuStart();
    if ([capabilities containsObject:@FM_CAP_PAINT]) FLMPaintStart();  // boxes dropped with their forms
    BOOL undo = [capabilities containsObject:@FM_CAP_UNDO], mixer = [capabilities containsObject:@FM_CAP_MIXER_EVENTS],
         clips = [capabilities containsObject:@FM_CAP_CLIP_EVENTS];
    if (undo || mixer || clips)
        FLMHooksOnEngineLoaded(^{
            if (undo) FLMUndoStart();
            if (mixer) FLMNativeStart();
            if (clips) FLMClipRenderStart();
        });
}

// The gate's last check: the library opens, has fm_mod_main and its start returns 0. Nil when it started, else why not.
static NSString *start(NSString *folder, NSDictionary *m, NSString *flBuild) {
    NSString *id = m[@"id"];
    NSString *library = textOf(m, @"library") ?: [id stringByAppendingString:@".dylib"];
    void *handle = dlopen([folder stringByAppendingPathComponent:library].fileSystemRepresentation, RTLD_NOW | RTLD_GLOBAL);
    if (!handle) return [NSString stringWithFormat:@"%s", dlerror()];
    int (*entry)(const FMHost *) = (int (*)(const FMHost *))dlsym(handle, "fm_mod_main");
    if (!entry) return [NSString stringWithFormat:@"%@ has no fm_mod_main", library];
    NSArray<NSString *> *capabilities = listOf(m, @"capabilities");
    NSArray *rows = [m[@"settings"] isKindOfClass:NSArray.class] ? m[@"settings"] : @[];
    FLMSettingsAddSchema(id, rows);
    FLMAnchorsAddDir([folder stringByAppendingPathComponent:@"anchors"]);
    FLMHooksSetOwner(id);
    startCapabilities(capabilities);
    NSArray<NSString *> *commands = FLMCommandNames();
    int result = entry(FLMHostMake(id, folder, flBuild, capabilities));
    FLMHooksSetOwner(nil);
    if (!result) return nil;
    // Turned off for this run: none of its code runs when FL's engine loads or from a menu item or shortcut.
    FLMHooksDropOwner(id);
    FLMSettingRowsRemove(id);
    for (NSString *name in FLMCommandNames())
        if (![commands containsObject:name]) FLMCommandRemove(name);
    return [NSString stringWithFormat:@"its start returned %d", result];
}

NSArray<NSDictionary *> *FLMModsLoad(NSString *dir, NSString *flBuild, NSArray<NSString *> *disabled) {
    if (![disabled isKindOfClass:NSArray.class]) disabled = @[];
    NSString *abi = [NSString stringWithFormat:@"%d.%d", FM_ABI_MAJOR, FM_ABI_MINOR];
    // Every folder with what its mod.json says (nil when it has none or it doesn't parse).
    NSMutableArray<NSDictionary *> *pending = [NSMutableArray array];
    for (NSString *name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:dir error:nil]) {
        NSString *folder = [dir stringByAppendingPathComponent:name];
        BOOL isDir = NO;
        if ([name hasPrefix:@"."] || ![NSFileManager.defaultManager fileExistsAtPath:folder isDirectory:&isDir] || !isDir) continue;
        NSData *data = [NSData dataWithContentsOfFile:[folder stringByAppendingPathComponent:@"mod.json"]];
        id m = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        NSDictionary *d = [m isKindOfClass:NSDictionary.class] ? m : nil;
        if (d) FLMModInfoRegister(name, textOf(d, @"name"), textOf(d, @"version"), textOf(d, @"description"));
        int order = [d[@"order"] isKindOfClass:NSNumber.class] ? [d[@"order"] intValue] : 100;
        [pending addObject:@{@"name": name, @"folder": folder, @"order": @(order), @"manifest": m ?: NSNull.null}];
    }
    [pending sortUsingDescriptors:@[[NSSortDescriptor sortDescriptorWithKey:@"order" ascending:YES],
                                    [NSSortDescriptor sortDescriptorWithKey:@"name" ascending:YES]]];
    NSMutableArray<NSDictionary *> *status = [NSMutableArray array];
    NSMutableSet<NSString *> *loaded = [NSMutableSet set];
    while (pending.count) {
        // The first in order whose dependencies are no longer waiting their turn (a cycle: the first, refused).
        NSSet *waiting = [NSSet setWithArray:[pending valueForKey:@"name"]];
        NSDictionary *next = pending.firstObject;
        for (NSDictionary *p in pending) {
            NSDictionary *m = [p[@"manifest"] isKindOfClass:NSDictionary.class] ? p[@"manifest"] : nil;
            BOOL ready = YES;
            for (NSString *dep in listOf(m, @"depends")) ready = ready && ([dep isEqual:p[@"name"]] || ![waiting containsObject:dep]);
            if (ready) {
                next = p;
                break;
            }
        }
        [pending removeObject:next];
        NSString *name = next[@"name"];
        id manifest = [next[@"manifest"] isEqual:NSNull.null] ? nil : next[@"manifest"];
        NSString *why = FLMModRefusal(manifest, name, flBuild, disabled, loaded, @FLM_VERSION, abi, @FLM_INTERNAL_ABI);
        NSString *state = !why ? nil : [why isEqual:@"turned off"] ? @"off" : @"refused";
        if (!why) {
            FLMRunStatePhase([@"loading:" stringByAppendingString:name]);  // a start that dies is recorded with the mod's id
            why = start(next[@"folder"], manifest, flBuild);
            state = why ? @"failed" : @"loaded";
        }
        if ([state isEqual:@"loaded"]) [loaded addObject:name];
        FLMLog(@"mods: %@ %@%@", name, state, why ? [@": " stringByAppendingString:why] : @"");
        NSDictionary *m = [manifest isKindOfClass:NSDictionary.class] ? manifest : nil;
        [status addObject:@{@"id": name, @"name": textOf(m, @"name") ?: name, @"version": textOf(m, @"version") ?: @"", @"state": state,
                            @"reason": why ?: @""}];
    }
    gStatus = status;
    FLMRunStateMods(status);
    FLMRunStatePhase(@"running");
    return status;
}
