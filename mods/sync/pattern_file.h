// Sync patterns in the project file: after FL saved a project, one private event of the mod is appended to the file FL
// wrote (FL's own loader skips an id it doesn't know, so FL without the mod opens the file as FL's own); when a project
// opens, its events are read back into the flags. Patching the file FL wrote, rather than FL's save stream, keeps the
// mod's code out of FL's saver: a failure can only leave the flags unsaved. A file without the event is a project
// saved before sync patterns: the patterns Sync routed get the flag (FLMSyncLegacyPatterns), so nothing stops
// following its clips. Main thread only.
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// The mod's private event id: FL's own projects don't use it, and FL's loader skips it.
#define FLMSyncEventID 254

/// Pure: the whole event (id, varint length, "FLMO", u8 version 1, u16 count, u16 per pattern, little-endian).
NSData *FLMSyncRecordEncode(NSIndexSet *patterns);
/// Pure: the patterns of the event in a project file's bytes; nil when it has none or isn't an FL project.
NSIndexSet *_Nullable FLMSyncRecordFind(NSData *project);
/// Pure: the project with the event at the end of FLdt (one of the mod's already there replaced) and FLdt's length
/// set; nil unless the bytes are an FL project: "FLhd", length 6, format 0, "FLdt" at 14 whose length runs to the
/// file's end.
NSData *_Nullable FLMSyncProjectPatch(NSData *project, NSIndexSet *patterns);
/// The hooks on FL's file save (the flags appended; setting sync.save_pattern_sync) and FL's file open (the flags read
/// back), placed once FL's engine is loaded. Once, from FLMSyncMain.
void FLMPatternFileStart(void);
/// Dev: the patch written into a copy of a project, as the save hook writes it. nil when done, else why not.
NSString *_Nullable FLMPatternFilePatchDev(NSString *from, NSString *to, NSIndexSet *patterns);

NS_ASSUME_NONNULL_END
