// FLMLog and FLMLogDebug (log.h): one append per line under a lock, the file set aside past 2 MB.
#import "log.h"
#import "paths.h"
#include <stdatomic.h>
#include <sys/stat.h>
#include <sys/time.h>

static atomic_bool gDebug;

static void writeLine(NSString *msg) {
    static NSString *path, *older;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSString *dir = FLMLogDir();
        [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
        path = [dir stringByAppendingPathComponent:@"fruitymods.log"];
        older = [path stringByAppendingString:@".1"];
    });
    struct timeval now;
    struct tm local;
    char stamp[24];
    gettimeofday(&now, NULL);
    strftime(stamp, sizeof stamp, "%Y-%m-%d %H:%M:%S", localtime_r(&now.tv_sec, &local));
    @synchronized (path) {
        FILE *f = fopen(path.fileSystemRepresentation, "a");
        if (!f) return;
        fprintf(f, "%s.%03d %s\n", stamp, (int)(now.tv_usec / 1000), msg.UTF8String);
        struct stat st;
        BOOL full = fstat(fileno(f), &st) == 0 && st.st_size > 2 * 1024 * 1024;
        fclose(f);
        if (full) rename(path.fileSystemRepresentation, older.fileSystemRepresentation);  // replaces the older fruitymods.log.1
    }
}

void FLMLog(NSString *fmt, ...) {
    va_list args;
    va_start(args, fmt);
    NSString *msg = [[NSString alloc] initWithFormat:fmt arguments:args];
    va_end(args);
    writeLine(msg);
}

void FLMLogDebug(NSString *fmt, ...) {
    static BOOL dev;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        const char *v = getenv("FLMODS_DEV");
        dev = v && strcmp(v, "1") == 0;
    });
    if (!dev && !atomic_load(&gDebug)) return;
    va_list args;
    va_start(args, fmt);
    NSString *msg = [[NSString alloc] initWithFormat:fmt arguments:args];
    va_end(args);
    writeLine(msg);
}

void FLMLogSetDebug(BOOL on) { atomic_store(&gDebug, on); }
