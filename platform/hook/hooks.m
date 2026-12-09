// The hook engine (hooks.h): the RTTI map, method-table patches, FL's form captures and MacVcl's view lookups.
#import "paths.h"
#import "hooks.h"
#import "anchors.h"
#import "log.h"
#import "runstate.h"

#import <CommonCrypto/CommonDigest.h>
#import <dlfcn.h>
#import <mach-o/dyld.h>
#import <mach/mach.h>
#import <objc/runtime.h>
#import <Cocoa/Cocoa.h>

static NSString *const kEngineName = @"FLEngine_x64.dylib";

@interface FLMMapRow : NSObject
@property NSString *cls, *method;
@property uint64_t code, entry;
@end
@implementation FLMMapRow
@end

@interface FLMHook : NSObject
@property NSString *method;
@property NSString *_Nullable cls;
@property void *replacement;
@property void *_Nullable *_Nullable original;
@property BOOL installed;
@end
@implementation FLMHook
@end

static NSMutableArray<FLMHook *> *gHooks;
static NSArray<FLMMapRow *> *gRows;   // nil until the map matched
static const uint8_t *gBase;
static NSString *gProblem = @"FLEngine not loaded yet";
static NSMutableArray<NSArray *> *gEngineLoaded;  // @[mod id, block]: "" for the platform's own
static NSString *gOwner;

// ---- map ----

static NSString *flBuild(void) {
    return [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleVersion"] ?: @"unknown";
}

static NSString *mapDirectory(void) {
    NSString *dir = NSProcessInfo.processInfo.environment[@"FLMODS_MAP_DIR"];
    if (dir.length) return dir;
    return [FLMPlatformDir() stringByAppendingPathComponent:@"maps"];
}

static NSString *sha256OfFile(NSString *path) {
    NSData *data = [NSData dataWithContentsOfFile:path options:NSDataReadingMappedIfSafe error:nil];
    if (!data) return nil;
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data.bytes, (CC_LONG)data.length, digest);
    NSMutableString *hex = [NSMutableString stringWithCapacity:64];
    for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) [hex appendFormat:@"%02x", digest[i]];
    return hex;
}

// Loads the map for the running build; sets gProblem and returns nil when it doesn't match.
static NSArray<FLMMapRow *> *loadMap(NSString *engineSha) {
    NSString *build = flBuild();
    NSString *path = [mapDirectory() stringByAppendingPathComponent:[build stringByAppendingString:@".tsv"]];
    NSString *text = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil];
    if (!text) {
        gProblem = [NSString stringWithFormat:@"Hooks disabled: no map for FL %@", build];
        return nil;
    }
    NSArray<NSString *> *lines = [text componentsSeparatedByString:@"\n"];
    NSString *expected = [NSString stringWithFormat:@"# build=%@ sha256=%@", build, engineSha];
    if (![lines.firstObject isEqualToString:expected]) {
        gProblem = [NSString stringWithFormat:@"Hooks disabled: map does not match the FL %@ engine on disk", build];
        return nil;
    }
    NSMutableArray *rows = [NSMutableArray array];
    for (NSString *line in lines) {
        if (line.length == 0 || [line hasPrefix:@"#"]) continue;
        NSArray<NSString *> *c = [line componentsSeparatedByString:@"\t"];
        if (c.count != 4) continue;
        FLMMapRow *r = [FLMMapRow new];
        r.cls = c[0];
        r.method = c[1];
        r.code = strtoull(c[2].UTF8String, NULL, 16);
        r.entry = strtoull(c[3].UTF8String, NULL, 16);
        [rows addObject:r];
    }
    return rows;
}

static FLMMapRow *findRow(NSString *method, NSString *cls) {
    FLMMapRow *found = nil;
    for (FLMMapRow *r in gRows) {
        if (![r.method isEqualToString:method] || (cls && ![r.cls isEqualToString:cls])) continue;
        if (found) return nil;  // ambiguous without a class
        found = r;
    }
    return found;
}

// ---- patching ----

static BOOL writeProtected(uint8_t *address, const void *bytes, size_t length) {
    vm_size_t page = vm_page_size;
    vm_address_t start = (vm_address_t)address & ~(page - 1);
    vm_size_t size = (((vm_address_t)address + length + page - 1) & ~(page - 1)) - start;
    if (vm_protect(mach_task_self(), start, size, FALSE, VM_PROT_READ | VM_PROT_WRITE) != KERN_SUCCESS)
        return NO;
    memcpy(address, bytes, length);
    vm_protect(mach_task_self(), start, size, FALSE, VM_PROT_READ);
    return YES;
}

static void install(FLMHook *hook) {
    if (hook.installed || !gRows) return;
    FLMMapRow *row = findRow(hook.method, hook.cls);
    NSString *label = [NSString stringWithFormat:@"%@.%@", hook.cls ?: @"?", hook.method];
    if (!row) {
        FLMLog(@"hook %@ refused: not in the map or ambiguous", label);
        return;
    }
    // An FPC method-table record: a pointer to the method's name (a ShortString: a length byte, then the characters),
    // then at +8 the code pointer.
    uint8_t *record = (uint8_t *)gBase + row.entry;
    const uint8_t *name;
    void *code;
    memcpy(&name, record, sizeof name);
    memcpy(&code, record + 8, sizeof code);
    NSUInteger len = [hook.method lengthOfBytesUsingEncoding:NSASCIIStringEncoding];
    if (!name || name[0] != len || memcmp(name + 1, hook.method.UTF8String, len) != 0 ||
        code != (void *)(gBase + row.code)) {
        FLMLog(@"hook %@ refused: method record does not match the map", label);
        return;
    }
    if (hook.original) *hook.original = code;
    void *replacement = hook.replacement;
    if (!writeProtected(record + 8, &replacement, sizeof replacement)) {
        FLMLog(@"hook %@ refused: could not write the method table", label);
        return;
    }
    hook.installed = YES;
    FLMLog(@"hook %@.%@ installed", row.cls, row.method);
}

static void imageAdded(const struct mach_header *mh, intptr_t slide) {
    (void)slide;
    Dl_info info;
    if (gBase || !dladdr(mh, &info) || !info.dli_fname) return;
    NSString *path = @(info.dli_fname);
    if (![path.lastPathComponent isEqualToString:kEngineName]) return;
    gBase = (const uint8_t *)mh;
    NSString *sha = sha256OfFile(path);
    FLMAnchorsLoad(gBase, path, sha);
    gRows = loadMap(sha);
    if (gRows) gProblem = nil;  // before the blocks: they record it
    BOOL owned = NO;
    for (NSArray *entry in [gEngineLoaded copy]) {  // a block may register another: it runs at once, the engine is in
        NSString *owner = entry[0];
        if (owner.length) FLMRunStatePhase([@"loading:" stringByAppendingString:owner]), owned = YES;
        ((dispatch_block_t)entry[1])();
    }
    if (owned) FLMRunStatePhase(@"running");
    if (!gRows) {
        FLMLog(@"%@", gProblem);
        return;
    }
    FLMLog(@"RTTI map loaded for FL %@: %lu methods", flBuild(), (unsigned long)gRows.count);
    for (FLMHook *h in gHooks) install(h);
}

// ---- public API ----

BOOL FLMHookMethod(NSString *method, NSString *cls, void *replacement, void **original) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{ if (!gHooks) gHooks = [NSMutableArray array]; });  // a hook asked for before FLMHooksStart is kept
    @synchronized (gHooks) {
        for (FLMHook *other in gHooks)
            if ([other.method isEqual:method] && (other.cls == cls || [other.cls isEqual:cls])) {
                FLMLog(@"hook %@.%@ refused: already hooked", cls, method);
                return NO;
            }
    }
    FLMHook *h = [FLMHook new];
    h.method = method;
    h.cls = cls;
    h.replacement = replacement;
    h.original = original;
    @synchronized (gHooks) { [gHooks addObject:h]; }
    if (gRows) install(h);
    return YES;
}

BOOL FLMHooksReady(void) { return gRows != nil; }
NSString *FLMHooksProblem(void) { return gProblem; }
const void *FLMEngineBase(void) { return gBase; }

void *FLMResolve(NSString *method, NSString *cls) {
    FLMMapRow *r = gRows ? findRow(method, cls) : nil;
    return r ? (void *)(gBase + r.code) : NULL;
}

// ---- form capture ----

static void *gMainForm, *gFXForm;
static FLMEventHandler origMainFormCreate, origFXFormCreate, origMainFormDestroy;
NSString *const FLMFLQuits = @"FLMFLQuits";
static BOOL gQuitting;

BOOL FLMQuitting(void) { return gQuitting; }

void FLMQuit(void) {
    if (gQuitting) return;
    gQuitting = YES;
    [NSNotificationCenter.defaultCenter postNotificationName:FLMFLQuits object:nil];
}

static void mainFormDestroy(void *self, void *sender) {
    FLMLog(@"FormDestroy TFruityLoopsMainForm: FL quits");
    FLMQuit();
    gMainForm = gFXForm = NULL;
    origMainFormDestroy(self, sender);
}

static void mainFormCreate(void *self, void *sender) {
    gMainForm = self;
    FLMLog(@"FormCreate TFruityLoopsMainForm self=%p", self);
    origMainFormCreate(self, sender);
}

static void fxFormCreate(void *self, void *sender) {
    gFXForm = self;
    FLMLog(@"FormCreate TFXForm self=%p", self);
    origFXFormCreate(self, sender);
}

void *FLMFormInstance(NSString *cls) {
    if ([cls isEqualToString:@"TFruityLoopsMainForm"]) return gMainForm;
    if ([cls isEqualToString:@"TFXForm"]) return gFXForm;
    return NULL;
}

// ---- MacVcl views ----

// An object ivar of `object`, nil when it has none of that name or it isn't an object ('@' encoding): views
// of other code (plugin editors) may have an "fData" that isn't one, and reading it as an object retains it.
// MacVcl's are: MVCustomControl.fData @"NSString", fWrapper @"MVControl".
static id ivarOf(id object, const char *name) {
    Ivar v = object ? class_getInstanceVariable(object_getClass(object), name) : NULL;
    const char *type = v ? ivar_getTypeEncoding(v) : NULL;
    return type && type[0] == '@' ? object_getIvar(object, v) : nil;
}

NSString *FLMControlName(NSView *view) {
    id data = ivarOf(view, "fData");
    return [data isKindOfClass:NSString.class] ? data : @"";
}

static NSView *viewWithWrapper(NSView *root, void *wrapper) {
    if ((__bridge void *)ivarOf(root, "fWrapper") == wrapper) return root;
    for (NSView *s in root.subviews) {
        NSView *found = viewWithWrapper(s, wrapper);
        if (found) return found;
    }
    return nil;
}

// Only pointers are compared: the handle is never used as an object.
NSView *FLMControlView(void *control) {
    NSInteger off = FLMAnchorField(@"control_handle");
    void *handle = control && off >= 0 ? *(void **)((uint8_t *)control + off) : NULL;
    for (NSWindow *w in handle ? NSApp.windows : @[]) {
        NSView *v = w.contentView ? viewWithWrapper(w.contentView, handle) : nil;
        if (v) return v;
    }
    return nil;
}

void *FLMViewControl(NSView *view) {
    id wrapper = ivarOf(view, "fWrapper");
    Ivar ref = wrapper ? class_getInstanceVariable(object_getClass(wrapper), "fReference") : NULL;  // MVObject: the Pascal object
    return ref ? *(void **)((uint8_t *)(__bridge void *)wrapper + ivar_getOffset(ref)) : NULL;
}

void FLMHooksOnEngineLoaded(dispatch_block_t block) {
    if (!gEngineLoaded) gEngineLoaded = [NSMutableArray array];
    [gEngineLoaded addObject:@[gOwner ?: @"", [block copy]]];
    if (gBase) block();
}

void FLMHooksSetOwner(NSString *modId) { gOwner = [modId copy]; }

void FLMHooksDropOwner(NSString *modId) {
    [gEngineLoaded filterUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSArray *e, NSDictionary *b) { return ![e[0] isEqual:modId]; }]];
}

static void startHooksStart(void);

// A second call returns at once (every service's Start is idempotent).
void FLMHooksStart(void) {
    static BOOL started;
    if (started) return;
    started = YES;
    startHooksStart();
}

static void startHooksStart(void) {
    FLMHookMethod(@"FormCreate", @"TFruityLoopsMainForm", (void *)mainFormCreate, (void **)&origMainFormCreate);
    FLMHookMethod(@"FormCreate", @"TFXForm", (void *)fxFormCreate, (void **)&origFXFormCreate);
    FLMHookMethod(@"FormDestroy", @"TFruityLoopsMainForm", (void *)mainFormDestroy, (void **)&origMainFormDestroy);
    _dyld_register_func_for_add_image(imageAdded);
}
