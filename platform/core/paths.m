// Fruity Mods' folders (paths.h): the environment's when set, else the real ones, and those only inside FL.
#import "paths.h"
#include <dlfcn.h>

static NSString *envDir(const char *name, NSString *fallback) {
    const char *dir = getenv(name);
    if (dir && *dir) return @(dir);
    NSString *real = [NSHomeDirectory() stringByAppendingPathComponent:fallback];
    if (![NSBundle.mainBundle.executablePath hasSuffix:@".app/Contents/MacOS/OsxFL"]) {
        fprintf(stderr, "fruitymods: %s is unset outside FL: refusing the real folder %s\n", name, real.fileSystemRepresentation);
        exit(70);
    }
    return real;
}

NSString *FLMSupportDir(void) { return envDir("FLMODS_SUPPORT_DIR", @"Library/Application Support/Fruity Mods"); }

NSString *FLMLogDir(void) { return envDir("FLMODS_LOG_DIR", @"Library/Logs/Fruity Mods"); }

NSString *FLMPlatformDir(void) {
    Dl_info info;
    if (!dladdr((const void *)FLMPlatformDir, &info) || !info.dli_fname) return FLMSupportDir();
    return [@(info.dli_fname) stringByDeletingLastPathComponent];
}

NSString *FLMModDataDir(NSString *modId) {
    NSString *dir = [[FLMSupportDir() stringByAppendingPathComponent:@"data"] stringByAppendingPathComponent:modId];
    [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    return dir;
}
