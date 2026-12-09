// What is in the Browser's content area while the SPLICE tab is shown (host_panel.h). FL's recipe for a control that
// holds a native view: Create(vmt, 1, nil), SetParent(form), SetBounds, BringToFront; the native view goes into that
// panel's own view, never into the form's (it hosts FL's Metal layer). FL frees both controls with the Browser form.
#import "host_panel.h"
#import "anchors.h"
#import "browser_tab.h"
#import "container_view.h"
#import "fl_paint.h"
#import "fl_theme.h"
#import "hooks.h"
#import "log.h"

typedef void *(*CreateFn)(void *vmt, int64_t flag, void *owner);
typedef void (*SetParentFn)(void *control, void *parent);
typedef void (*SetBoundsFn)(void *control, int x, int y, int w, int h);
typedef void (*ControlFn)(void *control);
typedef void (*SetVisibleFn)(void *control, int visible);

// FL's default look (themed by FLMThemeSurface): the Browser's tree background, its search bar's face (a flat button
// here) and FL's panel color (the button's line).
static const uint32_t kBack = 0x131c21, kButton = 0x2c353a, kButtonLine = 0x3f484d;

static void *vmtSlot(void *object, NSString *name) {
    NSInteger at = FLMAnchorField(name);
    return object && at >= 0 ? *(void **)(*(uint8_t **)object + at) : NULL;
}

static void setVisible(void *control, BOOL visible) {
    SetVisibleFn f = FLMAnchor(@"control_set_visible");
    if (f && control) f(control, visible);
}

// The view that takes the keyboard: the plug-in's web view, else its first descendant that accepts it.
static NSView *keyView(NSView *view) {
    Class web = NSClassFromString(@"WKWebView");
    NSMutableArray<NSView *> *queue = [NSMutableArray arrayWithObject:view];
    NSView *first = nil;
    while (queue.count) {
        NSView *v = queue.firstObject;
        [queue removeObjectAtIndex:0];
        if (web && [v isKindOfClass:web]) return v;
        if (!first && v.acceptsFirstResponder) first = v;
        [queue addObjectsFromArray:v.subviews];
    }
    return first;
}

@implementation FLMSPLHostPanel {
    void (^_action)(void);
    void *_panel;          // FL's TVectorPanel
    FLMPaintBox *_box;     // FL's paint box in it, under the container
    NSView *_view;         // the plug-in's view
    NSArray<NSView *> *_chain;  // the plug-in's view down to its web view: what fills the area (empty: a view without one)
    NSMutableArray *_observers;  // their frame changes
    BOOL _laying;
    BOOL _shown, _failed, _retrying, _focusPending;
    int _tries;            // looks for the view panel's view
    CFAbsoluteTime _resizedAt;  // the chain last given a new frame
    NSString *_text, *_title;  // the status line and the action's title (nil: none)
    FLMPaintRect _button;  // the action, the box's pixels
}

- (instancetype)initWithAction:(void (^)(void))action {
    if ((self = [super init])) {
        _action = [action copy];
        _text = @"";
    }
    return self;
}

// Both controls on the Browser form, once; then the container in the view panel's view, once FL has made that view (a
// tab FL restores at its start is shown before its window exists). NO while either is missing.
- (BOOL)create {
    if (_failed) return NO;
    if (!_panel) {
        void *form = FLMSPLBrowserForm(), *strip = FLMSPLBrowserStrip(), *vmt = FLMAnchor(@"splice_vector_panel_vmt");
        NSInteger create = FLMAnchorField(@"control_vmt_create");
        if (!form || !strip) return NO;  // FL hasn't built the Browser yet
        if (!vmt || create < 0 || FLMAnchorField(@"control_vmt_set_parent") < 0 || FLMAnchorField(@"control_set_bounds") < 0 ||
            !FLMAnchor(@"control_set_visible") || !FLMAnchor(@"control_bring_to_front") || !FLMPaintReady()) {
            _failed = YES;
            FLMLog(@"Splice: an anchor of FL's controls is missing: no panel");
            return NO;
        }
        _panel = (*(CreateFn *)((uint8_t *)vmt + create))(vmt, 1, NULL);  // TVectorPanel.Create
        if (_panel) ((SetParentFn)vmtSlot(_panel, @"control_vmt_set_parent"))(_panel, form);  // FL's order: parent, bounds, front
        // The status box inside the panel: FL paints a panel's children over the tree, which it paints over the form's
        // own.
        __weak FLMSPLHostPanel *weak = self;
        void *siblings[] = {strip, form};  // the metrics of the strip's panel, else of the form
        for (int i = 0; _panel && i < 2 && !_box; i++)
            _box = FLMPaintBoxNew(_panel, siblings[i], ^(void *dib, int w, int h) { [weak paint:dib width:w height:h]; },
                                  ^(FLMPaintMouse kind, int button, uint32_t shift, int x, int y) { [weak mouse:kind button:button x:x y:y]; });
        if (!_box) {
            _failed = YES;
            FLMLog(@"Splice: FL made no %@ on the Browser form: no panel", _panel ? @"paint box" : @"view panel");
            return NO;
        }
        setVisible(_panel, _shown);
    }
    if (_container) return YES;
    NSView *host = FLMControlView(_panel);
    if (!host) return NO;
    __weak FLMSPLHostPanel *weak = self;
    FLMSPLContainer *container = [[FLMSPLContainer alloc] initWithFrame:host.bounds];
    container.onResize = ^{ [weak layout]; };
    container.onMouseOver = ^(BOOL inside) {
        if (!inside && weak.mouseLeft) weak.mouseLeft();
    };
    uint32_t back = FLMThemeSurface(kBack);  // FL's background where the page hasn't drawn yet (a resize, its first frame)
    container.layer.backgroundColor = [NSColor colorWithSRGBRed:(back >> 16 & 255) / 255.0 green:(back >> 8 & 255) / 255.0
                                                            blue:(back & 255) / 255.0 alpha:1].CGColor;
    [host addSubview:container];
    _container = container;
    _container.hidden = !_view;
    [self adopt];
    return YES;
}

- (void)place {
    NSRect r = FLMSPLContentRect();
    BOOL made = [self create];
    if (!_panel || NSIsEmptyRect(r)) return;
    int x = (int)r.origin.x, y = (int)r.origin.y, w = (int)r.size.width, h = (int)r.size.height;
    ((SetBoundsFn)vmtSlot(_panel, @"control_set_bounds"))(_panel, x, y, w, h);
    [_box setBounds:NSMakeRect(0, 0, w, h)];
    void *panel = _panel;  // FL may add the panel's view to the window again: the keyboard stays where it was
    FLMSPLKeepKeyboardOut(_container, ^{ ((ControlFn)FLMAnchor(@"control_bring_to_front"))(panel); });
    if (made) {
        [_container fit];  // it follows FL's frame changes by itself; this covers a path of FL's that posts none
        return;
    }
    if (_retrying) return;  // one chain of retries; hidden, it ends at its first turn (placed again when shown or resized)
    if (_shown && ++_tries > 50) {  // 10 s shown: a hidden panel whose view FL hasn't made yet doesn't count
        _failed = YES;
        FLMLog(@"Splice: FL's view panel has no view: no panel");
        return;
    }
    __weak FLMSPLHostPanel *weak = self;  // FL's window isn't there yet: again once FL has made it
    _retrying = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 200 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        FLMSPLHostPanel *panel = weak;
        if (!panel) return;
        panel->_retrying = NO;
        if (panel->_shown) [panel place];
    });
}

- (void)setShown:(BOOL)shown {
    _shown = shown;
    setVisible(_panel, shown);
    if (!shown && self.mouseLeft) self.mouseLeft();
    [self cover];
}

// Shown, and the page was resized in this same turn (the first show, a width FL changed with the tab, the container
// made once FL had made the panel's view): FL's background for a moment instead of the page in its old layout. A fixed
// 150 ms: WebKit has no "painted at this size" call short of calling into the web view.
- (void)cover {
    if (!_shown || !_view || CFAbsoluteTimeGetCurrent() - _resizedAt >= 0.2) return;
    NSView *view = _view;
    view.alphaValue = 0;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 150 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ view.alphaValue = 1; });
}

- (void)setState:(FLMSPLState)state status:(int)status {
    BOOL app = [NSWorkspace.sharedWorkspace URLForApplicationToOpenURL:[NSURL URLWithString:@"splice://"]] != nil;
    _text = FLMSPLStatusText(state, status);
    _title = FLMSPLStatusAction(state, app);
    [_box invalidate];
}

- (void)setView:(NSView *)view {
    if (view == _view) return;
    for (id o in _observers) [NSNotificationCenter.defaultCenter removeObserver:o];
    _observers = nil;
    [_view removeFromSuperview];
    _view = view;
    _viewSize = view.frame.size;  // the plug-in's own size, before the area's
    _chain = nil;
    [self adopt];
    _container.hidden = !_view;  // without a view the status box takes the mouse
    if (!_view && self.mouseLeft) self.mouseLeft();
}

// The plug-in's view into the container. A view holding a web view (Splice Sounds: JUCE's view, its editor's view, the
// page) is sized with it to the whole area, so the page lays itself out to the Browser (sized alone, JUCE's view leaves
// the page at the size it asked for); any other view stays at its own size at the top left.
- (void)adopt {
    if (!_view || !_container || _view.superview == _container) return;
    NSMutableArray<NSView *> *chain = [NSMutableArray array];
    Class web = NSClassFromString(@"WKWebView");
    NSView *page = keyView(_view);
    if (web && [page isKindOfClass:web])
        for (NSView *v = page; v; v = v == _view ? nil : v.superview) [chain insertObject:v atIndex:0];
    _chain = chain;
    [_view setFrameOrigin:NSZeroPoint];
    NSResponder *before = _container.window.firstResponder;
    [_container addSubview:_view];  // JUCE's view takes the keyboard when it enters a window: FL keeps it unless asked
    if (_focusPending) [self focus];
    else if ([self keyboardInside]) [_container.window makeFirstResponder:before];
    _observers = [NSMutableArray array];
    __weak FLMSPLHostPanel *weak = self;
    for (NSView *v in chain) {  // the plug-in sizing its own views (its page asked for a size) is laid out again
        v.postsFrameChangedNotifications = YES;
        [_observers addObject:[NSNotificationCenter.defaultCenter addObserverForName:NSViewFrameDidChangeNotification object:v
                                                                               queue:nil usingBlock:^(NSNotification *n) { [weak layout]; }]];
    }
    [self layout];
    [self cover];  // the page entering a container already shown
}

// Every view of the chain fills the container, but JUCE's view between the plug-in's view and its page is never made
// narrower (FLMSPLChainFrame): JUCE answers a resize of its view by setting the page back to its editor's size, and
// WebKit lays the page out to that size first, which shows as a wrong layout for a frame at each step of a drag.
- (void)layout {
    if (_laying || !_view) return;
    _laying = YES;
    NSSize area = _container.bounds.size;
    for (NSView *v in _chain) {
        NSRect frame = FLMSPLChainFrame(v.frame, area, v != _chain.firstObject && v != _chain.lastObject);
        if (!NSEqualRects(v.frame, frame)) {
            v.frame = frame;
            _resizedAt = CFAbsoluteTimeGetCurrent();
        }
    }
    if (!_chain.count && !NSEqualPoints(_view.frame.origin, NSZeroPoint)) [_view setFrameOrigin:NSZeroPoint];
    _laying = NO;
}

- (BOOL)keyboardInside {
    NSResponder *r = _container.window.firstResponder;
    return _container && [r isKindOfClass:NSView.class] && [(NSView *)r isDescendantOf:_container];
}

// No other window at the mouse either: over a plug-in's or a detached FL window above the area, FL's cursor is FL's.
- (BOOL)mouseOver {
    NSView *box = _container;
    NSWindow *window = box.window;
    if (!_view || !window || box.isHiddenOrHasHiddenAncestor) return NO;
    NSPoint at = NSEvent.mouseLocation;
    if ([NSWindow windowNumberAtPoint:at belowWindowWithWindowNumber:0] != window.windowNumber) return NO;
    return NSPointInRect([box convertPoint:[window convertPointFromScreen:at] fromView:nil], box.bounds);
}

- (BOOL)focus {
    NSView *target = _view ? keyView(_view) : nil;
    BOOL done = target.window && !_container.isHiddenOrHasHiddenAncestor && [target.window makeFirstResponder:target];
    _focusPending = !done;
    return done;
}

- (void)releaseKeyboard {
    _focusPending = NO;
    if ([self keyboardInside]) [_container.window makeFirstResponder:nil];
}

- (void)drop {
    for (id o in _observers) [NSNotificationCenter.defaultCenter removeObserver:o];
    _observers = nil;
    _panel = NULL;
    _box = nil;
    _failed = YES;  // FL's form is going: never made again in this run
}

// ---- the status box, inside FL's paint ----

- (void)paint:(void *)dib width:(int)w height:(int)h {
    FLMPaintFill(dib, FLMPaintRectXYWH(0, 0, w, h), 0xff000000 | FLMThemeSurface(kBack));
    _button = (FLMPaintRect){0, 0, 0, 0};
    void *font = FLMPaintFont();
    if (!_text.length || !font) return;
    CGFloat s = FLMPaintScale(_box.control) ?: 2;
    int line = (int)(18 * s), mid = h / 2, pad = (int)(12 * s);
    uint32_t ink = 0xff000000 | FLMThemeText();
    FLMPaintText(dib, font, _text, FLMPaintRectXYWH(pad, mid - line - (_title ? 0 : -line / 2), w - 2 * pad, line),
                 FLMTextCenter | FLMTextEllipsis | FLMTextClip, ink);
    if (!_title) return;
    int bw = (int)(120 * s), bh = (int)(24 * s);
    _button = FLMPaintRectXYWH((w - bw) / 2, mid + (int)(6 * s), bw, bh);
    FLMPaintFill(dib, _button, 0xff000000 | FLMThemeSurface(kButton));
    FLMPaintFrame(dib, _button, 0xff000000 | FLMThemeLine(kButtonLine), MAX((int)s / 2, 1));
    int th = (int)(14 * s);  // FL's routine sets a line from the rect's top: a rect one line high in the button's middle
    FLMPaintText(dib, font, _title, FLMPaintRectXYWH(_button.l, _button.t + (bh - th) / 2, bw, th), FLMTextCenter | FLMTextEllipsis | FLMTextClip, ink);
}

// FL's buttons act on the left button's release over them.
- (void)mouse:(FLMPaintMouse)kind button:(int)button x:(int)x y:(int)y {
    if (kind != FLMMouseUp || button != 0 || !_title || !_action) return;
    if (x >= _button.l && x < _button.r && y >= _button.t && y < _button.b) _action();
}

@end
