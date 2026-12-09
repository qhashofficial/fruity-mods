// The project service (project.h): backups and the recent-projects journal, the app's open requests and FL's hooked
// open of a file.
#import "project.h"
#import <AppKit/AppKit.h>
#import <CommonCrypto/CommonDigest.h>
#import <copyfile.h>
#import "fpc.h"
#import "hooks.h"
#import "inline_hook.h"
#import "log.h"
#import "menu.h"
#import "paths.h"
#import "settings.h"

NSString *const FLMProjectOpened = @"FLMProjectOpened";

NSString *FLMBackupFolderName(NSString *projectPath) {
    const char *utf8 = projectPath.UTF8String;  // the path's own bytes: no normalization
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(utf8, (CC_LONG)strlen(utf8), digest);
    return [NSString stringWithFormat:@"%@ %02x%02x%02x%02x", projectPath.lastPathComponent.stringByDeletingPathExtension, digest[0], digest[1],
                                      digest[2], digest[3]];
}

NSString *FLMBackupFileName(NSDate *date, NSString *extension) {
    NSDateFormatter *f = [NSDateFormatter new];
    f.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    f.dateFormat = @"yyyy-MM-dd HH.mm.ss";
    return [[f stringFromDate:date] stringByAppendingPathExtension:extension];
}

// The platform's own backups among a folder's names ("yyyy-MM-dd HH.mm.ss.<ext>"): a file the user left there isn't
// one.
static NSArray<NSString *> *ownBackups(NSArray<NSString *> *names) {
    return [names filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"SELF MATCHES %@", @"\\d{4}-\\d{2}-\\d{2} \\d{2}\\.\\d{2}\\.\\d{2}\\.[^/]+"]];
}

NSArray<NSString *> *FLMBackupsToPrune(NSArray<NSString *> *names, NSInteger keep) {
    names = ownBackups(names);
    if (keep <= 0 || (NSInteger)names.count <= keep) return @[];
    // The names are dates that sort as text.
    NSArray *newestFirst = [[names sortedArrayUsingSelector:@selector(compare:)] reverseObjectEnumerator].allObjects;
    return [newestFirst subarrayWithRange:NSMakeRange((NSUInteger)keep, names.count - (NSUInteger)keep)];
}

BOOL FLMBackupNeeded(NSDictionary *newest, NSDictionary *file) {
    return !newest || ![newest[NSFileSize] isEqual:file[NSFileSize]] || ![newest[NSFileModificationDate] isEqual:file[NSFileModificationDate]];
}

static NSString *backupsDir(void) { return [FLMSupportDir() stringByAppendingPathComponent:@"Project Backups"]; }

// state/recent.json: newest first, one entry per path, at most 50.
static void journal(NSString *path, NSString *backup) {
    NSString *file = [FLMSupportDir() stringByAppendingPathComponent:@"state/recent.json"];
    NSArray *old = [NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:file] ?: NSData.data options:0 error:nil];
    NSMutableArray *entries = [NSMutableArray array];
    NSISO8601DateFormatter *iso = [NSISO8601DateFormatter new];
    [entries addObject:@{@"path": path, @"opened": [iso stringFromDate:NSDate.date], @"backup": backup ?: NSNull.null}];
    for (NSDictionary *e in [old isKindOfClass:NSArray.class] ? old : @[])
        if ([e isKindOfClass:NSDictionary.class] && ![e[@"path"] isEqual:path] && entries.count < 50) [entries addObject:e];
    [NSFileManager.defaultManager createDirectoryAtPath:file.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
    [[NSJSONSerialization dataWithJSONObject:entries options:NSJSONWritingPrettyPrinted error:nil] writeToFile:file atomically:YES];
}

static BOOL fail(NSString *path, NSString *text, NSString **why) {
    FLMLog(@"project backup failed: %@: %@", path, text);
    FLMBubble([@"Fruity Mods couldn't back up this project: " stringByAppendingString:text]);
    if (why) *why = text;
    return NO;
}

static BOOL insideBackups(NSString *path) {
    return [path.stringByStandardizingPath hasPrefix:[backupsDir().stringByStandardizingPath stringByAppendingString:@"/"]];
}

// The copy itself: YES with the backup the journal names in `made` (the newest one when the file is unchanged, nil when
// backups are off), NO with `why` when it failed.
static BOOL backUp(NSString *path, NSString **made, NSString **why) {
    NSDictionary *all = FLMSettings.shared.all;
    *made = nil;
    if ([all[@"platform.backup_on_open"] isEqual:@NO]) return YES;  // off: still a recent project
    NSFileManager *fm = NSFileManager.defaultManager;
    NSError *error;
    NSDictionary *attributes = [fm attributesOfItemAtPath:path error:&error];
    if (!attributes) return fail(path, error.localizedDescription ?: @"the file can't be read", why);
    NSString *folder = [backupsDir() stringByAppendingPathComponent:FLMBackupFolderName(path)];
    NSArray<NSString *> *names = ownBackups([fm contentsOfDirectoryAtPath:folder error:nil] ?: @[]);
    NSString *newest = [names sortedArrayUsingSelector:@selector(compare:)].lastObject;
    NSString *backup = newest ? [folder stringByAppendingPathComponent:newest] : nil;
    if (FLMBackupNeeded(backup ? [fm attributesOfItemAtPath:backup error:nil] : nil, attributes)) {
        if (![fm createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:&error])
            return fail(path, error.localizedDescription, why);
        NSString *extension = path.pathExtension.length ? path.pathExtension : @"flp";
        backup = [folder stringByAppendingPathComponent:FLMBackupFileName(NSDate.date, extension)];
        // A clone where the volume can (never COPYFILE_CLONE_FORCE: a copy across volumes), with the file's dates.
        if (copyfile(path.fileSystemRepresentation, backup.fileSystemRepresentation, NULL, COPYFILE_CLONE | COPYFILE_ALL) != 0)
            return fail(path, [NSString stringWithFormat:@"%s", strerror(errno)], why);
        NSInteger keep = [all[@"platform.backup_keep"] respondsToSelector:@selector(integerValue)] ? [all[@"platform.backup_keep"] integerValue] : 10;
        names = [names arrayByAddingObject:backup.lastPathComponent];
        for (NSString *old in FLMBackupsToPrune(names, keep)) [fm removeItemAtPath:[folder stringByAppendingPathComponent:old] error:nil];
        FLMLog(@"project backed up: %@ -> %@", path, backup);
    }
    *made = backup;
    return YES;
}

BOOL FLMProjectBackup(NSString *path, NSString **why) {
    if (insideBackups(path)) return YES;  // a backup itself
    NSString *made;
    if (!backUp(path, &made, why)) return NO;
    journal(path, made);
    return YES;
}

// FL's open of a file the user chose (anchor project_open_ui): File > Open, the recent projects, the Browser's Open, a
// file dropped on FL, the Finder's open (application:openFile:). In it FL asks about unsaved changes, then reads the
// file; it returns True (a Pascal Boolean: the result's low byte) when it went on to open it. New projects and
// templates don't pass here.
typedef uint64_t (*OpenFileFn)(void *self, const void *path, uint64_t flags);
static OpenFileFn origOpenFile;
// A flag, not a count: an FL exception raised through the hook (FPC unwinds past C frames) leaves it set only until the
// next open.
static BOOL gOpening;

BOOL FLMProjectOpening(void) { return gOpening; }

static uint64_t openFileHook(void *self, const void *name, uint64_t flags) {
    NSString *path = FLMFpcString(name);
    if (!NSThread.isMainThread || [path.pathExtension caseInsensitiveCompare:@"flp"] != NSOrderedSame) return origOpenFile(self, name, flags);
    // FL's own projects (its demos, inside the app) and the backups themselves aren't copied or listed.
    NSString *app = [NSBundle.mainBundle.bundlePath.stringByStandardizingPath stringByAppendingString:@"/"];
    BOOL usersFile = ![path.stringByStandardizingPath hasPrefix:app] && !insideBackups(path);
    NSString *made;
    BOOL backedUp = usersFile && backUp(path, &made, NULL);  // before FL reads it; a failed copy never stops the open
    gOpening = YES;
    uint64_t opened = origOpenFile(self, name, flags);
    gOpening = NO;
    if (!(opened & 0xff)) return opened;  // FL didn't open it (the user kept the project they had)
    if (backedUp) journal(path, made);
    FLMLog(@"project opened in FL: %@", path);
    dispatch_async(dispatch_get_main_queue(), ^{
        [NSNotificationCenter.defaultCenter postNotificationName:FLMProjectOpened object:nil userInfo:@{@"path": path}];
    });
    return opened;
}

void FLMProjectStart(void) {
    FLMHooksOnEngineLoaded(^{ FLMInlineHookAnchor(@"project_open_ui", (void *)openFileHook, (void **)&origOpenFile); });
    // The app started FL with this project: backed up before FL reads it.
    const char *open = getenv("FLMODS_OPEN_PROJECT");
    if (open && *open) FLMProjectBackup(@(open), NULL);
    NSString *me = [NSString stringWithFormat:@"%d", getpid()];
    [NSDistributedNotificationCenter.defaultCenter addObserverForName:@"org.fruitymods.open-project" object:me queue:NSOperationQueue.mainQueue
                                                           usingBlock:^(NSNotification *n) {
                                                               NSString *path = n.userInfo[@"path"];
                                                               if (![path isKindOfClass:NSString.class] || !path.length) return;
                                                               FLMLog(@"project: the app asks to open %@", path);
                                                               FLMProjectBackup(path, NULL);
                                                               id<NSApplicationDelegate> delegate = NSApp.delegate;
                                                               if ([delegate respondsToSelector:@selector(application:openFile:)])
                                                                   [delegate application:NSApp openFile:path];
                                                           }];
}
