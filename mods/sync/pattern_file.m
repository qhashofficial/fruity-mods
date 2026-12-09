// Sync patterns in the project file (pattern_file.h).
#import "pattern_file.h"
#import <pthread.h>
#import "fl_undo.h"
#import "fpc.h"
#import "hooks.h"
#import "inline_hook.h"
#import "log.h"
#import "model.h"
#import "pattern_sync.h"
#import "settings.h"

static const uint8_t kMagic[4] = {'F', 'L', 'M', 'O'};

// The events of FLdt as (id, start, value start, value length), or nil when the bytes aren't an FL project of format 0.
static NSArray<NSArray<NSNumber *> *> *_Nullable eventsOf(NSData *d) {
    const uint8_t *b = d.bytes;
    NSUInteger n = d.length;
    if (n < 22 || memcmp(b, "FLhd", 4) || OSReadLittleInt32(b, 4) != 6 || OSReadLittleInt16(b, 8) != 0 || memcmp(b + 14, "FLdt", 4) ||
        (NSUInteger)OSReadLittleInt32(b, 18) + 22 != n)
        return nil;
    NSMutableArray *out = [NSMutableArray array];
    for (NSUInteger i = 22; i < n;) {
        NSUInteger start = i, len;
        uint8_t eid = b[i++];
        if (eid < 64) len = 1;
        else if (eid < 128) len = 2;
        else if (eid < 192) len = 4;
        else {
            len = 0;
            for (int shift = 0;; shift += 7) {
                if (i >= n || shift > 28) return nil;
                uint8_t x = b[i++];
                len |= (NSUInteger)(x & 0x7F) << shift;
                if (!(x & 0x80)) break;
            }
        }
        if (i + len > n) return nil;
        [out addObject:@[@(eid), @(start), @(i), @(len)]];
        i += len;
    }
    return out;
}

NSData *FLMSyncRecordEncode(NSIndexSet *patterns) {
    NSMutableData *payload = [NSMutableData dataWithBytes:kMagic length:4];
    uint8_t version = 1;
    uint16_t count = (uint16_t)patterns.count;
    [payload appendBytes:&version length:1];
    [payload appendBytes:&count length:2];  // arm64: little-endian, as the file
    [patterns enumerateIndexesUsingBlock:^(NSUInteger p, BOOL *stop) {
        uint16_t v = (uint16_t)p;
        [payload appendBytes:&v length:2];
    }];
    NSMutableData *event = [NSMutableData dataWithBytes:(uint8_t[]){FLMSyncEventID} length:1];
    for (NSUInteger len = payload.length;;) {  // varint: 7 bits a byte, low first
        uint8_t x = len & 0x7F;
        len >>= 7;
        x |= len ? 0x80 : 0;
        [event appendBytes:&x length:1];
        if (!len) break;
    }
    [event appendData:payload];
    return event;
}

static NSIndexSet *_Nullable decode(const uint8_t *p, NSUInteger len) {
    if (len < 7 || memcmp(p, kMagic, 4) || p[4] != 1) return nil;
    NSUInteger count = OSReadLittleInt16(p, 5);
    if (len != 7 + 2 * count) return nil;
    NSMutableIndexSet *out = [NSMutableIndexSet indexSet];
    for (NSUInteger k = 0; k < count; k++) {
        NSUInteger v = OSReadLittleInt16(p, 7 + 2 * k);
        if (v < 1 || v > 999) return nil;
        [out addIndex:v];
    }
    return out;
}

NSIndexSet *FLMSyncRecordFind(NSData *project) {
    for (NSArray<NSNumber *> *e in eventsOf(project) ?: @[])
        if (e[0].intValue == FLMSyncEventID) return decode((const uint8_t *)project.bytes + e[2].unsignedIntegerValue, e[3].unsignedIntegerValue);
    return nil;
}

NSData *FLMSyncProjectPatch(NSData *project, NSIndexSet *patterns) {
    NSArray<NSArray<NSNumber *> *> *events = eventsOf(project);
    if (!events) return nil;
    NSMutableData *out = [NSMutableData dataWithBytes:project.bytes length:22];
    for (NSArray<NSNumber *> *e in events) {
        if (e[0].intValue == FLMSyncEventID) continue;  // an earlier save's: replaced
        NSUInteger start = e[1].unsignedIntegerValue, end = e[2].unsignedIntegerValue + e[3].unsignedIntegerValue;
        [out appendBytes:(const uint8_t *)project.bytes + start length:end - start];
    }
    [out appendData:FLMSyncRecordEncode(patterns)];
    uint32_t length = OSSwapHostToLittleInt32((uint32_t)(out.length - 22));
    [out replaceBytesInRange:NSMakeRange(18, 4) withBytes:&length];
    return out;
}

static NSString *_Nullable patchFile(NSString *from, NSString *to, NSIndexSet *patterns) {
    NSData *file = [NSData dataWithContentsOfFile:from];
    NSData *patched = file ? FLMSyncProjectPatch(file, patterns) : nil;
    if (!patched) return file ? @"not an FL project" : @"can't read it";
    NSError *error = nil;
    if (![patched writeToFile:to options:NSDataWritingAtomic error:&error]) return error.localizedDescription ?: @"can't write it";
    return [[NSData dataWithContentsOfFile:to] isEqual:patched] ? nil : @"it reads back differently";
}

NSString *FLMPatternFilePatchDev(NSString *from, NSString *to, NSIndexSet *patterns) { return patchFile(from, to, patterns); }

// FL saved a file (FL's file save writes path + a suffix, checks it and renames it over path; 0 = saved): a project
// gets the flags appended. A failure leaves FL's file as FL wrote it.
typedef int32_t (*SaveFn)(const void *path, int32_t kind, void *a, uint8_t flags);
static SaveFn gSave;

// The patch reads and rewrites the whole file on the main thread at each save: fine for FL's project sizes (a few MB);
// a background write if a large project ever makes saving stutter.
static int32_t saveHook(const void *path, int32_t kind, void *a, uint8_t flags) {
    int32_t result = gSave(path, kind, a, flags);
    if (result != 0 || !pthread_main_np() || ![FLMSettings.shared.all[@"sync.save_pattern_sync"] boolValue] || !FLMPatternSyncReady())
        return result;
    NSString *file = FLMFpcString(path);
    if (![file.pathExtension.lowercaseString isEqual:@"flp"]) return result;
    NSString *why = patchFile(file, file, FLMSyncPatterns());
    if (why) FLMLog(@"sync patterns: not saved into %@: %@", file.lastPathComponent, why);
    else FLMLog(@"sync patterns: %lu saved into %@", (unsigned long)FLMSyncPatterns().count, file.lastPathComponent);
    return result;
}

// A project opened: the file's flags; a file without them (an older project, a template, a zipped one) the patterns
// Sync's rule routes (FLMSyncLegacyPatterns), unless the setting says older projects start plain. FL's start may not
// let the Playlist be read yet: tried again.
static void opened(NSString *_Nullable path, int tries) {
    if (!FLMPatternSyncReady()) return;
    NSData *file = [path.pathExtension.lowercaseString isEqual:@"flp"] ? [NSData dataWithContentsOfFile:path] : nil;
    NSIndexSet *saved = file ? FLMSyncRecordFind(file) : nil;
    NSIndexSet *on = saved;
    if (!on && [FLMSettings.shared.all[@"sync.old_projects"] isEqual:@"plain"]) on = [NSIndexSet indexSet];
    if (!on) {
        FLMModel *m = FLMModelRead();
        if (!m && tries < 20) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 4), dispatch_get_main_queue(), ^{ opened(path, tries + 1); });
            return;
        }
        on = m ? FLMSyncLegacyPatterns(m) : [NSIndexSet indexSet];
    }
    [on enumerateIndexesUsingBlock:^(NSUInteger p, BOOL *stop) { FLMPatternSetSyncRaw((int)p, YES); }];
    FLMLog(@"sync patterns: %lu on (%@)", (unsigned long)on.count,
           saved ? @"saved in the project" : on.count ? @"an older project: today's routing kept" : @"none saved");
}

// FL's open of any file: File > Open and recent projects, File > New and templates, FL's own reloads. A project (or a
// zipped one) clears every flag before FL reads it and gets its own once FL is done; an open FL refused (a missing
// file: no history reset) gives the flags back. A history reset without an open (Clear history, a change of undo
// levels) changes nothing.
typedef uint64_t (*OpenFileFn)(void *self, const void *path, int32_t flags);
static OpenFileFn gOpenFile;

static uint64_t openFileHook(void *self, const void *path, int32_t flags) {
    NSString *file = pthread_main_np() ? FLMFpcString(path) : nil, *ext = file.pathExtension.lowercaseString;
    if (!([ext isEqual:@"flp"] || [ext isEqual:@"zip"]) || !FLMPatternSyncReady()) return gOpenFile(self, path, flags);
    NSIndexSet *before = FLMSyncPatterns();
    uint64_t resets = FLMUndoResetCount(), serial = FLMUndoNewestSerial();
    for (int p = 1; p <= 999; p++) FLMPatternSetSyncRaw(p, NO);
    uint64_t result = gOpenFile(self, path, flags);
    // FL's loader resets the history: it didn't run
    if (FLMUndoResetCount() == resets && FLMUndoNewestSerial() == serial) {
        [before enumerateIndexesUsingBlock:^(NSUInteger p, BOOL *stop) { FLMPatternSetSyncRaw((int)p, YES); }];
        return result;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 4), dispatch_get_main_queue(), ^{ opened(file, 0); });
    return result;
}

void FLMPatternFileStart(void) {
    FLMHooksOnEngineLoaded(^{
        if (!FLMInlineHookAnchor(@"sync_project_save_file", (void *)saveHook, (void **)&gSave))
            FLMLog(@"sync patterns: FL's save not hooked: flags won't be saved in projects");
        if (!FLMInlineHookAnchor(@"sync_open_file", (void *)openFileHook, (void **)&gOpenFile))
            FLMLog(@"sync patterns: FL's open not hooked: flags won't be read from projects");
    });
}
