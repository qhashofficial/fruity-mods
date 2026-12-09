// The container's key hand-over and mouse-over callback, in a window that is never shown: no FL, no plug-in.
#import <Cocoa/Cocoa.h>
#import "container_view.h"

static int failures;
static void check(BOOL ok, NSString *what) {
    printf("%s %s\n", ok ? "PASS" : "FAIL", what.UTF8String);
    if (!ok) failures++;
}

@interface Page : NSView  // stands for the plug-in's page: takes the keyboard, uses no key
@end
@implementation Page
- (BOOL)acceptsFirstResponder { return YES; }
@end

@interface Delivering : FLMSPLContainer  // a container for which every key is the one AppKit is delivering
@end
@implementation Delivering
- (BOOL)fromPlugin:(NSEvent *)event { return NO; }
@end

@interface HostWindow : NSWindow  // stands for FL's window: records what it is handed and who had the keyboard then
@property NSMutableArray<NSEvent *> *got;
@property BOOL windowHadKeyboard;
@property (nullable) NSView *moveKeyboardTo;
@end
@implementation HostWindow
- (BOOL)performKeyEquivalent:(NSEvent *)event {
    [self.got addObject:event];
    self.windowHadKeyboard = self.firstResponder == self;
    if (self.moveKeyboardTo) [self makeFirstResponder:self.moveKeyboardTo];
    return YES;
}
@end

static NSEvent *space(HostWindow *w) {
    return [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:0 timestamp:1 windowNumber:w.windowNumber context:nil
                          characters:@" " charactersIgnoringModifiers:@" " isARepeat:NO keyCode:49];
}

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        HostWindow *w = [[HostWindow alloc] initWithContentRect:NSMakeRect(0, 0, 400, 300) styleMask:NSWindowStyleMaskBorderless
                                                        backing:NSBackingStoreBuffered defer:YES];
        w.got = [NSMutableArray array];
        FLMSPLContainer *box = [[FLMSPLContainer alloc] initWithFrame:NSMakeRect(0, 0, 200, 300)];
        Page *page = [[Page alloc] initWithFrame:box.bounds], *other = [[Page alloc] initWithFrame:NSMakeRect(200, 0, 200, 300)];
        [w.contentView addSubview:box];
        [w.contentView addSubview:other];
        [box addSubview:page];
        __block int over = -1;
        box.onMouseOver = ^(BOOL inside) { over = inside; };

        [w makeFirstResponder:page];
        NSEvent *down = space(w);
        [page keyDown:down];  // as the plug-in sends Space to its host: NSView passes it up the chain, to the container
        check(w.got.count == 2 && w.got[0].type == NSEventTypeKeyDown && w.got[1].type == NSEventTypeKeyUp && w.got[0].keyCode == 49 &&
              w.got[1].keyCode == 49, @"splice keys: a key the plug-in sends up is handed to the window as a press: down, then up");
        check(w.got.count == 2 && w.got[0] != down && w.got[1] != down, @"splice keys: as new event objects");
        check(w.windowHadKeyboard, @"splice keys: the window is first responder while it handles the key");
        check(w.firstResponder == page, @"splice keys: the page has the keyboard again afterwards");

        w.moveKeyboardTo = other;
        [page keyDown:space(w)];
        check(w.got.count == 4 && w.firstResponder == other, @"splice keys: a keyboard the window moved stays where it put it");

        w.moveKeyboardTo = nil;
        [w makeFirstResponder:nil];
        [box keyDown:space(w)];
        check(w.got.count == 6 && w.firstResponder == w, @"splice keys: with the keyboard outside, the key is handed over and nothing is moved");

        Delivering *real = [[Delivering alloc] initWithFrame:NSMakeRect(0, 0, 10, 10)];
        Page *inner = [[Page alloc] initWithFrame:real.bounds];
        [w.contentView addSubview:real];
        [real addSubview:inner];
        [w makeFirstResponder:inner];
        [inner keyDown:space(w)];
        check(w.got.count == 6 && w.firstResponder == inner, @"splice keys: a real key the page left unused is not handed over");

        [w makeFirstResponder:other];
        FLMSPLKeepKeyboardOut(box, ^{ [w makeFirstResponder:page]; });  // as JUCE's view does when FL adds the panel's view again
        check(w.firstResponder == other, @"splice keys: a change that moves the keyboard into the container gives it back");
        [w makeFirstResponder:page];
        FLMSPLKeepKeyboardOut(box, ^{ [w makeFirstResponder:page]; });
        check(w.firstResponder == page, @"splice keys: a keyboard already in the container stays");
        __block BOOL ran = NO;
        FLMSPLKeepKeyboardOut(nil, ^{ ran = YES; });
        check(ran, @"splice keys: no container yet: the change still runs");

        [box mouseEntered:down];
        check(over == 1, @"splice mouse: entering reports inside");
        [box mouseExited:down];
        check(over == 0, @"splice mouse: leaving reports outside");
        [box updateTrackingAreas];
        check(box.trackingAreas.count == 1, @"splice mouse: one tracking area");
        [box updateTrackingAreas];
        check(box.trackingAreas.count == 1, @"splice mouse: still one after a second update");

        // FL's Browser form holding FL's view panel, as MacVcl makes them: views that don't resize their subviews.
        NSView *form = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 400, 300)];
        NSView *panel = [[NSView alloc] initWithFrame:NSMakeRect(0, 50, 400, 250)];
        form.autoresizesSubviews = panel.autoresizesSubviews = NO;
        form.wantsLayer = YES;
        [w.contentView addSubview:form];
        [form addSubview:panel];
        FLMSPLContainer *clip = [[FLMSPLContainer alloc] initWithFrame:NSMakeRect(0, 0, 10, 10)];
        [panel addSubview:clip];
        check(NSEqualRects(clip.frame, panel.bounds), @"splice clip: the container fills FL's panel as it enters it");
        [clip addSubview:[[Page alloc] initWithFrame:clip.bounds]];  // the plug-in's view (AppKit reports no resize to an empty view)
        __block int resized = 0;
        clip.onResize = ^{ resized++; };
        [panel setFrameSize:NSMakeSize(300, 250)];
        check(NSEqualRects(clip.frame, panel.bounds) && resized == 1,
              @"splice clip: the container and the plug-in's views follow FL's panel in the call that resizes it");
        [form setFrameSize:NSMakeSize(250, 300)];  // FL narrows its form before it places the panel again
        check(NSEqualRects(clip.frame, NSMakeRect(0, 0, 250, 250)), @"splice clip: the container never reaches past FL's form");
        [form setFrameSize:NSMakeSize(400, 300)];
        check(NSEqualRects(clip.frame, panel.bounds), @"splice clip: the panel's bounds again once the form is wide again");
        check(clip.layer.masksToBounds, @"splice clip: nothing of the plug-in draws outside the container (its layer clips)");
        if (@available(macOS 14.0, *)) check(clip.clipsToBounds, @"splice clip: AppKit is told the container clips");
    }
    return failures;
}
