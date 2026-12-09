// FL's Browser as the Splice mod uses it: the SPLICE tab FL's own AddTab adds, whether it is shown, FL's SelectTab to
// it and back, its icon, the content area under the strip, whether the tab has a Browser width of its own. Main thread.
// Every function answers NO / nil / 0 / an empty rect when an anchor is missing.
#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

/// From fm_mod_main, before FL's engine loads: the hooks on the Browser form's FormResize and the main form's
/// FormCloseQuery (FL quits on the tab shown before SPLICE) now, the two inline hooks (FL's BuildUI adds the tab with
/// icon `glyph`; FL's ActivateTab tells `entered` and `left`) once the engine is loaded. NO when the FormResize hook
/// failed; the other hooks log their failure.
BOOL FLMSPLTabInstall(int glyph, void (^entered)(void), void (^left)(void));
/// Whether the SPLICE tab is among the Browser's tabs.
BOOL FLMSPLTabExists(void);
/// The SPLICE tab's TDataBrowserState; NULL before FL added the tab.
void *_Nullable FLMSPLTabState(void);
/// Whether the SPLICE tab is the Browser's current tab.
BOOL FLMSPLTabShown(void);
/// FL's SelectTab to the tab (a click's path). NO when there is no tab or FL didn't switch to it.
BOOL FLMSPLTabSelect(void);
/// FL's SelectTab to the tab shown before it; when that tab is gone, to the tab at its index, clamped to the last.
BOOL FLMSPLTabSelectPrevious(void);
/// FL's SelectTab to any tab (dev checks). NO when FL didn't switch to it.
BOOL FLMSPLTabSelectIndex(int index);
/// The tab's icon into its state, then FL's TabsRefresh; kept for the tab FL adds later.
void FLMSPLTabSetIcon(int glyph);
/// FL's Browser form (a TSampleListForm).
void *_Nullable FLMSPLBrowserForm(void);
/// The TVectorPanel at the top of the form holding the strip.
void *_Nullable FLMSPLBrowserStrip(void);
/// The main Browser's tab selector (TTabs' TTabSelector), read on every call.
void *_Nullable FLMSPLTabSelector(void);
/// The content area, FL pixels in the form: under the strip panel to the form's bottom, full width.
NSRect FLMSPLContentRect(void);
/// The form's parent's width, FL pixels; 0 when floating or unknown.
int FLMSPLBrowserWidth(void);
/// The form's width in points (its view's); 0 when unknown.
double FLMSPLBrowserFormPoints(void);
/// FL's RememberTabSize on the tab, then FL's FitTabs; kept for the tab FL adds later.
void FLMSPLTabSetOwnWidth(BOOL own);
/// Whether the Browser form's view is in a window and not hidden.
BOOL FLMSPLBrowserVisible(void);
/// FL shows its Browser when it is hidden (FL's window manager). NO when FL's window manager can't be reached.
BOOL FLMSPLBrowserShow(void);
/// The keyboard to FL's main form.
void FLMSPLFocusFL(void);
/// Dev checks: the tabs, the current one, the hooks, the content rect, the width.
NSDictionary *FLMSPLTabInfo(void);
/// Posted after FL's TSampleListForm.FormResize of the Browser form.
extern NSString *const FLMSPLBrowserResized;

NS_ASSUME_NONNULL_END
