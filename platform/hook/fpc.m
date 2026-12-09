// Free Pascal UnicodeStrings made for FL and read from it (fpc.h).
#import "fpc.h"

const void *FLMFpcConstString(NSString *text) {
    static NSMutableDictionary<NSString *, NSValue *> *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ cache = [NSMutableDictionary dictionary]; });
    @synchronized (cache) {
        NSValue *hit = cache[text];
        if (hit) return hit.pointerValue;
        NSUInteger n = text.length;
        uint8_t *mem = calloc(1, 24 + 2 * (n + 1));
        *(uint16_t *)mem = 1200;          // code page: UTF-16
        *(uint16_t *)(mem + 2) = 2;       // element size
        *(int64_t *)(mem + 8) = -1;       // refcount: constant
        *(int64_t *)(mem + 16) = (int64_t)n;  // length in UTF-16 units; the characters follow at +24
        [text getCharacters:(unichar *)(mem + 24) range:NSMakeRange(0, n)];
        const void *data = mem + 24;
        cache[text] = [NSValue valueWithPointer:data];
        return data;
    }
}

NSString *FLMFpcString(const void *s) {
    if (!s) return @"";  // FPC's empty string is NULL
    int64_t len = *(const int64_t *)((const uint8_t *)s - 8);  // the length field, just before the characters
    return len > 0 && len < 4096 ? [NSString stringWithCharacters:s length:(NSUInteger)len] : @"";
}
