// Inline hooks for FLEngine functions that aren't published methods (no method-table record).
// The first 16 bytes of the target are replaced by "ldr x16, #8; br x16; .quad replacement"; the
// original 16 bytes go into a JIT trampoline followed by a jump back. Only for targets whose first
// four instructions are position-independent (plain prologues), checked against the anchor
// signature before anything is written. FL's entitlements include allow-jit and
// disable-executable-page-protection.
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Hooks the anchor named `anchor` (its signature must be its first 16 bytes). `original` receives a
/// callable pointer to FL's own function. Main thread. One hook per anchor: a second is refused and logged.
/// NO, with the reason in the log, when it can't hook.
BOOL FLMInlineHookAnchor(NSString *anchor, void *replacement, void *_Nullable *_Nonnull original);
/// FL's own function behind the anchor: the trampoline when it is hooked, the anchor itself when not (NULL when
/// unavailable). For an accessor that must not pass through another hook of the same function.
void *_Nullable FLMAnchorOriginal(NSString *anchor);

/// Overwrites the 16 bytes at `at` (code of any image in FL's process) with a jump to `destination`. The caller checks
/// what it overwrites. NO when the page can't be made writable. Main thread.
BOOL FLMPatchJump(void *at, const void *destination);

NS_ASSUME_NONNULL_END
