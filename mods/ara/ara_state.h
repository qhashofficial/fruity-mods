// The ARA mod's saved state: an "ARAM" chunk in the Fruity Wrapper's own state (FL skips chunk ids it doesn't know, so
// a plain FL opens the project as usual), plus a rolling backup of every new archive under the support dir.
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Hooks the wrapper's SaveRestoreState when its image loads (now, if it is loaded). `archive(wrapper, &tracks)` gives
/// what to keep for a wrapper FL saves (nil: no chunk); `restore(tracks, archive)` runs before FL loads a wrapper
/// state that has a chunk, `loaded()` after FL loaded it.
void FLMARAStateStart(NSData *_Nullable (^archive)(void *wrapper, NSIndexSet *_Nullable *_Nonnull tracks),
                      void (^restore)(NSIndexSet *tracks, NSData *_Nullable archive), void (^loaded)(void));
/// The folder of the current project's backups, under the mod's data folder.
NSString *FLMARABackupDir(void);
/// The TEffectWrapper method table hooked (dev); NULL before the hook.
void *_Nullable FLMARAStateVMT(void);

/// The chunk's payload, version 2: s32 2, s32 count, s32 tracks[count] (the Playlist tracks the plug-in played), then
/// the plug-in's archive.
static inline NSData *FLMARAChunkMake(NSIndexSet *tracks, NSData *archive) {
    int32_t head[2] = {2, (int32_t)tracks.count};
    NSMutableData *chunk = [NSMutableData dataWithBytes:head length:sizeof head];
    [tracks enumerateIndexesUsingBlock:^(NSUInteger t, BOOL *stop) {
        int32_t v = (int32_t)t;
        [chunk appendBytes:&v length:sizeof v];
    }];
    [chunk appendData:archive];
    return chunk;
}

/// Reads a chunk's payload: version 2, or version 1 (s32 1, s32 track, archive). NO for anything else; `archive` is
/// nil when the payload holds none.
static inline BOOL FLMARAChunkRead(NSData *payload, NSIndexSet *_Nullable *_Nonnull tracks, NSData *_Nullable *_Nonnull archive) {
    NSUInteger words = payload.length / 4;
    int32_t (^word)(NSUInteger) = ^int32_t(NSUInteger k) {
        int32_t v;
        memcpy(&v, (const uint8_t *)payload.bytes + 4 * k, 4);
        return v;
    };
    if (words < 2 || (word(0) != 1 && word(0) != 2)) return NO;
    BOOL v1 = word(0) == 1;
    NSUInteger first = v1 ? 1 : 2, count = v1 ? 1 : (NSUInteger)MAX(word(1), 0);
    if (word(1) < 0 || count > 500 || first + count > words) return NO;
    NSMutableIndexSet *set = [NSMutableIndexSet indexSet];
    for (NSUInteger k = first; k < first + count; k++)
        if (word(k) >= 1 && word(k) <= 500) [set addIndex:(NSUInteger)word(k)];
    if (v1 && !set.count) return NO;
    NSUInteger at = 4 * (first + count);
    *tracks = set;
    *archive = payload.length > at ? [payload subdataWithRange:NSMakeRange(at, payload.length - at)] : nil;
    return YES;
}

NS_ASSUME_NONNULL_END
