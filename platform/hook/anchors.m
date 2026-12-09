// The anchors table (anchors.h): the platform's file and each mod's file for the running FL build, every function
// anchor checked against its bytes in FL's engine.
#import "anchors.h"
#import "log.h"
#import "paths.h"

static NSDictionary<NSString *, NSValue *> *gAnchors;
static NSDictionary<NSString *, NSNumber *> *gFields;
static NSString *gProblem = @"FLEngine not loaded yet";

static NSString *anchorsDirectory(void) {
    NSString *dir = NSProcessInfo.processInfo.environment[@"FLMODS_ANCHORS_DIR"];
    if (dir.length) return dir;
    return [FLMPlatformDir() stringByAppendingPathComponent:@"anchors"];
}

static NSData *dataFromHex(NSString *hex) {
    NSMutableData *d = [NSMutableData dataWithCapacity:hex.length / 2];
    for (NSUInteger i = 0; i + 1 < hex.length; i += 2) {
        unsigned char b = (unsigned char)strtoul([hex substringWithRange:NSMakeRange(i, 2)].UTF8String, NULL, 16);
        [d appendBytes:&b length:1];
    }
    return d;
}

static NSMutableArray<NSString *> *gDirs;  // the mods' anchors folders, after the platform's
static const void *gBase;
static NSString *gSha;

// One anchors file into the table: its items verified against FL's engine; a name already there is refused. NO when the
// file is missing or made for another engine (why: the text for the Mods menu).
static BOOL loadFile(NSString *dir, NSString *build, NSMutableDictionary *ok, NSMutableDictionary *fields, NSUInteger *bad,
                     NSString **why) {
    NSData *json = [NSData dataWithContentsOfFile:[dir stringByAppendingPathComponent:[build stringByAppendingString:@".json"]]];
    NSDictionary *doc = json ? [NSJSONSerialization JSONObjectWithData:json options:0 error:nil] : nil;
    if (![doc isKindOfClass:NSDictionary.class]) {
        *why = [NSString stringWithFormat:@"Native actions disabled: no anchors for FL %@", build];
        return NO;
    }
    if (![doc[@"engine_sha256"] isEqual:gSha]) {
        *why = [NSString stringWithFormat:@"Native actions disabled: anchors don't match the FL %@ engine", build];
        return NO;
    }
    for (NSString *name in doc[@"items"]) {
        if (ok[name] || fields[name]) {
            FLMLog(@"anchor %@ of %@ refused: the name is taken", name, dir);
            continue;
        }
        NSDictionary *item = doc[@"items"][name];
        uintptr_t off = strtoull([item[@"offset"] UTF8String], NULL, 16);
        if ([item[@"kind"] isEqual:@"field"]) {  // offset inside an FL object
            fields[name] = @(off);
            continue;
        }
        const uint8_t *addr = (const uint8_t *)gBase + off;
        NSString *sig = item[@"signature"];
        if (sig.length) {
            NSData *expected = dataFromHex(sig);
            if (memcmp(addr, expected.bytes, expected.length) != 0) {
                FLMLog(@"anchor %@ refused: bytes at %#lx don't match its signature", name, (unsigned long)off);
                (*bad)++;
                continue;
            }
        }
        ok[name] = [NSValue valueWithPointer:addr];
    }
    return YES;
}

static NSString *flBuild(void) { return [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleVersion"] ?: @"unknown"; }

void FLMAnchorsLoad(const void *base, NSString *enginePath, NSString *sha) {
    (void)enginePath;
    gBase = base;
    gSha = sha;
    NSString *build = flBuild(), *why = nil;
    NSMutableDictionary *ok = [NSMutableDictionary dictionary], *fields = [NSMutableDictionary dictionary];
    NSUInteger bad = 0;
    if (!loadFile(anchorsDirectory(), build, ok, fields, &bad, &why)) {
        gProblem = why;
        FLMLog(@"%@", gProblem);
        return;
    }
    for (NSString *dir in gDirs) {
        NSString *modWhy = nil;
        if (!loadFile(dir, build, ok, fields, &bad, &modWhy) && [NSFileManager.defaultManager fileExistsAtPath:dir])
            FLMLog(@"anchors of %@: %@", dir, modWhy);
    }
    gAnchors = ok;
    gFields = fields;
    gProblem = nil;
    FLMLog(@"anchors loaded for FL %@: %lu ok, %lu refused", build, (unsigned long)ok.count, (unsigned long)bad);
}

void FLMAnchorsAddDir(NSString *dir) {
    if (!gDirs) gDirs = [NSMutableArray array];
    [gDirs addObject:dir];
    if (!gBase || !gAnchors) return;  // read with the platform's when FL's engine loads
    NSMutableDictionary *ok = [gAnchors mutableCopy], *fields = [gFields mutableCopy];
    NSUInteger bad = 0;
    NSString *why = nil;
    if (loadFile(dir, flBuild(), ok, fields, &bad, &why)) {
        gAnchors = ok;
        gFields = fields;
    } else if ([NSFileManager.defaultManager fileExistsAtPath:dir]) {
        FLMLog(@"anchors of %@: %@", dir, why);
    }
}

void *FLMAnchor(NSString *name) { return gAnchors[name].pointerValue; }
NSInteger FLMAnchorField(NSString *name) { NSNumber *n = gFields[name]; return n ? n.integerValue : -1; }

NSDictionary<NSString *, NSNumber *> *FLMAnchorFields(NSArray<NSString *> *names) {
    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    for (NSString *n in names) {
        NSNumber *v = gFields[n];
        if (!v) return nil;
        out[n] = v;
    }
    return out;
}
NSString *FLMAnchorsProblem(void) { return gProblem; }
