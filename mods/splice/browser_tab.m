// FL's Browser as the Splice mod uses it (browser_tab.h). FL's own functions do everything: AddTab, TabsRefresh and
// FitTabs add the tab as FL's Clone does, SelectTab is a click's path, the tab's RememberTabSize decides whether it has
// a Browser width of its own. FL's tree is never touched: a SetVisible on it from outside leaves FL's other tabs (ALL,
// SOUNDS) showing the wrong view until FL restarts.
#import "browser_tab.h"
#import "anchors.h"
#import "fpc.h"
#import "hooks.h"
#import "inline_hook.h"
#import "log.h"

NSString *const FLMSPLBrowserResized = @"FLMSPLBrowserResized";

typedef uint8_t (*AddTabFn)(void *browser, const void *caption, int icon, uint32_t color, int type, int dataType, int baseNodeType,
                            int viewId, void *folders, int64_t foldersHigh, void *views, const void *filterText,
                            const void *filterTags, uint8_t showSearch);
typedef void (*BrowserFn)(void *browser);
typedef void (*ActivateFn)(void *browser, int index, int focusTree);
typedef uint8_t (*SelectFn)(void *browser, int index);
typedef void (*RefreshFn)(void *browser, int unused);
typedef int (*CountFn)(void *tabs);
typedef void *(*StateAtFn)(void *tabs, int index);

static void (^gEntered)(void), (^gLeft)(void);
static int gGlyph;
static void *gState;     // the tab's TDataBrowserState, made by AddTab: FL's "Move tab" moves it, the pointer holds
static void *gPrevious;  // the state shown before the tab
static int gPreviousIndex;
static BOOL gBuildHooked, gActivateHooked, gResizeHooked;
static BrowserFn origBuildUI;
static ActivateFn origActivate;
static FLMEventHandler origFormResize;

static void *global(NSString *name) {
    void **at = FLMAnchor(name);
    return at ? *at : NULL;
}
static void *browser(void) { return global(@"splice_browser"); }
void *FLMSPLBrowserForm(void) { return global(@"splice_browser_form"); }
static NSInteger field(NSString *name) { return FLMAnchorField(name); }
static void *pointerAt(void *object, NSString *name) {
    NSInteger at = field(name);
    return object && at >= 0 ? *(void **)((uint8_t *)object + at) : NULL;
}
static int32_t intAt(void *object, NSString *name) {
    NSInteger at = field(name);
    return object && at >= 0 ? *(int32_t *)((uint8_t *)object + at) : 0;
}

static void *tabs(void) { return pointerAt(browser(), @"splice_browser_tabs"); }
static int count(void) {
    CountFn f = FLMAnchor(@"splice_tabs_count");
    void *t = tabs();
    return f && t ? f(t) : 0;
}
static void *stateAt(int index) {
    StateAtFn f = FLMAnchor(@"splice_tabs_state_at");
    void *t = tabs();
    return f && t && index >= 0 && index < count() ? f(t, index) : NULL;
}
void *FLMSPLBrowserStrip(void) { return pointerAt(browser(), @"splice_browser_strip"); }
void *FLMSPLTabSelector(void) { return pointerAt(pointerAt(browser(), @"splice_browser_ttabs"), @"splice_ttabs_selector"); }
static int current(void) { return tabs() && field(@"splice_tabs_current") >= 0 ? intAt(tabs(), @"splice_tabs_current") : -1; }
static int indexOf(void *state) {
    for (int i = 0, n = count(); state && i < n; i++)
        if (stateAt(i) == state) return i;
    return -1;
}

BOOL FLMSPLTabExists(void) { return indexOf(gState) >= 0; }
void *FLMSPLTabState(void) { return gState; }
BOOL FLMSPLTabShown(void) { return gState && stateAt(current()) == gState; }

BOOL FLMSPLTabSelectIndex(int index) {
    SelectFn select = FLMAnchor(@"splice_browser_select_tab");
    void *b = browser();
    if (!select || !b || index < 0) return NO;
    select(b, index);
    return current() == index;
}
BOOL FLMSPLTabSelect(void) { return FLMSPLTabExists() && FLMSPLTabSelectIndex(indexOf(gState)); }
BOOL FLMSPLTabSelectPrevious(void) {
    int index = indexOf(gPrevious);
    return FLMSPLTabSelectIndex(index >= 0 ? index : MIN(gPreviousIndex, MAX(count() - 1, 0)));
}

static void refresh(void) {
    RefreshFn f = FLMAnchor(@"splice_browser_tabs_refresh");
    if (f && browser()) f(browser(), 0);
}

void FLMSPLTabSetIcon(int glyph) {
    gGlyph = glyph;
    NSInteger at = field(@"splice_state_icon");
    if (!gState || at < 0) return;
    *(int32_t *)((uint8_t *)gState + at) = glyph - 0xf400;  // the state keeps the glyph less 0xf400
    refresh();
}

// FL's own "Remember tab size" for SPLICE. Off (the default), the tab shares the Browser's width with FL's other tabs,
// so switching tabs never resizes the Browser; on, it keeps a width of its own. FL reads it as on for a new fixed tab,
// so the mod sets it each start; FL's FitTabs then writes the current width into the tabs that share it.
static BOOL gOwnWidth;

static void applyOwnWidth(void *b) {
    NSInteger at = field(@"splice_state_remember");
    BrowserFn fit = FLMAnchor(@"splice_browser_fit_tabs");
    if (!gState || at < 0 || !fit) return;
    *((uint8_t *)gState + at) = gOwnWidth;
    fit(b);
}

void FLMSPLTabSetOwnWidth(BOOL own) {
    gOwnWidth = own;
    applyOwnWidth(browser());
}

// FL's AddTab with FL's own arguments for a fixed tab (type 3, data type 0, node type 8, the Standard view, no folders,
// no search bar), then what FL's Clone does after it.
static void addTab(void *b) {
    static uint8_t folders[0x20];  // one empty folder record, as FL passes; it outlives the call
    AddTabFn add = FLMAnchor(@"splice_browser_add_tab");
    BrowserFn fit = FLMAnchor(@"splice_browser_fit_tabs");
    if (!add || !fit || !FLMAnchor(@"splice_browser_tabs_refresh") || !FLMAnchor(@"splice_tabs_state_at") || !FLMAnchor(@"splice_tabs_count") ||
        field(@"splice_browser_tabs") < 0 || field(@"splice_tabs_current") < 0 || field(@"splice_state_icon") < 0) {
        FLMLog(@"Splice: an anchor of FL's Browser is missing: no SPLICE tab");
        return;
    }
    if (!add(b, FLMFpcConstString(@"SPLICE"), gGlyph, 0xffda833a, 3, 0, 8, 0, folders, 0, NULL, NULL, NULL, 0)) {
        FLMLog(@"Splice: FL's AddTab refused the SPLICE tab");
        return;
    }
    refresh();
    gState = stateAt(count() - 1);
    applyOwnWidth(b);
    fit(b);
    FLMLog(@"Splice: the SPLICE tab is tab %d of FL's Browser", count() - 1);
}

static void buildUIHook(void *self) {
    origBuildUI(self);
    if (self == browser() && !gState) addTab(self);  // the main Browser only (the notification panel has its own)
}

static void activateHook(void *self, int index, int focusTree) {
    if (self != browser() || !gState) return origActivate(self, index, focusTree);
    void *before = stateAt(current());
    int beforeIndex = current();
    origActivate(self, index, focusTree);
    void *after = stateAt(current());
    if (after == gState && before != gState) {
        gPrevious = before;
        gPreviousIndex = MAX(beforeIndex, 0);
        if (gEntered) gEntered();
    } else if (before == gState && after != gState && gLeft) {
        gLeft();
    }
}

// FL's main form asks whether it may close (FL's quit): the tab shown before SPLICE first, so FL saves that tab and the
// Browser's own width (FL saves before its form is destroyed, where FLMFLQuits comes); SPLICE again if the quit is
// cancelled.
typedef void (*CloseQueryFn)(void *self, void *sender, uint8_t *canClose);
static CloseQueryFn origCloseQuery;

static void closeQueryHook(void *self, void *sender, uint8_t *canClose) {
    BOOL shown = FLMSPLTabShown();
    if (shown) FLMSPLTabSelectPrevious();
    origCloseQuery(self, sender, canClose);
    if (shown && canClose && !*canClose) FLMSPLTabSelect();
}

static void formResizeHook(void *self, void *sender) {
    origFormResize(self, sender);
    if (self == FLMSPLBrowserForm()) [NSNotificationCenter.defaultCenter postNotificationName:FLMSPLBrowserResized object:nil];
}

BOOL FLMSPLTabInstall(int glyph, void (^entered)(void), void (^left)(void)) {
    gGlyph = glyph;
    gEntered = entered;
    gLeft = left;
    gResizeHooked = FLMHookMethod(@"FormResize", @"TSampleListForm", (void *)formResizeHook, (void **)&origFormResize);
    if (!FLMHookMethod(@"FormCloseQuery", @"TFruityLoopsMainForm", (void *)closeQueryHook, (void **)&origCloseQuery))
        FLMLog(@"Splice: FL's quit could not be hooked: a quit on SPLICE reopens on it");
    FLMHooksOnEngineLoaded(^{
        // Both or neither: a tab FL shows without the mod knowing when would leave its area to the tree under it.
        gActivateHooked = FLMInlineHookAnchor(@"splice_browser_activate_tab", (void *)activateHook, (void **)&origActivate);
        gBuildHooked = gActivateHooked && FLMInlineHookAnchor(@"splice_browser_build_ui", (void *)buildUIHook, (void **)&origBuildUI);
        if (!gBuildHooked) FLMLog(@"Splice: FL's Browser could not be hooked: no SPLICE tab");
    });
    return gResizeHooked;
}

NSRect FLMSPLContentRect(void) {
    void *form = FLMSPLBrowserForm(), *strip = FLMSPLBrowserStrip();
    if (!form || !strip || field(@"control_top") < 0 || field(@"control_height") < 0 || field(@"control_width") < 0) return NSZeroRect;
    int top = intAt(strip, @"control_top") + intAt(strip, @"control_height");
    return NSMakeRect(0, top, intAt(form, @"control_width"), MAX(intAt(form, @"control_height") - top, 0));
}

// The control the form is docked in; NULL when floating.
static void *dock(void) { return pointerAt(FLMSPLBrowserForm(), @"control_parent"); }

double FLMSPLBrowserFormPoints(void) { return NSWidth(FLMControlView(FLMSPLBrowserForm()).bounds); }

int FLMSPLBrowserWidth(void) { return dock() ? intAt(dock(), @"control_width") : 0; }


BOOL FLMSPLBrowserVisible(void) {
    NSView *view = FLMControlView(FLMSPLBrowserForm());
    return view.window && !view.isHiddenOrHasHiddenAncestor;
}

// FL's window manager shows the Browser (ui.showWindow(widBrowser), as the platform shows the mixer), when it is
// hidden.
BOOL FLMSPLBrowserShow(void) {
    if (FLMSPLBrowserVisible()) return YES;
    void *app = global(@"fl_app"), *wm = pointerAt(app, @"fl_app_wm");
    NSInteger slot = field(@"fl_wm_show_window");
    if (!wm || slot < 0) return NO;
    ((void (*)(void *, uint8_t, uint8_t))(*(void **)(*(uint8_t **)wm + slot)))(wm, 4, 1);  // widBrowser
    return YES;
}

void FLMSPLFocusFL(void) {
    [FLMControlView(FLMFormInstance(@"TFruityLoopsMainForm")).window makeFirstResponder:nil];  // FL's resting state: its window
}

NSDictionary *FLMSPLTabInfo(void) {
    NSMutableArray *list = [NSMutableArray array];
    for (int i = 0, n = count(); i < n; i++) {
        void *s = stateAt(i);
        [list addObject:@{@"name": FLMFpcString(pointerAt(s, @"splice_state_name")), @"type": @(field(@"splice_state_type") >= 0 ? *((uint8_t *)s + field(@"splice_state_type")) : -1)}];
    }
    NSRect r = FLMSPLContentRect();
    return @{@"tabs": list, @"current": @(current()), @"ours": @(indexOf(gState)), @"shown": @(FLMSPLTabShown()),
             @"previous": @(indexOf(gPrevious)), @"content": @[@(r.origin.x), @(r.origin.y), @(r.size.width), @(r.size.height)],
             @"width": @(FLMSPLBrowserWidth()), @"form_points": @(FLMSPLBrowserFormPoints()),
             @"hooks": @{@"build_ui": @(gBuildHooked), @"activate_tab": @(gActivateHooked), @"form_resize": @(gResizeHooked)}};
}
