// The Splice mod's start: fm_mod_main and the wiring of its parts (the user's side: docs/guide/splice.md). FL's side
// (browser_tab, host_panel) and the plug-in's side (au_host) meet only here. The loader has added its settings
// (mod.json) and its anchors folder before.
#import <AppKit/AppKit.h>
#import "fruitymods.h"
#import "splice.h"
#import "anchors.h"
#import "au_host.h"
#import "browser_tab.h"
#import "commands.h"
#import "fl_audio.h"
#import "fl_cursor.h"
#import "hooks.h"
#import "keys.h"
#import "host_panel.h"
#import "log.h"
#import "menu.h"
#import "paths.h"
#import "settings.h"
#import "splice_logic.h"
#import "tab_logo.h"

static FLMSPLAUHost *gHost;
static FLMSPLHostPanel *gPanel;
static FLMSPLAUHost *gListener;  // Splice's Listener, hosted only while Search with Sound wants it
static FLMSPLListen gListen;
static BOOL gAsked;              // the user ran Search with Sound: taken by the next step once Splice Sounds is Ready
static BOOL gListenerFailed;     // the Listener is missing or didn't load: not tried again until the user asks
static int64_t gStartsSeen;      // FL's starts counted by the hook, at the last step
static int gEntered, gLeft;  // how often the tab was shown and left (dev checks)
static BOOL gGuarded;        // the last load didn't finish: nothing loads by itself until the user says so

static id setting(NSString *key) { return FLMSettings.shared.all[key]; }

// "<data dir>/loading": written before the plug-in is made, removed 10 s after its view is in place. A start that finds
// it doesn't load by itself.
static NSString *guardPath(void) { return [FLMModDataDir(@"splice") stringByAppendingPathComponent:@"loading"]; }

static OSType fourcc(NSString *s) {
    const char *c = s.UTF8String;
    return strlen(c) == 4 ? (OSType)((c[0] << 24) | (c[1] << 16) | (c[2] << 8) | c[3]) : 0;
}

// Splice's unit `type`/`subtype`, or the dev setting `key` ("type/subtype/manufacturer") in its place.
static FLMSPLAUHost *makeUnit(NSString *key, NSString *type, NSString *subtype) {
    const char *devRun = getenv("FLMODS_DEV");
    NSArray<NSString *> *dev = devRun && !strcmp(devRun, "1") && [setting(key) isKindOfClass:NSString.class] ?
                                   [setting(key) componentsSeparatedByString:@"/"] : nil;
    if (dev.count == 3 && fourcc(dev[0]) && fourcc(dev[1]) && fourcc(dev[2])) {
        FLMLog(@"Splice: hosting %@ in place of Splice's %@/%@ (dev)", setting(key), type, subtype);
        return [[FLMSPLAUHost alloc] initWithType:fourcc(dev[0]) subtype:fourcc(dev[1]) manufacturer:fourcc(dev[2])];
    }
    return [[FLMSPLAUHost alloc] initWithType:fourcc(type) subtype:fourcc(subtype) manufacturer:fourcc(@"Splc")];
}

static NSTimer *gRateTimer;
// The plug-in runs at FL's mixer rate. The hook renders nothing while the two differ (fl_audio); this brings them
// together again, on the main thread, twice a second while the plug-in is loaded.
static void followRate(void) {
    double rate = FLMSPLAudioRate();
    FLMSPLAUHost *units[] = {gHost, gListener};
    for (int i = 0; i < 2; i++)
        if (rate > 0 && units[i].state == FLMSPLReady && units[i].sampleRate != rate) {
            FLMLog(@"Splice: FL's sample rate is %.0f: Splice's plug-ins follow", rate);
            [units[i] setSampleRate:rate];
        }
}

// Search with Sound: Splice's Listener is hosted while splice_logic says so and let go (unloaded: no page, no thread,
// nothing rendered) when not. Twice a second while Splice Sounds is loaded, and at once at a request.
static void listenStep(void) {
    BOOL ready = gHost.state == FLMSPLReady && FLMSPLAudioHooked() && !FLMQuitting();
    BOOL mute = NO, on = NO;
    if (ready) {
        int64_t starts = FLMSPLAudioStarts();  // before the transport: the hook stores playing before it counts a start
        FLMSPLTransport t = FLMSPLAudioTransport();
        FLMSPLRunLength run = FLMSPLAudioRun();
        if (gAsked) gListenerFailed = NO;
        on = FLMSPLListenStep(&gListen, FLMSPLListenModeOf(setting(@"splice.listener")), gAsked, FLMSPLTabShown() && FLMSPLBrowserVisible(),
                              t.playing, starts != gStartsSeen, run, CFAbsoluteTimeGetCurrent(), &mute) && !gListenerFailed;
        gStartsSeen = starts;
        gAsked = NO;
    } else if (gHost.state != FLMSPLLoading && gHost.state != FLMSPLIdle) {
        gListen = (FLMSPLListen){0};  // Splice Sounds can't load: the request goes with it
        gAsked = NO;
    }
    FLMSPLAudioMutePreviews(on && mute);
    if (on && gListener.state == FLMSPLIdle) {
        [gListener loadAtSampleRate:FLMSPLAudioRate()];
        if (gListener.state == FLMSPLReady) return FLMLog(@"Splice: Splice Sounds Listener hosted for Search with Sound");
        BOOL missing = gListener.state == FLMSPLMissing;
        FLMLog(@"Splice: Splice Sounds Listener %@", missing ? @"isn't installed" : [NSString stringWithFormat:@"could not be loaded (%d)", (int)gListener.status]);
        FLMHint(missing ? @"Search with Sound: Splice Sounds Listener isn't installed" : @"Search with Sound: Splice Sounds Listener could not be loaded");
        gListenerFailed = YES;
        gListen.on = NO;
        [gListener unload];
    } else if (!on && gListener.state != FLMSPLIdle) {
        [gListener unload];
        FLMLog(@"Splice: Splice Sounds Listener let go");
    }
}

static BOOL gUnloaded;           // unloaded after its time on other tabs: loads again when shown
static CFAbsoluteTime gHiddenSince;  // the tab hidden with the plug-in loaded since (0: shown, or nothing loaded)

static FLMSPLState shownState(void) {
    if (gHost.state == FLMSPLIdle && gGuarded) return FLMSPLGuarded;
    return gHost.state == FLMSPLIdle && gUnloaded ? FLMSPLUnloaded : gHost.state;
}

// The rate check stops before the plug-in goes; the plug-in's view goes before the plug-in, and its render gate closes
// (au_host).
static void unloadPlugin(void) {
    gListen = (FLMSPLListen){0};  // the Listener goes before Splice Sounds
    gAsked = NO;
    FLMSPLAudioMutePreviews(NO);
    [gListener unload];
    [gRateTimer invalidate];
    gRateTimer = nil;
    [gHost unload];
    [NSFileManager.defaultManager removeItemAtPath:guardPath() error:nil];  // a clean unload: not "did not finish"
}

// "Unload when hidden for": checked every minute while the tab is hidden.
static void unloadIfHiddenLong(void) {
    if (gHost.state != FLMSPLReady || FLMSPLTabShown() || !gHiddenSince || FLMQuitting()) return;
    if (!FLMSPLShouldUnload((CFAbsoluteTimeGetCurrent() - gHiddenSince) / 60, setting(@"splice.unload_after"))) return;
    FLMLog(@"Splice: Splice Sounds unloaded after %@ minutes on other tabs", setting(@"splice.unload_after"));
    unloadPlugin();
    gUnloaded = YES;
    gHiddenSince = 0;
    [gPanel setState:shownState() status:0];
}

static void hostChanged(void) {
    [gPanel setState:shownState() status:gHost.status];
    if (gHost.state == FLMSPLReady && gHost.view) {
        static BOOL tried;
        if (!tried && !FLMSPLCursorInstall(FLMAnchor(@"splice_mv_cursor_activate"), ^BOOL { return [gPanel mouseOver]; }))
            FLMLog(@"Splice: FL's cursor pointer is not the one expected: FL and Splice share the cursor");
        tried = YES;
    }
    [gPanel setView:gHost.view];
    if (gHost.view) [gPanel place];  // sized to the area now, shown or not: the page is laid out before the tab is
    if (gHost.state == FLMSPLMissing || gHost.state == FLMSPLFailed) [NSFileManager.defaultManager removeItemAtPath:guardPath() error:nil];
    if (gHost.state == FLMSPLReady && !gRateTimer) {
        gRateTimer = [NSTimer timerWithTimeInterval:0.5 repeats:YES block:^(NSTimer *t) {
            followRate();
            listenStep();
        }];
        [NSRunLoop.mainRunLoop addTimer:gRateTimer forMode:NSRunLoopCommonModes];
        followRate();
        listenStep();  // a request made while Splice Sounds was loading is taken here
    } else if (gHost.state != FLMSPLReady) {
        [gRateTimer invalidate];
        gRateTimer = nil;
    }
    if (gHost.state == FLMSPLReady && !FLMSPLTabShown() && !gHiddenSince) gHiddenSince = CFAbsoluteTimeGetCurrent();
    if (gHost.state == FLMSPLReady)
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            if (gHost.state == FLMSPLReady) [NSFileManager.defaultManager removeItemAtPath:guardPath() error:nil];
        });
}

// Loads the plug-in on the next turn, so FL paints "Loading…" first.
static void load(void) {
    if (gHost.state == FLMSPLLoading || gHost.state == FLMSPLReady || FLMQuitting() || !FLMSPLTabExists()) return;  // no tab, no plug-in
    gGuarded = gUnloaded = NO;
    [gPanel setState:FLMSPLLoading status:0];
    [@"" writeToFile:guardPath() atomically:YES encoding:NSUTF8StringEncoding error:nil];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 50 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        if (!FLMQuitting()) [gHost loadAtSampleRate:FLMSPLAudioRate() > 0 ? FLMSPLAudioRate() : 48000];
    });
}

// The status box's action: Open Splice (or splice.com), Try again, Load.
static void statusAction(void) {
    switch (shownState()) {
        case FLMSPLMissing: {
            NSURL *app = [NSURL URLWithString:@"splice://action/launch/apps-and-plugins"];
            BOOL installed = [NSWorkspace.sharedWorkspace URLForApplicationToOpenURL:app] != nil;
            [NSWorkspace.sharedWorkspace openURL:installed ? app : [NSURL URLWithString:@"https://splice.com"]];
            break;
        }
        case FLMSPLFailed:
        case FLMSPLGuarded: load(); break;
        default: break;
    }
}

// The shortcut: the tab shown with the keyboard in Splice; pressed again from Splice, the tab before and FL.
static void openCommand(void) {
    switch (FLMSPLOpenDecision(FLMSPLTabShown(), FLMSPLBrowserVisible(), [gPanel keyboardInside])) {
        case FLMSPLOpenShow:
            FLMSPLBrowserShow();
            if (!FLMSPLTabShown()) FLMSPLTabSelect();
            [gPanel focus];  // or once the plug-in's view is in place
            break;
        case FLMSPLOpenFocus: [gPanel focus]; break;
        case FLMSPLOpenBack:
            [gPanel releaseKeyboard];
            FLMSPLTabSelectPrevious();
            FLMSPLFocusFL();
            break;
    }
}

// "Search with Sound": the tab shown (Splice Sounds loads with it), the Listener asked for; in "When I ask" the same
// command again lets it go.
static void listenCommand(void) {
    FLMSPLListenMode mode = FLMSPLListenModeOf(setting(@"splice.listener"));
    if (mode == FLMSPLListenOff) return FLMHint(@"Search with Sound is off in the Splice Browser settings");
    if (!FLMSPLAudioHooked()) return FLMHint(@"Search with Sound needs FL's mixer, which the mod can't reach in this FL");
    BOOL stop = mode == FLMSPLListenAsk && gListen.on;
    if (!stop) {
        FLMSPLBrowserShow();
        if (!FLMSPLTabShown()) FLMSPLTabSelect();
    }
    // Splice Sounds that won't load by itself (not installed, failed, did not finish loading last time): no request is
    // kept for later, the tab says what to do.
    BOOL loads = gHost.state == FLMSPLReady || gHost.state == FLMSPLLoading || (gHost.state == FLMSPLIdle && !gGuarded && FLMSPLTabExists());
    if (!stop && !loads) return FLMHint(@"Search with Sound needs Splice Sounds: see the SPLICE tab");
    gAsked = YES;
    listenStep();
    if (stop) FLMHint(@"Search with Sound: stopped");
    else if (!gListenerFailed) FLMHint(@"Search with Sound: press play in FL once Splice shows the Listener is connected");
}

static void entered(void) {
    gEntered++;
    gHiddenSince = 0;
    [gPanel place];
    [gPanel setShown:YES];
    if (gHost.state == FLMSPLIdle && !gGuarded) load();  // "When the tab is first opened", or before the start's timer
    listenStep();  // "While the SPLICE tab is shown" connects at once
}

static void left(void) {
    gLeft++;
    [gPanel releaseKeyboard];
    gHiddenSince = gHost.state == FLMSPLReady ? CFAbsoluteTimeGetCurrent() : 0;
    [gPanel setShown:NO];
}

FLMSPLAUHost *FLMSPLHost(void) { return gHost; }
FLMSPLHostPanel *FLMSPLPanel(void) { return gPanel; }
void FLMSPLDevSetHidden(double minutes) {
    if (gHiddenSince) gHiddenSince = CFAbsoluteTimeGetCurrent() - minutes * 60;
    unloadIfHiddenLong();
}
NSDictionary *FLMSPLTransportNow(void) {
    FLMSPLTransport t = FLMSPLAudioTransport();
    return @{@"bpm": @(t.bpm), @"beat": @(t.beat), @"playing": @(t.playing)};
}
NSDictionary *FLMSPLMainState(void) {
    return @{@"entered": @(gEntered), @"left": @(gLeft), @"guarded": @(gGuarded), @"state": @(shownState()), @"status": @(gHost.status),
             @"view": @[@(gPanel.viewSize.width), @(gPanel.viewSize.height)], @"keyboard_inside": @([gPanel keyboardInside]),
             @"first_responder": NSStringFromClass(FLMControlView(FLMFormInstance(@"TFruityLoopsMainForm")).window.firstResponder.class ?: NSNull.class),
             @"panel_visible": @(gPanel.container.window && !gPanel.container.isHiddenOrHasHiddenAncestor),
             @"container": @[@(NSWidth(gPanel.container.frame)), @(NSHeight(gPanel.container.frame))],
             @"listener": @(gListener.state), @"listening": @(gListen.on)};
}

int fm_mod_main(const FMHost *host) {
    FLMLog(@"Splice: started");
    if (![setting(@"splice.tab") boolValue]) {
        FLMLog(@"Splice: the SPLICE tab is off in the settings: nothing added, nothing hooked, nothing loaded");
        return 0;
    }
    FLMSPLTabSetOwnWidth([setting(@"splice.own_width") boolValue]);  // before FL adds the tab
    if (!FLMSPLTabInstall(FLMSPLIconGlyph(setting(@"splice.tab_icon")), ^{ entered(); }, ^{ left(); }))
        FLMLog(@"Splice: the Browser's resize could not be hooked");
    FLMSPLTabLogoSetOn(FLMSPLIconIsLogo(setting(@"splice.tab_icon")));
    FLMSPLTabLogoInstall();
    gGuarded = [NSFileManager.defaultManager fileExistsAtPath:guardPath()];
    if (gGuarded) FLMLog(@"Splice: Splice Sounds did not finish loading last time: it waits for Load");
    gPanel = [[FLMSPLHostPanel alloc] initWithAction:^{ statusAction(); }];
    gPanel.mouseLeft = ^{ FLMSPLCursorLeft(); };
    gHost = makeUnit(@"splice.dev_component", @"aumu", @"Xy8z");
    gHost.changed = ^{ hostChanged(); };
    gHost.transport = ^FLMSPLTransport(void) { return FLMSPLAudioTransport(); };
    gListener = makeUnit(@"splice.dev_listener", @"aufx", @"SpC1");
    gListener.transport = gHost.transport;
    FLMSPLAudioSetListener(gListener);  // before the hook is in
    FLMSPLAudioSetGain([setting(@"splice.preview_volume") doubleValue] / 100);
    FLMSPLAudioInstall(gHost);  // here, not at the plug-in's load: the hook is in before FL opens its audio
    [gPanel setState:shownState() status:0];
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    [center addObserverForName:FLMSPLBrowserResized object:nil queue:nil usingBlock:^(NSNotification *n) {
        if (FLMSPLTabShown() || gHost.view) [gPanel place];
    }];
    // "When FL starts": 3 s after FL finished launching, so its start isn't slowed. (FL's first project is posted only
    // by the undo service, which this mod doesn't start: it never touches FL's history.)
    __block id launched = [center addObserverForName:NSApplicationDidFinishLaunchingNotification object:nil queue:nil
                                          usingBlock:^(NSNotification *n) {
        [NSNotificationCenter.defaultCenter removeObserver:launched];
        if ([setting(@"splice.load") isEqual:@"start"] && !gGuarded)
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ load(); });
    }];
    [center addObserverForName:FLMFLQuits object:nil queue:nil usingBlock:^(NSNotification *n) {
        FLMSPLCursorRemove();
        [gPanel drop];  // FL's controls are going: forgotten before anything else
        unloadPlugin();
    }];
    FLMCommandRegister(@"splice.open", @"Open the SPLICE tab", ^(int track) { openCommand(); });
    FLMCommandRegister(@"splice.listen", @"Search with Sound: Splice hears FL's master", ^(int track) { listenCommand(); });
    // FL's key monitor lets keys through while a plug-in's view has the keyboard: the shortcuts from inside Splice are
    // this mod's own, and only those keys are taken.
    [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown handler:^NSEvent *(NSEvent *event) {
        NSDictionary *keys = [setting(@"shortcuts") isKindOfClass:NSDictionary.class] ? setting(@"shortcuts") : nil;
        if (event.window != gPanel.container.window || ![gPanel keyboardInside]) return event;
        for (NSString *command in @[@"splice.open", @"splice.listen"]) {
            if (!FLMShortcutMatches(keys[command], event)) continue;
            if (!event.isARepeat) [command isEqual:@"splice.open"] ? openCommand() : listenCommand();
            return nil;
        }
        return event;
    }];
    // A click anywhere in FL outside the panel gives the keyboard back to FL: FL's views don't take it on a click, so
    // Space and FL's keys would still go to Splice's page (which hides the cursor while it has them). Anywhere: also in
    // FL's other windows, whose plug-in windows (MacVcl's VstWindow) pass the keys their plug-in leaves to the main
    // window, where Splice's page would get them. Windows that aren't FL's (the plug-in's own panels, AppKit's menus)
    // leave it.
    [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskLeftMouseDown | NSEventMaskRightMouseDown | NSEventMaskOtherMouseDown
                                          handler:^NSEvent *(NSEvent *event) {
        NSView *box = gPanel.container;
        Class form = NSClassFromString(@"CustomWindow"), plugin = NSClassFromString(@"VstWindow");  // MacVcl loads with FL's engine
        BOOL fl = (form && [event.window isKindOfClass:form]) || (plugin && [event.window isKindOfClass:plugin]);
        if (box && fl && [gPanel keyboardInside] &&
            (event.window != box.window || !NSPointInRect([box convertPoint:event.locationInWindow fromView:nil], box.bounds))) {
            [gPanel releaseKeyboard];
            FLMSPLFocusFL();
        }
        return event;
    }];
    FLMCommandRegister(@"splice.reload", @"Load Splice Sounds again", ^(int track) {
        unloadPlugin();
        load();
    });
    NSTimer *unloadTimer = [NSTimer timerWithTimeInterval:60 repeats:YES block:^(NSTimer *t) { unloadIfHiddenLong(); }];
    [NSRunLoop.mainRunLoop addTimer:unloadTimer forMode:NSRunLoopCommonModes];
    // Settings act at once (the tab's own on/off at the next start: FL has no call to remove a fixed tab).
    [center addObserverForName:FLMSettingsChanged object:nil queue:nil usingBlock:^(NSNotification *n) {
        NSString *key = n.object;
        if ([key isEqual:@"splice.tab_icon"]) {  // the mark's switch first, then FL's glyph and FL's refresh
            FLMSPLTabLogoSetOn(FLMSPLIconIsLogo(setting(key)));
            FLMSPLTabSetIcon(FLMSPLIconGlyph(setting(key)));
        }
        if ([key isEqual:@"splice.preview_volume"]) FLMSPLAudioSetGain([setting(key) doubleValue] / 100);
        if ([key isEqual:@"splice.own_width"]) FLMSPLTabSetOwnWidth([setting(key) boolValue]);
        if ([key isEqual:@"splice.unload_after"]) unloadIfHiddenLong();
        if ([key isEqual:@"splice.listener"]) {  // a new mode starts without the old one's reason to stay (tab mode asserts its own)
            gListen.on = NO;
            listenStep();
        }
    }];
    FLMMenuAddCommand(@"Splice Browser/Open Splice Browser", @"splice.open", nil);
    FLMMenuAddCommand(@"Splice Browser/Search with Sound", @"splice.listen", nil);
    FLMMenuAddCommand(@"Splice Browser/Reload Splice Sounds", @"splice.reload", nil);
    const char *dev = getenv("FLMODS_DEV");
    if (dev && !strcmp(dev, "1")) FLMSPLDevStart();
    return 0;
}
