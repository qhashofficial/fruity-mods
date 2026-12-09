// The container around the plug-in's view (container_view.h): its frame and clip, the mouse entering and leaving, the
// keys the plug-in sends its host, and the keyboard kept out of it while FL changes its views.
#import "container_view.h"

@implementation FLMSPLContainer {
    NSTrackingArea *_area;
}

// Nothing of the plug-in draws outside: WebKit's page keeps its old, wider size until its process has laid it out
// again.
- (instancetype)initWithFrame:(NSRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.wantsLayer = YES;
        if (@available(macOS 14.0, *)) self.clipsToBounds = YES;  // macOS 14 on: AppKit sets the layer's mask from this
        self.layer.masksToBounds = YES;
    }
    return self;
}

- (BOOL)isFlipped {
    return YES;
}

- (void)resizeSubviewsWithOldSize:(NSSize)old {
    if (self.onResize) self.onResize();
}

// FL's views don't resize their subviews (MacVcl's D1NSView turns autoresizesSubviews off) but post every change of
// their frame (MVControl turns that on): the container follows its panel and the panel's form from inside FL's own
// setFrame.
- (void)watch {
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    [center removeObserver:self name:NSViewFrameDidChangeNotification object:nil];
    NSView *panel = self.superview, *form = panel.superview;
    if (panel) [center addObserver:self selector:@selector(fit) name:NSViewFrameDidChangeNotification object:panel];
    if (form) [center addObserver:self selector:@selector(fit) name:NSViewFrameDidChangeNotification object:form];
    [self fit];
}

- (void)viewDidMoveToSuperview {
    [super viewDidMoveToSuperview];
    [self watch];
}

- (void)viewDidMoveToWindow {
    [super viewDidMoveToWindow];
    [self watch];  // FL may give the panel's view to the window again
}

- (void)fit {
    NSView *panel = self.superview, *form = panel.superview;
    if (!panel) return;
    NSRect area = form ? NSIntersectionRect(panel.bounds, [panel convertRect:form.bounds fromView:form]) : panel.bounds;
    if (!NSEqualRects(self.frame, area)) self.frame = area;
}

// Entered and exited only, as FL's own web view tracks itself (its options without mouse moves).
- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if (_area) [self removeTrackingArea:_area];
    _area = [[NSTrackingArea alloc] initWithRect:NSZeroRect
                                         options:NSTrackingMouseEnteredAndExited | NSTrackingActiveInActiveApp | NSTrackingInVisibleRect
                                           owner:self userInfo:nil];
    [self addTrackingArea:_area];
}

- (void)mouseEntered:(NSEvent *)event {
    if (self.onMouseOver) self.onMouseOver(YES);
}

- (void)mouseExited:(NSEvent *)event {
    if (self.onMouseOver) self.onMouseOver(NO);
}

- (BOOL)fromPlugin:(NSEvent *)event {
    return event != NSApp.currentEvent;
}

static NSEvent *keyLike(NSEvent *event, NSEventType type, NSWindow *window) {
    return [NSEvent keyEventWithType:type location:event.locationInWindow modifierFlags:event.modifierFlags timestamp:event.timestamp
                        windowNumber:window.windowNumber context:nil characters:event.characters
         charactersIgnoringModifiers:event.charactersIgnoringModifiers isARepeat:NO keyCode:event.keyCode];
}

// The plug-in sends its host a key by calling keyDown: on its own view with a key-down it made (Splice's page: Space
// and Backspace outside a text field); it climbs the responder chain to here. FL reads keys only while no web view is
// its window's first responder (MacVcl's sendKeyEvent:), and its plug-in windows pass a key with performKeyEquivalent:
// on the main window (VstWindow keyDown:). So: the window first responder, the key handed over as a press (down, then
// up: the plug-in sends no key-up), the keyboard back to the plug-in's view unless the host moved it. A real key the
// page left unused climbs here too and stops here: WebKit never hands its key-up back, and FL would be left with a key
// held.
- (void)keyDown:(NSEvent *)event {
    NSWindow *window = self.window;
    if (!window || ![self fromPlugin:event]) return;
    NSView *had = [window.firstResponder isKindOfClass:NSView.class] ? (NSView *)window.firstResponder : nil;
    BOOL inside = [had isDescendantOf:self];
    if (inside) [window makeFirstResponder:nil];
    [window performKeyEquivalent:keyLike(event, NSEventTypeKeyDown, window)];
    [window performKeyEquivalent:keyLike(event, NSEventTypeKeyUp, window)];
    if (inside && window.firstResponder == window && had.window == window && !self.isHiddenOrHasHiddenAncestor)
        [window makeFirstResponder:had];
}

@end

static BOOL holdsKeyboard(NSView *view) {
    NSResponder *r = view.window.firstResponder;
    return [r isKindOfClass:NSView.class] && [(NSView *)r isDescendantOf:view];
}

void FLMSPLKeepKeyboardOut(NSView *container, void (^change)(void)) {
    NSWindow *window = container.window;
    NSResponder *before = window.firstResponder;
    BOOL inside = container && holdsKeyboard(container);
    change();
    if (container && !inside && container.window == window && holdsKeyboard(container)) [window makeFirstResponder:before];
}
