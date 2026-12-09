// The settings file with its watcher and lock, and the mods window's rows (settings.h).
#import "settings.h"
#import "commands.h"
#import "log.h"
#import "paths.h"
#include <sys/file.h>

NSString *const FLMSettingsChanged = @"FLMSettingsChanged";

static NSMutableDictionary *gDefaults;          // from the schemas: key -> default; a "name/entry" key fills a dictionary
static NSMutableArray<NSDictionary *> *gRows;   // the mods window's rows, in registration order
static FLMSettings *gShared;

// A hand-edited file must not hand the window a number where it expects text.
static BOOL sameKind(id a, id b) {
    for (Class c in @[NSString.class, NSNumber.class, NSDictionary.class])
        if ([a isKindOfClass:c]) return [b isKindOfClass:c];
    return NO;
}

// Every default, overlaid by the file's values of the same kind; a dictionary entry by entry (a command the file's
// shortcuts don't list keeps its default shortcut). Keys nobody declares are kept as they are.
static NSMutableDictionary *merged(NSDictionary *file, BOOL log) {
    NSMutableDictionary *all = [NSMutableDictionary dictionaryWithDictionary:gDefaults ?: @{}];
    for (NSString *key in file) {
        id fallback = all[key], value = file[key];
        if (fallback && !sameKind(fallback, value)) {
            if (log) FLMLog(@"settings.json: %@ has the wrong type, using the default", key);
            continue;
        }
        if ([fallback isKindOfClass:NSDictionary.class]) {
            NSMutableDictionary *entries = [fallback mutableCopy];
            for (NSString *k in value)
                if (!entries[k] || sameKind(entries[k], value[k])) entries[k] = value[k];
            value = entries;
        }
        all[key] = value;
    }
    return all;
}

typedef NS_ENUM(int, FLMFileState) { FLMFileMissing, FLMFileBad, FLMFileRead };

static NSDictionary *readFile(NSString *path, FLMFileState *state) {
    NSData *data = [NSData dataWithContentsOfFile:path];
    id file = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    *state = !data ? FLMFileMissing : [file isKindOfClass:NSDictionary.class] ? FLMFileRead : FLMFileBad;
    return *state == FLMFileRead ? file : @{};
}

@implementation FLMSettings {
    NSString *_path;
    NSDictionary *_file;   // settings.json as last read or written
    NSDictionary *_all;
    dispatch_source_t _watch;
}

+ (instancetype)shared {
    static dispatch_once_t once;
    dispatch_once(&once, ^{ gShared = [FLMSettings new]; });
    return gShared;
}

- (instancetype)init {
    if (!(self = [super init])) return nil;
    NSString *dir = FLMSupportDir();
    [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    _path = [dir stringByAppendingPathComponent:@"settings.json"];
    FLMFileState state;
    _file = readFile(_path, &state);
    if (state == FLMFileBad) {
        NSString *bad = [_path stringByAppendingString:@".bad"];
        [NSFileManager.defaultManager removeItemAtPath:bad error:nil];
        [NSFileManager.defaultManager moveItemAtPath:_path toPath:bad error:nil];
        FLMLog(@"settings.json is not a JSON object: moved to settings.json.bad, using the defaults");
    }
    _all = merged(_file, YES);  // nothing written: a default stays the platform's own until the setting is changed
    FLMLogSetDebug([_all[@"log_level"] isEqual:@"debug"]);
    // Another program (the manager app) writing settings.json: read again, changed keys posted. Atomic writes rename
    // into the folder, which is what a vnode source on it sees.
    int fd = open(dir.fileSystemRepresentation, O_EVTONLY);
    if (fd >= 0) {
        _watch = dispatch_source_create(DISPATCH_SOURCE_TYPE_VNODE, (uintptr_t)fd, DISPATCH_VNODE_WRITE, dispatch_get_main_queue());
        __weak FLMSettings *weak = self;
        dispatch_source_set_event_handler(_watch, ^{ [weak reload]; });
        dispatch_source_set_cancel_handler(_watch, ^{ close(fd); });
        dispatch_resume(_watch);
    }
    return self;
}

- (NSDictionary *)all {
    return _all;
}

// The values again from _file and the schemas; FLMSettingsChanged for every key whose value changed.
- (void)recompute:(BOOL)post {
    NSDictionary *before = _all;
    _all = [merged(_file, NO) copy];
    NSMutableSet<NSString *> *keys = [NSMutableSet setWithArray:before.allKeys];
    [keys addObjectsFromArray:_all.allKeys];
    for (NSString *key in [keys.allObjects sortedArrayUsingSelector:@selector(compare:)]) {
        if ([before[key] isEqual:_all[key]]) continue;
        if ([key isEqual:@"log_level"]) FLMLogSetDebug([_all[key] isEqual:@"debug"]);
        if (post) [NSNotificationCenter.defaultCenter postNotificationName:FLMSettingsChanged object:key];
    }
}

- (void)reload {
    FLMFileState state;
    NSDictionary *file = readFile(_path, &state);
    if (state != FLMFileRead) return;  // being replaced, or not ours to fix while FL runs: the last good values stay
    _file = file;
    [self recompute:YES];
}

// Read-merge-write under an exclusive lock on settings.json.lock, so FL and another program never lose each other's
// keys; the file is replaced atomically.
- (void)update:(void (^)(NSMutableDictionary *file))change {
    NSString *lock = [_path stringByAppendingString:@".lock"];
    int fd = open(lock.fileSystemRepresentation, O_CREAT | O_RDWR, 0644);
    if (fd >= 0) flock(fd, LOCK_EX);
    FLMFileState state;
    NSMutableDictionary *file = [readFile(_path, &state) mutableCopy];
    if (state != FLMFileRead) file = [_file mutableCopy];  // gone or bad while FL runs: the keys FL last saw, not one alone
    change(file);
    NSError *error;
    NSData *data = [NSJSONSerialization dataWithJSONObject:file
                                                   options:NSJSONWritingPrettyPrinted | NSJSONWritingSortedKeys | NSJSONWritingWithoutEscapingSlashes
                                                     error:&error];
    if (![data writeToFile:_path options:NSDataWritingAtomic error:&error]) FLMLog(@"settings not saved: %@", error.localizedDescription);
    _file = file;  // in effect while FL runs even when the disk refused it
    if (fd >= 0) {
        flock(fd, LOCK_UN);
        close(fd);
    }
}

- (void)updateSetting:(NSString *)key with:(id _Nullable (^)(id _Nullable current))change {
    [self update:^(NSMutableDictionary *file) { file[key] = change(file[key]); }];
    [self recompute:YES];
}

- (void)setSetting:(id)value forKey:(NSString *)key {
    if (!value || ![NSJSONSerialization isValidJSONObject:@{key: value}]) {
        FLMLog(@"setting %@ not changed: the value is not JSON", key);
        return;
    }
    if ([_all[key] isEqual:value]) return;
    [self update:^(NSMutableDictionary *file) { file[key] = value; }];
    [self recompute:YES];
}

@end

void FLMSettingRegister(NSString *group, NSString *key, NSString *label, id kind, id defaultValue, NSString *help) {
    if (!group.length || !label || !kind) return;
    if (!gRows) gRows = [NSMutableArray array];
    NSMutableDictionary *row = [@{@"group": group, @"key": key ?: @"", @"label": label, @"kind": kind, @"help": help ?: @""} mutableCopy];
    row[@"default"] = defaultValue;
    [gRows addObject:row];
}

void FLMSettingRowsRemove(NSString *group) {
    [gRows filterUsingPredicate:[NSPredicate predicateWithFormat:@"group != %@", group]];
}

NSArray<NSDictionary *> *FLMSettingRows(NSString *group) {
    return [gRows ?: @[] filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"group == %@", group]];
}

static void setDefault(NSString *key, id value) {
    NSArray<NSString *> *path = [key componentsSeparatedByString:@"/"];
    if (path.count == 1) {
        gDefaults[key] = value;
        return;
    }
    NSMutableDictionary *entries = [gDefaults[path[0]] isKindOfClass:NSDictionary.class] ? [gDefaults[path[0]] mutableCopy] : [NSMutableDictionary dictionary];
    entries[path[1]] = value;
    gDefaults[path[0]] = entries;
}

void FLMSettingsAddSchema(NSString *group, NSArray<NSDictionary *> *rows) {
    if (!gDefaults) gDefaults = [NSMutableDictionary dictionary];
    for (NSDictionary *row in rows) {
        if (![row isKindOfClass:NSDictionary.class]) continue;
        NSString *type = row[@"type"], *command = row[@"command"];
        NSString *key = [type isEqual:@"shortcut"] ? [@"shortcuts/" stringByAppendingString:command ?: @""] : row[@"key"];
        if (key.length && row[@"default"] && ![@[@"section", @"action"] containsObject:type]) setDefault(key, row[@"default"]);
        if ([type isEqual:@"hidden"]) continue;
        id kind = [type isEqual:@"choice"] ? row[@"options"] : [type isEqual:@"shortcut"] ? @"text" : [type isEqual:@"action"] ? @"button" : type;
        id shown = row[@"default"];
        if ([type isEqual:@"action"]) shown = @{@"title": row[@"title"] ?: @"Run", @"run": ^{ FLMCommandRun(command, 0); }};
        FLMSettingRegister(group, [type isEqual:@"section"] ? nil : key, row[@"label"] ?: @"", kind ?: @"text", shown, row[@"help"]);
    }
    [gShared recompute:NO];  // a mod's defaults are its settings' values from now on (nothing changed: nothing posted)
}
