// The ARA mod's chunk in the Fruity Wrapper's saved state (ara_state.h): TEffectWrapper's SaveRestoreState hooked in
// its method table, the chunk found or appended in FL's state stream, and a rolling backup of every new archive.
#import "paths.h"
#import "ara_state.h"
#import "ara_fl.h"
#import "log.h"

#import <dlfcn.h>
#import <mach-o/dyld.h>
#import <mach-o/loader.h>
#import <mach/mach.h>
#import <mach/mach_vm.h>

static const int32_t kChunkARAM = 0x4D415241;  // "ARAM": an id FL's wrapper doesn't know, so it skips the chunk
static void (*gOrigSaveRestore)(void *self, void *stream, int32_t mode);
static uint8_t *gHookedVMT;

void *FLMARAStateVMT(void) { return gHookedVMT; }
static NSData *(^gArchive)(void *, NSIndexSet **);
static void (^gRestore)(NSIndexSet *, NSData *);
static void (^gLoaded)(void);
static NSMutableDictionary<NSString *, NSData *> *gLastBackup;

// FL's state stream is a COM IStream (the wrapper wraps it in a TOleStream): Read, Write and Seek at slots 3, 4 and 5.
static int32_t streamRead(void *s, void *buf, uint32_t n, uint32_t *got) {
    return ((int32_t (*)(void *, void *, uint32_t, uint32_t *))(*(void ***)s)[3])(s, buf, n, got);
}
static int32_t streamWrite(void *s, const void *buf, uint32_t n, uint32_t *put) {
    return ((int32_t (*)(void *, const void *, uint32_t, uint32_t *))(*(void ***)s)[4])(s, buf, n, put);
}
static int32_t streamSeek(void *s, int64_t move, uint32_t origin, uint64_t *pos) {
    return ((int32_t (*)(void *, int64_t, uint32_t, uint64_t *))(*(void ***)s)[5])(s, move, origin, pos);
}

// The payload of the mod's chunk in a wrapper state (version 5…13, a list of {s32 id, s64 size, data}), or nil. The
// stream ends where it started.
static NSData *findChunk(void *stream) {
    uint64_t start = 0, pos = 0;
    if (streamSeek(stream, 0, 1, &start) != 0) return nil;
    NSMutableData *found = nil;
    int32_t version = 0;
    uint32_t got = 0;
    if (streamRead(stream, &version, 4, &got) == 0 && got == 4 && version >= 5 && version < 14) {
        for (int i = 0; i < 4096; i++) {
            uint8_t header[12];
            if (streamRead(stream, header, 12, &got) != 0 || got != 12) break;
            int32_t chunkID;
            int64_t size;
            memcpy(&chunkID, header, 4);
            memcpy(&size, header + 4, 8);
            if (size < 0 || size > ((int64_t)1 << 31)) break;
            if (chunkID == kChunkARAM) {
                found = [NSMutableData dataWithLength:(NSUInteger)size];
                if (streamRead(stream, found.mutableBytes, (uint32_t)size, &got) != 0 || got != size) found = nil;
                break;
            }
            if (streamSeek(stream, size, 1, &pos) != 0) break;
        }
    }
    streamSeek(stream, (int64_t)start, 0, &pos);
    return found;
}

static void appendChunk(void *stream, NSData *payload) {
    uint8_t header[12];
    int64_t size = (int64_t)payload.length;
    memcpy(header, &kChunkARAM, 4);
    memcpy(header + 4, &size, 8);
    uint32_t put = 0, put2 = 0;
    BOOL ok = streamWrite(stream, header, 12, &put) == 0 && put == 12 &&
              streamWrite(stream, payload.bytes, (uint32_t)payload.length, &put2) == 0 && put2 == payload.length;
    FLMLog(@"ara: chunk of %lu bytes appended to a wrapper's state: %@", (unsigned long)payload.length, ok ? @"ok" : @"write failed");
}

NSString *FLMARABackupDir(void) {
    return [FLMModDataDir(@"ara") stringByAppendingPathComponent:[@"backups" stringByAppendingPathComponent:FLMARAProjectName()]];
}

// A copy of every new archive of a slot's tracks, the newest 20 per project kept.
static void backup(NSIndexSet *tracks, NSData *archive) {
    NSMutableArray *list = [NSMutableArray array];
    [tracks enumerateIndexesUsingBlock:^(NSUInteger t, BOOL *stop) { [list addObject:@(t)]; }];
    NSString *which = list.count ? [list componentsJoinedByString:@"-"] : @"none";
    NSString *dir = FLMARABackupDir(), *key = [NSString stringWithFormat:@"%@#%@", dir, which];
    if (!archive.length || [gLastBackup[key] isEqual:archive]) return;
    if (!gLastBackup) gLastBackup = [NSMutableDictionary dictionary];
    gLastBackup[key] = archive;
    NSFileManager *fm = NSFileManager.defaultManager;
    [fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    NSDateFormatter *f = [NSDateFormatter new];
    f.dateFormat = @"yyyyMMdd-HHmmss-SSS";
    NSString *name = [NSString stringWithFormat:@"%@-tracks%@.aram", [f stringFromDate:NSDate.date], which];
    [archive writeToFile:[dir stringByAppendingPathComponent:name] atomically:YES];
    NSArray<NSString *> *files = [[fm contentsOfDirectoryAtPath:dir error:nil] sortedArrayUsingSelector:@selector(compare:)];
    for (NSUInteger k = 0; k + 20 < files.count; k++) [fm removeItemAtPath:[dir stringByAppendingPathComponent:files[k]] error:nil];
}

static NSData *chunkFor(void *wrapper) {
    NSIndexSet *tracks = nil;
    NSData *archive = gArchive(wrapper, &tracks);
    if (!archive) return nil;
    backup(tracks ?: [NSIndexSet indexSet], archive);
    return FLMARAChunkMake(tracks ?: [NSIndexSet indexSet], archive);
}

static BOOL restoreFrom(NSData *payload) {
    NSIndexSet *tracks = nil;
    NSData *archive = nil;
    if (!FLMARAChunkRead(payload, &tracks, &archive)) {
        FLMLog(@"ara: a saved ARA chunk of %lu bytes isn't one the mod knows: ignored", (unsigned long)payload.length);
        return NO;
    }
    gRestore(tracks, archive.length ? archive : nil);
    return YES;
}

// TFruityPlug.SaveRestoreState(Stream, Save): 0 loads (also a new insert: the plugin database's preset), -1 (or 1)
// saves; 2 saves the hosted plug-in's state only.
static void saveRestoreHook(void *self, void *stream, int32_t mode) {
    FLMLogDebug(@"ara: SaveRestoreState(%p, stream %p, mode %d)", self, stream, mode);
    NSData *payload = mode == 0 && stream ? findChunk(stream) : nil;
    BOOL restoring = payload && restoreFrom(payload);
    gOrigSaveRestore(self, stream, mode);
    if (restoring) gLoaded();
    if ((mode == 1 || mode == -1) && stream) {  // FL passes a LongBool: -1 when it saves a project
        NSData *chunk = chunkFor(self);
        if (chunk) appendChunk(stream, chunk);
    }
}

// The class VMT named `name` in an image: FPC's layout, (instance size, -instance size) and the PShortString class name
// at +24 inside the image.
static uint8_t *findVMT(const struct mach_header_64 *mh, intptr_t slide, const char *name) {
    uintptr_t low = UINTPTR_MAX, high = 0;
    const uint8_t *cmd = (const uint8_t *)(mh + 1);
    for (uint32_t i = 0; i < mh->ncmds; i++, cmd += ((const struct load_command *)cmd)->cmdsize) {
        const struct segment_command_64 *seg = (const struct segment_command_64 *)cmd;
        if (seg->cmd != LC_SEGMENT_64 || !seg->vmsize || !strcmp(seg->segname, "__PAGEZERO")) continue;
        low = MIN(low, (uintptr_t)(seg->vmaddr + slide));
        high = MAX(high, (uintptr_t)(seg->vmaddr + slide + seg->vmsize));
    }
    size_t length = strlen(name);
    cmd = (const uint8_t *)(mh + 1);
    for (uint32_t i = 0; i < mh->ncmds; i++, cmd += ((const struct load_command *)cmd)->cmdsize) {
        const struct segment_command_64 *seg = (const struct segment_command_64 *)cmd;
        if (seg->cmd != LC_SEGMENT_64 || strncmp(seg->segname, "__DATA", 6) != 0) continue;
        uint8_t *p = (uint8_t *)(seg->vmaddr + slide), *end = p + seg->filesize;
        for (; p + 64 <= end; p += 8) {
            int64_t size = *(int64_t *)p;
            if (size <= 0 || size > (1 << 24) || *(int64_t *)(p + 8) != -size) continue;
            uintptr_t text = *(uintptr_t *)(p + 24);
            if (text < low || text + 1 + length > high) continue;
            const uint8_t *s = (const uint8_t *)text;
            if (s[0] == length && !memcmp(s + 1, name, length)) return p;
        }
    }
    return NULL;
}

static void hookWrapperImage(const struct mach_header *header, intptr_t slide) {
    if (gOrigSaveRestore) return;
    Dl_info info;
    if (!dladdr(header, &info) || !info.dli_fname || !strstr(info.dli_fname, "/Effects/Fruity Wrapper/Fruity Wrapper_x64.dylib")) return;
    uint8_t *vmt = findVMT((const struct mach_header_64 *)header, slide, "TEffectWrapper");
    if (!vmt) {
        FLMLog(@"ara: TEffectWrapper not found in %s: ARA slots won't be saved", info.dli_fname);
        return;
    }
    void **slot = (void **)(vmt + 0xe0);  // FL plug-in SDK order: SaveRestoreState
    mach_vm_address_t address = (mach_vm_address_t)slot;
    mach_vm_size_t size = 0;
    vm_region_basic_info_data_64_t region;
    mach_msg_type_number_t count = VM_REGION_BASIC_INFO_COUNT_64;
    mach_port_t object = MACH_PORT_NULL;
    vm_prot_t protection = VM_PROT_READ | VM_PROT_WRITE;
    if (mach_vm_region(mach_task_self(), &address, &size, VM_REGION_BASIC_INFO_64, (vm_region_info_t)&region, &count, &object) == KERN_SUCCESS)
        protection = region.protection;
    mach_vm_address_t page = (mach_vm_address_t)slot & ~(mach_vm_address_t)(vm_page_size - 1);
    if (mach_vm_protect(mach_task_self(), page, vm_page_size, FALSE, VM_PROT_READ | VM_PROT_WRITE | VM_PROT_COPY) != KERN_SUCCESS) {
        FLMLog(@"ara: the wrapper's method table isn't writable: ARA slots won't be saved");
        return;
    }
    gHookedVMT = vmt;
    gOrigSaveRestore = *slot;
    *slot = (void *)saveRestoreHook;
    mach_vm_protect(mach_task_self(), page, vm_page_size, FALSE, protection);
    FLMLog(@"ara: the wrapper's SaveRestoreState hooked (VMT %p)", vmt);
}

void FLMARAStateStart(NSData *(^archive)(void *, NSIndexSet **), void (^restore)(NSIndexSet *, NSData *), void (^loaded)(void)) {
    gArchive = archive;
    gRestore = restore;
    gLoaded = loaded;
    _dyld_register_func_for_add_image(hookWrapperImage);  // also runs for the images loaded already
}
