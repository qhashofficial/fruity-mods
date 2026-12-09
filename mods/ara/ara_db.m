// FL's plugin database read for ARA plug-ins (ara_db.h): the entries' .nfo files, the VST3 bundles' moduleinfo.json,
// the system's tags of Audio Unit components, and which formats of a name are known as ARA.
#import "ara_db.h"
#import "log.h"
#import "settings.h"

#import <AVFAudio/AVFAudio.h>

// FL's plugin database (the user's own, under the FL home): name → module path of every VST3 effect entry.
NSDictionary<NSString *, NSString *> *FLMARADatabaseModules(void) {
    NSString *db = [NSHomeDirectory() stringByAppendingPathComponent:@"Documents/Image-Line/FL Studio/Presets/Plugin database/Installed/Effects/VST3"];
    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    for (NSString *file in [NSFileManager.defaultManager contentsOfDirectoryAtPath:db error:nil]) {
        if (![file.pathExtension isEqual:@"nfo"]) continue;
        NSString *text = [NSString stringWithContentsOfFile:[db stringByAppendingPathComponent:file] encoding:NSUTF8StringEncoding error:nil];
        NSString *name = nil, *path = nil;
        for (NSString *line in [text componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]) {
            if ([line hasPrefix:@"ps_name="]) name = [line substringFromIndex:8];
            if ([line hasPrefix:@"ps_file_filename_0="]) path = [line substringFromIndex:19];
        }
        if (name.length && path.length) out[name] = path.stringByStandardizingPath;
    }
    return out;
}

static NSString *databaseFolder(NSString *format) {
    return [NSHomeDirectory() stringByAppendingFormat:@"/Documents/Image-Line/FL Studio/Presets/Plugin database/Installed/Effects/%@", format];
}

// The component description in an AudioUnit entry's ps_file_guid_0, "{MMMMMMMM-TTTT-tttt-SSSS-SSSS00000000}": the
// manufacturer, then the type's two halves and the subtype's four bytes as FL stores them (little-endian); else NO.
static BOOL auDescription(NSString *guid, AudioComponentDescription *out) {
    NSString *hex = [[guid stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"{}"]]
        stringByReplacingOccurrencesOfString:@"-" withString:@""];
    unsigned long long a = 0, b = 0, c = 0, d = 0;
    if (hex.length != 32 || ![[NSScanner scannerWithString:[hex substringWithRange:NSMakeRange(0, 8)]] scanHexLongLong:&a] ||
        ![[NSScanner scannerWithString:[hex substringWithRange:NSMakeRange(8, 4)]] scanHexLongLong:&b] ||
        ![[NSScanner scannerWithString:[hex substringWithRange:NSMakeRange(12, 4)]] scanHexLongLong:&c] ||
        ![[NSScanner scannerWithString:[hex substringWithRange:NSMakeRange(16, 8)]] scanHexLongLong:&d])
        return NO;
    *out = (AudioComponentDescription){.componentType = (OSType)(c << 16 | b), .componentSubType = CFSwapInt32((uint32_t)d),
                                       .componentManufacturer = (OSType)a};
    return YES;
}

// FL's database names of ARA Audio Units: AudioUnit entries whose component the system tags "ARA" (ARAAudioUnit.h: the
// way to find them without opening them) and that are v2 units (ARA2 reaches no v3 unit through FL's AU host).
static NSArray<NSString *> *auPlugins(void) {
    NSString *folder = databaseFolder(@"AudioUnit");
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    for (NSString *file in [NSFileManager.defaultManager contentsOfDirectoryAtPath:folder error:nil]) {
        if (![file.pathExtension isEqual:@"nfo"]) continue;
        NSString *text = [NSString stringWithContentsOfFile:[folder stringByAppendingPathComponent:file] encoding:NSUTF8StringEncoding error:nil];
        NSString *name = nil, *guid = nil;
        for (NSString *line in [text componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]) {
            if ([line hasPrefix:@"ps_name="]) name = [line substringFromIndex:8];
            if ([line hasPrefix:@"ps_file_guid_0="]) guid = [line substringFromIndex:15];
        }
        AudioComponentDescription description;
        if (!name.length || !auDescription(guid, &description)) continue;
        for (AVAudioUnitComponent *c in [AVAudioUnitComponentManager.sharedAudioUnitComponentManager componentsMatchingDescription:description])
            if ([c.allTagNames containsObject:@"ARA"] && !(c.audioComponentDescription.componentFlags & kAudioComponentFlag_IsV3AudioUnit)) {
                [names addObject:name];
                break;
            }
    }
    return names;
}

// The ARA-capable plug-ins, by FL's database names, without loading anything: a module FL loaded whose factory exposed
// ARA's main factory class (remembered in `cacheFile`), or a bundle whose moduleinfo.json lists that class. A binary
// isn't searched for strings: shell plug-ins (one binary for many plug-ins) would all match.
NSArray<NSString *> *FLMARADatabasePlugins(NSString *cacheFile) {
    NSMutableSet *known = [NSMutableSet setWithArray:[NSArray arrayWithContentsOfFile:cacheFile] ?: @[]];
    NSDictionary<NSString *, NSString *> *modules = FLMARADatabaseModules();
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    for (NSString *name in [modules.allKeys sortedArrayUsingSelector:@selector(caseInsensitiveCompare:)]) {
        NSString *module = modules[name];
        BOOL ara = [known containsObject:module];
        if (!ara) {
            NSData *json = [NSData dataWithContentsOfFile:[module stringByAppendingPathComponent:@"Contents/Resources/moduleinfo.json"]];
            NSDictionary *info = json ? [NSJSONSerialization JSONObjectWithData:json options:NSJSONReadingAllowFragments error:nil] : nil;
            for (NSDictionary *c in [info isKindOfClass:NSDictionary.class] ? info[@"Classes"] : nil)
                ara |= [c isKindOfClass:NSDictionary.class] && [c[@"Category"] isEqual:@"ARA Main Factory Class"];
        }
        if (ara) [names addObject:name];
    }
    FLMARADatabaseMarkARA(names, FLMARAFormatVST3);
    NSArray<NSString *> *au = auPlugins();
    FLMARADatabaseMarkARA(au, FLMARAFormatAU);
    for (NSString *name in au)
        if (![names containsObject:name]) [names addObject:name];
    FLMLog(@"ara: %lu plugin database entries checked, %lu ARA modules known from FL's loads", (unsigned long)modules.count,
           (unsigned long)known.count);
    return names;
}

void FLMARARememberModule(NSString *module, NSString *cacheFile) {
    NSMutableSet *known = [NSMutableSet setWithArray:[NSArray arrayWithContentsOfFile:cacheFile] ?: @[]];
    if ([known containsObject:module]) return;
    [known addObject:module];
    [NSFileManager.defaultManager createDirectoryAtPath:cacheFile.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
    [known.allObjects writeToFile:cacheFile atomically:YES];
}


NSString *FLMARADatabaseFile(NSString *name, FLMARAFormat format) {
    NSString *file = [[databaseFolder(format == FLMARAFormatAU ? @"AudioUnit" : @"VST3") stringByAppendingPathComponent:name]
        stringByAppendingPathExtension:@"fst"];
    return name.length && ![name containsString:@"/"] && [NSFileManager.defaultManager fileExistsAtPath:file] ? file : nil;
}

// Which formats of a database name are ARA plug-ins (bit 1 << format), from the scan and from FL's loads. Any thread.
static NSMutableDictionary<NSString *, NSNumber *> *gARAFormats;
static NSObject *formatsLock(void) {
    static NSObject *lock;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ lock = [NSObject new]; });
    return lock;
}

void FLMARADatabaseMarkARA(NSArray<NSString *> *names, FLMARAFormat format) {
    @synchronized(formatsLock()) {
        if (!gARAFormats) gARAFormats = [NSMutableDictionary dictionary];
        for (NSString *name in names) gARAFormats[name] = @(gARAFormats[name].intValue | 1 << format);
    }
}

NSString *FLMARAPreferredFile(NSString *name) {
    FLMARAFormat preferred = [FLMSettings.shared.all[@"ara.format"] isEqual:@"au"] ? FLMARAFormatAU : FLMARAFormatVST3;
    FLMARAFormat other = preferred == FLMARAFormatAU ? FLMARAFormatVST3 : FLMARAFormatAU;
    int ara = 0;
    @synchronized(formatsLock()) {
        ara = gARAFormats[name].intValue;
    }
    if (ara && !(ara & 1 << preferred)) preferred = other, other = preferred == FLMARAFormatAU ? FLMARAFormatVST3 : FLMARAFormatAU;  // only the other is ARA
    return FLMARADatabaseFile(name, preferred) ?: ara & 1 << other || !ara ? FLMARADatabaseFile(name, other) : nil;
}
