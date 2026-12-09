// Inline hooks on anchored FL functions (inline_hook.h): a 16-byte jump over the prologue, a JIT trampoline back.
#import "inline_hook.h"
#import "anchors.h"
#import "log.h"

#import <libkern/OSCacheControl.h>
#import <mach/mach.h>
#import <pthread.h>
#import <sys/mman.h>

static const uint32_t kLdrX16Plus8 = 0x58000050;  // ldr x16, #8
static const uint32_t kBrX16 = 0xd61f0200;        // br x16

static void writeJump(uint8_t *at, const void *destination) {
    memcpy(at, &kLdrX16Plus8, 4);
    memcpy(at + 4, &kBrX16, 4);
    memcpy(at + 8, &destination, 8);
}

// Rejects prologues that use PC-relative or branch instructions (they can't be copied as is).
static BOOL relocatable(const uint32_t insn[4]) {
    for (int i = 0; i < 4; i++) {
        uint32_t w = insn[i];
        if ((w & 0x9f000000) == 0x90000000 || (w & 0x9f000000) == 0x10000000) return NO;  // adrp, adr
        if ((w & 0x7c000000) == 0x14000000) return NO;                                    // b, bl
        if ((w & 0xff000010) == 0x54000000) return NO;                                    // b.cond
        if ((w & 0x7e000000) == 0x34000000 || (w & 0x7e000000) == 0x36000000) return NO;  // cbz/cbnz, tbz/tbnz
        if ((w & 0x3b000000) == 0x18000000) return NO;                                    // ldr literal
    }
    return YES;
}

static NSMutableDictionary<NSString *, NSValue *> *gTrampolines;  // anchor -> FL's own function behind its hook

void *FLMAnchorOriginal(NSString *anchor) {
    return gTrampolines[anchor].pointerValue ?: FLMAnchor(anchor);
}

BOOL FLMInlineHookAnchor(NSString *anchor, void *replacement, void **original) {
    // One hook per target: a second is refused, not chained. Chaining is needed only once two callers hook a function.
    if (gTrampolines[anchor]) {
        FLMLog(@"inline hook %@ refused: already hooked", anchor);
        return NO;
    }
    uint8_t *target = FLMAnchor(anchor);  // non-NULL only if its signature matched
    if (!target) {
        FLMLog(@"inline hook %@ refused: anchor unavailable", anchor);
        return NO;
    }
    uint32_t insn[4];
    memcpy(insn, target, 16);
    if (!relocatable(insn)) {
        FLMLog(@"inline hook %@ refused: prologue is not relocatable", anchor);
        return NO;
    }
    uint8_t *tramp = mmap(NULL, vm_page_size, PROT_READ | PROT_WRITE | PROT_EXEC, MAP_PRIVATE | MAP_ANON | MAP_JIT, -1, 0);
    if (tramp == MAP_FAILED) {
        FLMLog(@"inline hook %@ refused: no JIT memory", anchor);
        return NO;
    }
    pthread_jit_write_protect_np(0);
    memcpy(tramp, insn, 16);
    writeJump(tramp + 16, target + 16);
    pthread_jit_write_protect_np(1);
    sys_icache_invalidate(tramp, 32);

    *original = tramp;
    if (!FLMPatchJump(target, replacement)) {
        *original = NULL;
        FLMLog(@"inline hook %@ refused: code page not writable", anchor);
        return NO;
    }
    if (!gTrampolines) gTrampolines = [NSMutableDictionary dictionary];
    gTrampolines[anchor] = [NSValue valueWithPointer:tramp];
    FLMLog(@"inline hook %@ installed", anchor);
    return YES;
}

BOOL FLMPatchJump(void *at, const void *destination) {
    vm_address_t page = (vm_address_t)at & ~(vm_page_size - 1);
    vm_size_t size = ((vm_address_t)at + 16 > page + vm_page_size) ? 2 * vm_page_size : vm_page_size;
    if (vm_protect(mach_task_self(), page, size, FALSE, VM_PROT_READ | VM_PROT_WRITE | VM_PROT_COPY) != KERN_SUCCESS) return NO;
    writeJump(at, destination);
    vm_protect(mach_task_self(), page, size, FALSE, VM_PROT_READ | VM_PROT_EXECUTE);
    sys_icache_invalidate(at, 16);
    return YES;
}
