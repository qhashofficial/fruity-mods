// The filter on FL's cursor pointer against stand-ins for MacVcl's two functions: no FL, no window.
#import <Foundation/Foundation.h>
#import "fl_cursor.h"

static int failures, forced;
static NSMutableArray<NSNumber *> *set;
static void check(BOOL ok, NSString *what) {
    printf("%s %s\n", ok ? "PASS" : "FAIL", what.UTF8String);
    if (!ok) failures++;
}

void MVCursorActivate(void *cursor) { [set addObject:@((intptr_t)cursor)]; }
void MVCursorForceCurrent(void) { forced++; }
static void other(void *cursor) {}

int main(void) {
    @autoreleasepool {
        set = [NSMutableArray array];
        __block BOOL inside = NO;
        void (*slot)(void *) = other;
        check(!FLMSPLCursorInstall((void **)&slot, ^BOOL { return inside; }) && slot == other, @"splice cursor: a pointer to another function is left alone");
        slot = MVCursorActivate;
        check(FLMSPLCursorInstall((void **)&slot, ^BOOL { return inside; }) && slot != MVCursorActivate, @"splice cursor: FL's pointer now holds the filter");
        slot((void *)1);
        check([set isEqual:@[@1]] && forced == 0, @"splice cursor: outside the view FL's cursor is set as before");
        inside = YES;
        slot((void *)2);
        slot((void *)3);
        check([set isEqual:@[@1]], @"splice cursor: over the view FL's cursors are kept, not set");
        FLMSPLCursorLeft();
        check([set isEqual:(@[@1, @3])] && forced == 1, @"splice cursor: leaving sets the last one FL asked for and forces FL's cursor");
        FLMSPLCursorLeft();
        check([set isEqual:(@[@1, @3])] && forced == 2, @"splice cursor: leaving with nothing kept only forces");
        slot((void *)4);
        inside = NO;  // the mouse left without a word (the panel hid, the app went to the back)
        slot((void *)5);
        check([set isEqual:(@[@1, @3, @5])] && forced == 3, @"splice cursor: the first cursor FL asks for outside is set and forced, the kept one dropped");
        slot((void *)6);
        check([set isEqual:(@[@1, @3, @5, @6])] && forced == 3, @"splice cursor: then as before");
        FLMSPLCursorRemove();
        check(slot == MVCursorActivate, @"splice cursor: removed, FL's pointer holds MacVcl's function again");
    }
    return failures;
}
