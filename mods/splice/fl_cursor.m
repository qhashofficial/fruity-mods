// The filter on FL's cursor pointer (fl_cursor.h): FL's pointer to MacVcl's MVCursorActivate is swapped for
// activate(), which keeps the cursor FL asks for while the mouse is over the plug-in's view.
#import <AppKit/AppKit.h>
#import <dlfcn.h>
#import "fl_cursor.h"

typedef void (*ActivateFn)(void *cursor);
static ActivateFn *gSlot, gFL;      // FL's pointer and the function it held
static BOOL (^gInside)(void);
static void *gKept;                 // the last cursor FL asked for over the view
static BOOL gHasKept;

// FL's cursor as FL last set it. MacVcl skips a cursor equal to its last one, so this is what undoes the plug-in's.
static void force(void) {
    void (*current)(void) = dlsym(RTLD_DEFAULT, "MVCursorForceCurrent");
    if (current) current();
    else [NSCursor.arrowCursor set];
}

static void activate(void *cursor) {
    if (gInside && gInside()) {
        gKept = cursor;
        gHasKept = YES;
        return;
    }
    BOOL left = gHasKept;  // the mouse left without mouseExited: this cursor replaces the kept one
    gHasKept = NO;
    gFL(cursor);
    if (left) force();
}

BOOL FLMSPLCursorInstall(void **slot, BOOL (^inside)(void)) {
    if (gSlot) return YES;
    Dl_info info;
    if (!slot || !*slot || !dladdr(*slot, &info) || !info.dli_sname || strcmp(info.dli_sname, "MVCursorActivate")) return NO;
    gInside = [inside copy];
    gFL = (ActivateFn)*slot;
    gSlot = (ActivateFn *)slot;
    *gSlot = activate;
    return YES;
}

void FLMSPLCursorLeft(void) {
    if (!gSlot) return;
    if (gHasKept) gFL(gKept);
    gHasKept = NO;
    force();
}

void FLMSPLCursorRemove(void) {
    if (!gSlot) return;
    FLMSPLCursorLeft();
    *gSlot = gFL;
    gSlot = NULL;
}
