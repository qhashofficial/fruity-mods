// The Splice mod's parts that meet in splice_main.m: FL's side (browser_tab, host_panel, fl_audio), the plug-in's side
// (au_host) and the dev commands. Nothing here includes the other side's headers.
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@class FLMSPLAUHost, FLMSPLHostPanel;

/// For the dev commands: Splice Sounds' host; nil when the SPLICE tab is off in the settings.
FLMSPLAUHost *_Nullable FLMSPLHost(void);
/// For the dev commands: the host panel; nil when the SPLICE tab is off in the settings.
FLMSPLHostPanel *_Nullable FLMSPLPanel(void);
/// For the dev commands: what the host callbacks answer now (bpm, beat, playing).
NSDictionary *FLMSPLTransportNow(void);
/// For the dev commands: the tab, hidden with the plug-in loaded, counts as hidden for `minutes` up to now; then the
/// unload check runs.
void FLMSPLDevSetHidden(double minutes);
/// For the dev commands: splice_main's state (the tab's shows and leaves, the state the status box shows, the view and
/// the container, the keyboard, the Listener).
NSDictionary *FLMSPLMainState(void);

/// Registers the dev commands of splice_dev.m. Called only with FLMODS_DEV=1.
void FLMSPLDevStart(void);

NS_ASSUME_NONNULL_END
