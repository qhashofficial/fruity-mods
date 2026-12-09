// The overlays' mouse router (overlay_input.h): a claimed press, its drags and its release go to its handler, not FL.
#import "overlay_input.h"
#import "log.h"

static NSMutableArray<NSArray *> *gClaimers;  // @[name, claim, wheel or NSNull], in the order they were added
static FLMPressHandler gHandler;              // the held press's handler until it has ended
static NSString *gName;                       // the overlay holding the press, for the log
static NSEventType gDown, gDrag, gUp;         // the held press's own event types; gUp 0: no press held
static NSUInteger gMask;                      // its button in NSEvent.pressedMouseButtons

// The claimer that takes `down`, and its handler: left and right presses outside a modal window only.
static NSString *claimFor(NSEvent *down, FLMPressHandler *handler) {
    if ((down.type != NSEventTypeLeftMouseDown && down.type != NSEventTypeRightMouseDown) || NSApp.modalWindow) return nil;
    for (NSArray *c in gClaimers) {
        FLMPressHandler (^claim)(NSEvent *) = c[1];
        FLMPressHandler h = claim(down);
        if (!h) continue;
        if (handler) *handler = h;
        return c[0];
    }
    return nil;
}

// The press's handler ends without the release. Its own drags and release stay kept from FL, which never saw it begin.
static void endHandler(NSString *why) {
    FLMPressHandler h = gHandler;
    if (!h) return;
    gHandler = nil;
    FLMLogDebug(@"press: %@ ended without its release (%@)", gName, why);
    h(nil, YES);
}

static NSEvent *routed(NSEvent *event) {
    NSEventType t = event.type;
    if (gUp) {
        if (t == gDrag || t == gUp) {
            BOOL up = t == gUp;
            if (NSApp.modalWindow) endHandler(@"a modal window");
            FLMPressHandler h = gHandler;
            if (up) {
                gHandler = nil;  // cleared first: the handler may open a menu, whose loop sees a free router
                gUp = 0;
            }
            if (h) h(event, up);
            return nil;
        }
        BOOL released = t == NSEventTypeMouseMoved || t == gDown;  // neither comes while the button is down: its release was lost
        if (released) gUp = 0;
        if (released || !(NSEvent.pressedMouseButtons & gMask)) endHandler(@"its button is up");
        else if (NSApp.modalWindow) endHandler(@"a modal window");
        else if (t != NSEventTypeScrollWheel) return nil;  // another button's events while it is held stay from FL too
    }
    if (t == NSEventTypeLeftMouseDown || t == NSEventTypeRightMouseDown) {
        FLMPressHandler h;
        NSString *name = claimFor(event, &h);
        if (!name) return event;
        BOOL left = t == NSEventTypeLeftMouseDown;
        gHandler = h;
        gName = name;
        gDown = t;
        gDrag = left ? NSEventTypeLeftMouseDragged : NSEventTypeRightMouseDragged;
        gUp = left ? NSEventTypeLeftMouseUp : NSEventTypeRightMouseUp;
        gMask = left ? 1 : 2;
        FLMLogDebug(@"press: %@ takes a %@ press", name, left ? @"left" : @"right");
        return nil;
    }
    if (t == NSEventTypeScrollWheel)
        for (NSArray *c in gClaimers) {
            BOOL (^wheel)(NSEvent *) = c[2] == NSNull.null ? nil : c[2];
            if (wheel && wheel(event)) return nil;
        }
    return event;
}

static void install(void) {
    NSEventMask mask = NSEventMaskLeftMouseDown | NSEventMaskLeftMouseDragged | NSEventMaskLeftMouseUp | NSEventMaskRightMouseDown |
                       NSEventMaskRightMouseDragged | NSEventMaskRightMouseUp | NSEventMaskOtherMouseDown | NSEventMaskOtherMouseDragged |
                       NSEventMaskOtherMouseUp | NSEventMaskMouseMoved | NSEventMaskScrollWheel;
    [NSEvent addLocalMonitorForEventsMatchingMask:mask handler:^NSEvent *(NSEvent *event) { return routed(event); }];
    [NSNotificationCenter.defaultCenter addObserverForName:NSApplicationDidResignActiveNotification object:nil queue:nil
                                                usingBlock:^(NSNotification *n) { endHandler(@"FL is no longer the active app"); }];
}

void FLMOverlayInputAdd(NSString *name, FLMPressHandler (^claim)(NSEvent *), BOOL (^wheel)(NSEvent *)) {
    if (!gClaimers) {
        gClaimers = [NSMutableArray array];
        // No AppKit before FL's main has made its own NSApplication subclass (keys.m): until then the main queue waits.
        if (NSApp) install();
        else dispatch_async(dispatch_get_main_queue(), ^{ install(); });
    }
    [gClaimers addObject:@[name, [claim copy], wheel ? [wheel copy] : NSNull.null]];
}

NSString *FLMOverlayInputClaimer(NSEvent *down) { return claimFor(down, NULL); }

BOOL FLMOverlayInputPressing(void) { return gHandler != nil; }
