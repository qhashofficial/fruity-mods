// The chain panel (chain_panel.h): FL's paint box under the Playlist's pattern picker, the track it shows, the slot
// values it reads natively from FL, and its dev commands.
#import "chain_panel.h"
#import <Cocoa/Cocoa.h>
#import <QuartzCore/QuartzCore.h>
#import "actions.h"
#import "anchors.h"
#import "project.h"
#import "chain_slots.h"
#import "chain_view.h"
#import "dev.h"
#import "fl_events.h"
#import "fl_geometry.h"
#import "fl_mixer.h"
#import "fl_native.h"
#import "fl_paint.h"
#import "fl_playlist.h"
#import "fl_slots.h"
#import "fl_theme.h"
#import "fl_undo.h"
#import "hooks.h"
#import "inline_hook.h"
#import "log.h"
#import "model.h"
#import "plan.h"
#import "settings.h"
#import "menu.h"
#import "commands.h"
#import "track_menu.h"
#import "sync_look.h"
#import "sync_mixer.h"

static BOOL gStarted;
static FLMChainView *gView;      // the panel's layout and paint
static FLMPaintBox *gBox;        // FL's paint box on the Playlist form it is painted in
static void *gBoxForm;           // the form it was made on
static NSIndexSet *gSelection;   // FL's track selection at the last check
static int gTrack;               // the Playlist track shown, 0 = none yet
static int gMixer = -1;          // its mixer channel, -1 = none (a message instead)
static BOOL gBusy, gStale;       // a refresh waits for the script / another one was asked for meanwhile
static NSString *gHidden = @"not placed yet";  // why the panel is out of sight, nil while it shows
static NSDictionary *gShown, *gMaster;  // the `mixer_track` results shown (with the mod's "mix"), for plugin names and knobs
static CGFloat gDevMaxHeight;    // dev: the panel no taller than this (a short picker column), 0 = off
static CGFloat gPlacedFor = -1;  // the panel's preferred height at FL's last layout
static int gDevStamp = -1;       // dev: FL's own switch of this row of its slot list painted into the panel at gDevStampAt
static NSPoint gDevStampAt;

// ---- the panel's place: the bottom of FL's pattern picker column ----

typedef void (*FormFn)(void *form);
typedef void (*SetBoundsFn)(void *control, int x, int y, int w, int h);
static FormFn gLayout;   // FL's layout of its event-editor forms, the Playlist's among them (FormResize runs it)
static BOOL gLayingOut;  // inside FL's layout
static NSRect gColumn;   // the picker column as FL placed it (form pixels), before the cut

static void *playlistForm(void) {
    void **form = FLMAnchor(@"playlist_form");
    return form ? *form : NULL;
}

static void hide(NSString *why) {
    [gBox setBounds:NSZeroRect];
    if (![why isEqual:gHidden]) FLMLogDebug(@"panel: out of sight (%@)", why);
    gHidden = why;
}

// After FL laid the Playlist out: the panel takes the bottom of the picker column, the picker and its scrollbar both
// shortened by as much as the picker reaches under it (FL's own relation between them holds), then FL's own range
// update counts the picker's rows in sight from its new height. All inside FL's layout: the panel moves with the form
// in the same frame.
static void placeBox(void *form) {
    NSDictionary<NSString *, NSNumber *> *f = FLMAnchorFields(@[@"playlist_picker", @"panel_vscrollbar", @"control_left", @"control_top",
                                                                @"control_width", @"control_height", @"control_set_bounds"]);
    FormFn range = FLMAnchor(@"picker_update_range");
    uint8_t *picker = f ? *(uint8_t **)((uint8_t *)form + f[@"playlist_picker"].integerValue) : NULL;
    uint8_t *bar = picker ? *(uint8_t **)(picker + f[@"panel_vscrollbar"].integerValue) : NULL;
    CGFloat k = FLMPaintScale(gBox.control);  // FL pixels per point (the header column's metrics)
    gPlacedFor = gView.preferredHeight;
    if (!gBox.control || !bar || !range || k <= 0) {
        hide(!gBox.control ? @"no paint box yet" : @"no picker column");
        return;
    }
#define FIELD(c, name) (*(int *)((c) + f[name].integerValue))
    int left = FIELD(picker, @"control_left"), right = FIELD(bar, @"control_left") + FIELD(bar, @"control_width");
    int top = FIELD(bar, @"control_top"), full = FIELD(bar, @"control_height");
    gColumn = NSMakeRect(left, top, right - left, full);
    if ((right - left) / k < 100 || full <= 0) {
        hide(@"picker column narrower than 100 pt");
        return;
    }
    CGFloat height = MIN(round(gView.preferredHeight * k), floor(full * 0.6));
    if (gDevMaxHeight > 0) height = MIN(height, round(gDevMaxHeight * k));
    int cut = top + full - (int)height, under = FIELD(picker, @"control_top") + FIELD(picker, @"control_height") - cut;
    if (under > 0 && under < FIELD(picker, @"control_height")) {
        uint8_t *controls[] = {picker, bar};
        for (int i = 0; i < 2; i++) {
            uint8_t *c = controls[i];
            SetBoundsFn bounds = *(SetBoundsFn *)(*(uint8_t **)c + f[@"control_set_bounds"].integerValue);
            bounds(c, FIELD(c, @"control_left"), FIELD(c, @"control_top"), FIELD(c, @"control_width"), FIELD(c, @"control_height") - under);
        }
        range(picker);
    }
#undef FIELD
    [gBox setBounds:NSMakeRect(left, cut, right - left, height)];
    gView.size = NSMakeSize((right - left) / k, height / k);
    if (gHidden) FLMLogDebug(@"panel: shown at %d,%d %dx%d px of the Playlist form", left, cut, right - left, (int)height);
    gHidden = nil;
}

static void layoutHook(void *form) {
    BOOL playlist = form && form == playlistForm(), outer = !gLayingOut;
    if (playlist) gLayingOut = YES;
    gLayout(form);
    if (!playlist || !outer) return;
    placeBox(form);
    gLayingOut = NO;
}

// A point of the panel (points, y down) on the screen (Cocoa's): where FL's menus for its parts go.
static NSPoint screenOf(NSPoint p) {
    NSView *view = FLMPlaylistFormView();
    FLMPlaylistGeometry *g = view ? FLMPlaylistGeometryRead() : nil;
    NSRect b = gBox.bounds;
    if (!g) return NSEvent.mouseLocation;
    CGFloat k = 1 / g.scale;
    NSRect at = FLMGeometryToWindow(NSMakeRect(NSMinX(b) + p.x * k, NSMinY(b) + p.y * k, 0, 0), g.scale, [view convertRect:view.bounds toView:nil]);
    return [view.window convertPointToScreen:at.origin];
}

// The panel's point (points, y down) at a screen point (Cocoa's) while the panel shows; NO off it.
static BOOL panelAt(NSPoint screen, NSPoint *at) {
    NSSize size = gView.size;
    if (!gBox.control || gHidden || NSHeight(gBox.bounds) <= 0) return NO;
    NSPoint a = screenOf(NSZeroPoint), b = screenOf(NSMakePoint(size.width, size.height));
    if (a.x == b.x || a.y == b.y) return NO;
    CGFloat x = (screen.x - a.x) / (b.x - a.x) * size.width, y = (screen.y - a.y) / (b.y - a.y) * size.height;
    if (x < 0 || y < 0 || x > size.width || y > size.height) return NO;
    *at = NSMakePoint(x, y);
    return YES;
}

// FL's paint box for the panel, owned by the Playlist form (FL frees it with the form; a new one when FL makes a new
// form).
static void makeBox(void *form) {
    NSInteger panel = FLMAnchorField(@"form_tracks_panel");
    void *headers = panel >= 0 ? *(void **)((uint8_t *)form + panel) : NULL;
    gBox = !headers ? nil : FLMPaintBoxNew(form, headers, ^(void *dib, int width, int height) {
        CGFloat k = FLMPaintScale(gBox.control);
        [gView paint:dib box:gBox.control pixels:k];
        void *own = gDevStamp >= 0 ? FLMSlotListControl(gDevStamp, YES) : NULL;
        if (own) FLMPaintControl(dib, own, (int)round(gDevStampAt.x * k), (int)round(gDevStampAt.y * k));
    }, ^(FLMPaintMouse kind, int button, uint32_t shift, int x, int y) {
        CGFloat k = FLMPaintScale(gBox.control);
        if (k > 0) [gView mouse:kind button:button shift:shift at:NSMakePoint(x / k, y / k)];
    });
    if (!gBox) FLMLog(@"panel: FL's paint box can't be made");
}

static void applySettings(void) {
    NSDictionary *s = FLMSettings.shared.all;
    gView.keepMaster = s[@"panel_keep_master"] ? [s[@"panel_keep_master"] boolValue] : YES;
    [gView setCollapsed:![s[@"chain_panel"] boolValue] abletonOn:[s[@"ableton_mode"] boolValue]];
}

static void refresh(void);

// ---- mix knobs ----

// A `mixer_track` result with, for every slot (FL draws a knob and a switch on empty slots too), its mix level, its
// switch and whether it is kept out of solo (FL's other LED glyph), read natively from FL's own event values.
static NSDictionary *withMix(NSDictionary *r) {
    NSArray *slots = r[@"slots"];
    if (![slots isKindOfClass:NSArray.class] || ![r[@"i"] isKindOfClass:NSNumber.class]) return r;
    int mixer = [r[@"i"] intValue];
    NSMutableArray *mix = [NSMutableArray array], *on = [NSMutableArray array], *locked = [NSMutableArray array];
    for (int k = 0; k < (int)slots.count; k++) {
        double v = FLMEventGet(FLMEventSlotMix(mixer, k));
        int raw = FLMEventRaw(FLMEventSlotOn(mixer, k));
        [mix addObject:v < 0 ? NSNull.null : @(v)];
        [on addObject:raw == INT_MIN ? NSNull.null : @(raw != 0)];
        [locked addObject:@(FLMSlotLocked(mixer, k))];
    }
    NSMutableDictionary *m = [r mutableCopy];
    m[@"mix"] = mix;
    m[@"on"] = on;
    m[@"locked"] = locked;
    return m;
}

// The knobs and LEDs follow FL (its own controls, the script, undo; FL applies a switch a moment after it is asked to):
// knob values read again, a knob redrawn only when its value changed; a switch or a lock that changed, or a strip whose
// slot count FL changed (its own "+", undo), reads the strip again.
static void mixValues(void) {
    if (!gView || gView.capturing) return;
    for (NSDictionary *r in @[gShown ?: @{}, gMaster ?: @{}]) {
        NSArray *slots = r[@"slots"], *on = r[@"on"], *locked = r[@"locked"];
        if (![slots isKindOfClass:NSArray.class] || ![r[@"i"] isKindOfClass:NSNumber.class]) continue;
        int mixer = [r[@"i"] intValue], count = FLMMixerSlotCount(mixer);
        BOOL changed = count > 0 && count != (int)slots.count;
        for (int k = 0; !changed && k < (int)on.count && k < (int)locked.count; k++) {
            int raw = FLMEventRaw(FLMEventSlotOn(mixer, k));
            changed = (raw != INT_MIN && [on[k] isKindOfClass:NSNumber.class] && [on[k] boolValue] != (raw != 0)) ||
                      FLMSlotLocked(mixer, k) != [locked[k] boolValue];
        }
        if (changed) {
            refresh();
            return;
        }
        NSString *prefix = r == gMaster ? @"master_" : @"";
        for (NSUInteger k = 0; k < slots.count; k++) {
            double v = FLMEventGet(FLMEventSlotMix(mixer, (int)k));
            if (v >= 0) [gView setMix:v part:[NSString stringWithFormat:@"%@mix%lu", prefix, (unsigned long)k]];
        }
    }
}

void FLMChainPanelPlace(void) {
    void *form = gStarted && gLayout && !gLayingOut ? playlistForm() : NULL;
    if (!form || (gBox && !gBox.control && form == gBoxForm)) return;  // FL destroyed that form (quitting): no new box on it
    if (!gBox.control) {
        gBoxForm = form;
        makeBox(form);
        gPlacedFor = -1;
    }
    if (gView.preferredHeight != gPlacedFor) layoutHook(form);  // FL lays the Playlist out, the panel's new height with it
    mixValues();  // the watcher's tick comes through here
}

BOOL FLMChainPanelActive(void) { return gStarted; }

// What the panel shows for a track that has no mixer channel of its own (by the model's `why`).
static NSString *messageFor(FLMTrack *t) {
    if ([t.why isEqual:@"multi"]) return @"Several instruments in this pattern: manual routing";
    if ([t.why isEqual:@"master"]) return @"Plays through Master";
    return @"No mixer channel (free track)";
}

// A mixer track with as many slots as FL shows on that strip (its "+" adds some), read natively.
static NSDictionary *mixerTrack(int mixer) { return FLMNativeMixerTrack(mixer, FLMMixerSlotCount(mixer)); }

// Asks the script for the shown channel and Master and shows them; one refresh at a time.
static void refresh(void) {
    if (!gView) return;
    if (gBusy) {
        gStale = YES;
        return;
    }
    FLMModel *m = gTrack > 0 ? FLMModelReadRecent() : nil;
    FLMTrack *t = [m track:gTrack];
    BOOL sync = [FLMSettings.shared.all[@"ableton_mode"] boolValue];
    int mixer = m ? FLMTrackStrip(m, gTrack, sync) : -1;  // Sync mode: track N is mixer track N, empty or not
    NSString *label = t ? FLMTrackLabel(t) : [NSString stringWithFormat:@"Track %d", gTrack];
    __block NSString *message = !gTrack ? @"Click a track to see its effects" : mixer >= 0 ? nil
                              : sync && t.unsync ? @"Unsync track: no mixer track of its own"
                              : sync ? [NSString stringWithFormat:@"Mixer track %d doesn't exist yet", FLMSyncRank(m, gTrack)]
                              : t ? messageFor(t) : @"No mixer channel (free track)";
    gBusy = YES;
    CFTimeInterval t0 = CACurrentMediaTime();
    int track = gTrack;
    __block NSDictionary *shown = gTrack ? @{@"name": label} : nil, *master;
    __block int waiting = mixer >= 0 ? 2 : 1;
    void (^arrived)(void) = ^{
        if (--waiting) return;
        gBusy = NO;
        gMixer = mixer;
        gShown = shown = message ? shown : withMix(shown);
        gMaster = master = master ? withMix(master) : nil;
        [gView showTrack:shown master:master message:message];
        FLMChainPanelPlace();  // Master's rows may have changed the height
        FLMLogDebug(@"panel: updated in %.0f ms (track %d, mixer %d)", (CACurrentMediaTime() - t0) * 1000, track, mixer);
        if (gStale) {
            gStale = NO;
            refresh();
        }
    };
    if (mixer >= 0)
        ^(NSDictionary *r) {
            if (!r) FLMLogDebug(@"panel: mixer_track %d unavailable", mixer);
            NSString *strip = r ? FLMSyncStripShownName(mixer) : nil;  // as FL's mixer shows it (Sync's names)
            if (strip) {
                NSMutableDictionary *named = [r mutableCopy];
                named[@"name"] = strip;
                r = named;
            }
            shown = r ?: @{@"i": @(mixer), @"name": label};
            if (!r) message = @"Mixer info unavailable";  // no slot rows: a click must never open FL's picker on a loaded slot
            arrived();
        }(mixerTrack(mixer));
    master = mixerTrack(0);
    arrived();
}

void FLMChainPanelFollow(int track) {
    if (track < 1 || track == gTrack) return;
    gTrack = track;
    refresh();
}

// After a click: the newly selected track (the topmost one), or the only selected one.
static void checkSelection(void) {
    NSIndexSet *selection = FLMPlaylistSelection();
    if (!selection) return;
    NSMutableIndexSet *added = [selection mutableCopy];
    if (gSelection) [added removeIndexes:gSelection];
    gSelection = selection;
    int track = added.count ? (int)added.firstIndex : selection.count == 1 ? (int)selection.firstIndex : 0;
    if (track > 0 && track != gTrack) FLMLogDebug(@"panel: selection checked (%lu selected, track %d)", (unsigned long)selection.count, track);
    FLMChainPanelFollow(track);
}

// ---- dev commands ----

// FL's views of every visible window, depth-first: MacVcl name, address, frame in window points (origin top left, as
// in snapshots), hidden, number of subviews.
static void viewTree(NSView *v, int depth, int maxDepth, CGFloat height, NSMutableArray *out) {
    NSRect f = [v convertRect:v.bounds toView:nil];
    [out addObject:@{@"d": @(depth), @"name": FLMControlName(v), @"cls": NSStringFromClass(v.class), @"ptr": [NSString stringWithFormat:@"%p", v],
                     @"f": @[@(round(NSMinX(f))), @(round(height - NSMaxY(f))), @(round(NSWidth(f))), @(round(NSHeight(f)))],
                     @"hidden": @(v.hidden), @"n": @(v.subviews.count)}];
    if (depth < maxDepth)
        for (NSView *s in v.subviews) viewTree(s, depth + 1, maxDepth, height, out);
}

static NSArray *rectJSON(NSRect r) { return @[@(NSMinX(r)), @(NSMinY(r)), @(NSWidth(r)), @(NSHeight(r))]; }

// A rectangle of the Playlist form (FL pixels) on the screen (Cocoa's, y up).
static NSRect formOnScreen(NSRect r) {
    NSView *view = FLMPlaylistFormView();
    FLMPlaylistGeometry *g = view ? FLMPlaylistGeometryRead() : nil;
    return g ? [view.window convertRectToScreen:FLMGeometryToWindow(r, g.scale, [view convertRect:view.bounds toView:nil])] : NSZeroRect;
}

static NSDictionary *panelState(void) {
    NSView *form = FLMPlaylistFormView();
    NSWindow *w = form.window;
    NSMutableArray *rows = [NSMutableArray array];
    NSArray *parts = [gView.parts sortedArrayUsingComparator:^NSComparisonResult(FLMChainPart *a, FLMChainPart *b) {
        if (NSMinY(a.frame) != NSMinY(b.frame)) return NSMinY(a.frame) < NSMinY(b.frame) ? NSOrderedAscending : NSOrderedDescending;
        return NSMinX(a.frame) < NSMinX(b.frame) ? NSOrderedAscending : NSOrderedDescending;
    }];
    for (FLMChainPart *p in parts)  // f: the part in the panel, points, origin top left
        [rows addObject:@{@"id": p.identifier ?: @"", @"text": p.text ?: @"", @"f": rectJSON(p.frame), @"locked": @(p.locked)}];
    // On screen: placed, and FL's Playlist form showing (FL hides its paint box with it).
    BOOL visible = gBox.control && !gHidden && NSHeight(gBox.bounds) > 0 && form.window.isVisible && !form.isHiddenOrHasHiddenAncestor;
    return @{
        @"visible": @(visible), @"hidden_because": gHidden ?: NSNull.null, @"native": @YES,
        @"collapsed": @(![FLMSettings.shared.all[@"chain_panel"] boolValue]),
        @"frame": visible ? rectJSON(formOnScreen(gBox.bounds)) : NSNull.null, @"box": gBox.control ? rectJSON(gBox.bounds) : NSNull.null,
        @"playlist_frame": w ? rectJSON([w convertRectToScreen:[form convertRect:form.bounds toView:nil]]) : NSNull.null,
        @"column": NSIsEmptyRect(gColumn) ? NSNull.null : rectJSON(formOnScreen(gColumn)),
        @"window": @(w.windowNumber), @"parent": @(w.windowNumber),
        @"track": @(gTrack), @"mixer": @(gMixer), @"slots": @(FLMMixerSlotCount(gMixer)), @"master_slots": @(FLMMixerSlotCount(0)),
        @"title": [gView part:@"title"].text ?: @"", @"message": [gView part:@"message"].text ?: NSNull.null, @"rows": rows,
        @"led_glyph": @[@(FLMPaintLedSample(YES)), @(FLMPaintLedSample(NO))],  // FL's LED's middle pixel, lit and off (dev checks)
        @"holding": @(gView.capturing), @"captured": @(FLMPaintCaptured(gBox.control)),  // a hold, and FL's capture on the box
        @"fl_mixer": @(FLMMixerCurrent()),  // FL's current mixer track (what its own slot list shows)
        @"editors": ({  // each slot's editor: 1 shown, 0 not, -1 unknown (dev checks)
            NSMutableArray *e = [NSMutableArray array];
            for (int k = 0; gMixer >= 0 && k < FLMMixerSlotCount(gMixer); k++) [e addObject:@(FLMSlotEditorShown(gMixer, k))];
            e;
        }),
    };
}

static void devStart(void) {
    FLMDevRegister(@"view_tree", ^(NSDictionary *a, FLMReply reply) {
        NSMutableArray *windows = [NSMutableArray array];
        for (NSWindow *w in NSApp.windows) {
            if (!w.visible || !w.contentView) continue;
            NSMutableArray *tree = [NSMutableArray array];
            viewTree(w.contentView, 0, a[@"depth"] ? [a[@"depth"] intValue] : 6, NSHeight(w.contentView.frame), tree);
            [windows addObject:@{@"number": @(w.windowNumber), @"title": w.title ?: @"", @"frame": rectJSON(w.frame), @"views": tree}];
        }
        reply(@{@"windows": windows, @"playlist": [NSString stringWithFormat:@"%p", FLMPlaylistFormView()]}, nil);
    });
    FLMDevRegister(@"panel", ^(NSDictionary *a, FLMReply reply) { reply(panelState(), nil); });
    // FL's pattern picker as FL holds it (FL pixels): its top and height, its scrollbar's top, height, max (TNumBar's
    // Max, the double at +0x6d8 that its SetMax writes) and position, and the panel's box. {"scroll": dy} first scrolls
    // it by dy through FL's own SetPosition of the scrollbar (as FL's scrolls do).
    FLMDevRegister(@"picker", ^(NSDictionary *a, FLMReply reply) {
        NSDictionary<NSString *, NSNumber *> *f = FLMAnchorFields(@[@"playlist_picker", @"panel_vscrollbar", @"control_top", @"control_height"]);
        int32_t (*position)(void *) = FLMAnchor(@"scrollbar_position");
        void (*setPosition)(double, void *, int32_t, int32_t) = FLMAnchor(@"scrollbar_set_position");
        uint8_t *form = playlistForm(), *picker = f && form ? *(uint8_t **)(form + f[@"playlist_picker"].integerValue) : NULL;
        uint8_t *bar = picker ? *(uint8_t **)(picker + f[@"panel_vscrollbar"].integerValue) : NULL;
        if (!bar || !position) {
            reply(nil, @"no picker");
            return;
        }
        if (a[@"scroll"] && setPosition) setPosition(position(bar) + [a[@"scroll"] doubleValue], bar, 1, 1);
        NSInteger top = f[@"control_top"].integerValue, height = f[@"control_height"].integerValue;
        reply(@{@"top": @(*(int *)(picker + top)), @"height": @(*(int *)(picker + height)), @"bar_top": @(*(int *)(bar + top)),
                @"bar_height": @(*(int *)(bar + height)), @"max": @(*(double *)(bar + 0x6d8)), @"position": @(position(bar)),
                @"cut": gBox.control ? @(NSMinY(gBox.bounds)) : @-1, @"hooked": @(gLayout != NULL)}, nil);
    });
    // Moves the Playlist's window by dx, dy (screen points, y up); the panel moves with FL's form.
    FLMDevRegister(@"window_move", ^(NSDictionary *a, FLMReply reply) {
        NSWindow *w = FLMPlaylistFormView().window;
        if (!w) {
            reply(nil, @"no Playlist window");
            return;
        }
        [w setFrameOrigin:NSMakePoint(NSMinX(w.frame) + [a[@"dx"] doubleValue], NSMinY(w.frame) + [a[@"dy"] doubleValue])];
        reply(panelState(), nil);
    });
    // Selects exactly that track through FL's own selection setter (the panel follows from inside it).
    FLMDevRegister(@"select_track", ^(NSDictionary *a, FLMReply reply) {
        if (!FLMPlaylistSelect([a[@"track"] intValue], [a[@"track"] intValue])) {
            reply(nil, @"FL's Playlist can't be read");
            return;
        }
        checkSelection();
        reply(@{@"track": @(gTrack)}, nil);
    });
    // Presses or hovers a part as the mouse does: {"slot": k, "master": bool} or {"part": identifier}.
    void (^act)(NSString *, NSString *, NSDictionary *, FLMReply) = ^(NSString *kind, NSString *what, NSDictionary *a, FLMReply reply) {
        NSString *name = a[@"part"] ?: [NSString stringWithFormat:@"%@%@%d", [a[@"master"] boolValue] ? @"master_" : @"", kind, [a[@"slot"] intValue]];
        FLMChainPart *part = [gView part:name];
        if (!part) {
            reply(nil, [@"no panel part " stringByAppendingString:name]);
            return;
        }
        if ([what isEqual:@"hover"]) {
            [gView mouse:FLMMouseLeave button:0 shift:0 at:NSZeroPoint];
            [gView mouse:FLMMouseMove button:0 shift:0 at:NSMakePoint(NSMidX(part.frame), NSMidY(part.frame))];
        } else if (![gView pressPart:name]) {
            reply(nil, [name stringByAppendingString:@" does nothing"]);
            return;
        }
        reply(@{@"part": name}, nil);
    };
    // A slot's dry/wet knob through the panel's own mouse handling: {"mixer" (0: Master's), "slot", "to" or "dy"
    // (points up), "steps", "fine", "reset"}; replies with the event's value afterwards.
    FLMDevRegister(@"mix_knob", ^(NSDictionary *a, FLMReply reply) {
        int mixer = [a[@"mixer"] intValue], slot = [a[@"slot"] intValue];
        NSString *name = [NSString stringWithFormat:@"%@mix%d", mixer == 0 ? @"master_" : @"", slot];
        FLMChainPart *knob = [gView part:name];
        if (!knob || (mixer != 0 && mixer != gMixer)) {
            reply(nil, [NSString stringWithFormat:@"no knob %@ on mixer %d (the panel shows %d)", name, mixer, gMixer]);
            return;
        }
        uint32_t event = FLMEventSlotMix(mixer, slot);
        BOOL fine = [a[@"fine"] boolValue], reset = [a[@"reset"] boolValue];
        uint32_t shift = (fine ? FLMShiftCommand : 0) | (reset ? FLMShiftDouble : 0);
        NSPoint c = NSMakePoint(NSMidX(knob.frame), NSMidY(knob.frame));
        double start = FLMEventGet(event);
        int steps = reset ? 0 : MAX([a[@"steps"] intValue], 0);
        CGFloat total = a[@"dy"] ? [a[@"dy"] doubleValue] : ([a[@"to"] doubleValue] - start) * (fine ? 2000 : 200);
        [gView mouse:FLMMouseDown button:0 shift:shift at:c];
        for (int i = 1; i <= steps; i++) [gView mouse:FLMMouseMove button:0 shift:shift at:NSMakePoint(c.x, c.y - total * i / steps)];
        [gView mouse:FLMMouseUp button:0 shift:shift at:NSMakePoint(c.x, c.y - (steps ? total : 0))];
        reply(@{@"value": @(FLMEventGet(event)), @"raw": @(FLMEventRaw(event)), @"event": @(event), @"label": [gView part:name].text ?: @""}, nil);
    });
    FLMDevRegister(@"panel_click", ^(NSDictionary *a, FLMReply reply) { act(@"slot", @"press", a, reply); });
    // The panel no taller than {"points"} (0: as FL's picker column allows), as in a short Playlist.
    FLMDevRegister(@"panel_max_height", ^(NSDictionary *a, FLMReply reply) {
        gDevMaxHeight = [a[@"points"] doubleValue];
        gPlacedFor = -1;
        FLMChainPanelPlace();
        reply(panelState(), nil);
    });
    // A plug-in into a slot by its FL database name or a preset file's full path: {"mixer", "slot", "name"}.
    FLMDevRegister(@"slot_insert", ^(NSDictionary *a, FLMReply reply) {
        NSString *why = FLMMixerInsertEffect([a[@"mixer"] intValue], [a[@"slot"] intValue], [NSString stringWithFormat:@"%@", a[@"name"]]);
        reply(why ? nil : @{}, why);
    });
    // FL's "+" under a list as the mouse presses it: {"master": bool, "button": 0 left, 1 right, 2 middle, "shift":
    // bool}.
    FLMDevRegister(@"panel_plus", ^(NSDictionary *a, FLMReply reply) {
        int mixer = [a[@"master"] boolValue] ? 0 : gMixer;
        FLMChainPart *plus = [gView part:[a[@"master"] boolValue] ? @"master_plus" : @"plus"];
        if (!plus || mixer < 0) {
            reply(nil, @"no + in the panel");
            return;
        }
        gView.onPlus(mixer, [a[@"button"] intValue], [a[@"shift"] boolValue], screenOf(NSMakePoint(NSMinX(plus.frame), NSMaxY(plus.frame))));
        reply(@{@"mixer": @(mixer), @"slots": @(FLMMixerSlotCount(mixer))}, nil);
    });
    FLMDevRegister(@"panel_toggle", ^(NSDictionary *a, FLMReply reply) { act(@"dot", @"press", a, reply); });
    // FL's mouse on a part as the paint box gets it: {"part", "kind": "click" (down and up) | "down" | "up" | "move" |
    // "wheel", "button" (0 left, 1 right, 2 middle), "shift" (fl_paint.h's bits), "dx", "dy" (points from the part's
    // centre), "delta" (a wheel's, 120 a notch)}. Replies the panel's state afterwards.
    FLMDevRegister(@"panel_mouse", ^(NSDictionary *a, FLMReply reply) {
        FLMChainPart *part = [gView part:[a[@"part"] description]];
        if (!part) {
            reply(nil, [NSString stringWithFormat:@"no panel part %@", a[@"part"]]);
            return;
        }
        NSString *kind = a[@"kind"] ?: @"click";
        int button = [a[@"button"] intValue];
        uint32_t shift = (uint32_t)[a[@"shift"] intValue];
        NSPoint p = NSMakePoint(NSMidX(part.frame) + [a[@"dx"] doubleValue], NSMidY(part.frame) + [a[@"dy"] doubleValue]);
        if ([kind isEqual:@"click"] || [kind isEqual:@"down"]) [gView mouse:FLMMouseDown button:button shift:shift at:p];
        if ([kind isEqual:@"move"]) [gView mouse:FLMMouseMove button:0 shift:shift at:p];
        if ([kind isEqual:@"click"] || [kind isEqual:@"up"]) [gView mouse:FLMMouseUp button:button shift:shift at:p];
        if ([kind isEqual:@"wheel"]) [gView mouse:FLMMouseWheel button:[a[@"delta"] intValue] shift:shift at:p];
        reply(panelState(), nil);
    });
    // Files dropped on the panel as a drag from FL's Browser ends there: {"files": [path, …], "mixer" (0: Master),
    // "slot" (-1: the strip's +)}; replies the hint the panel showed, if any.
    FLMDevRegister(@"panel_drop", ^(NSDictionary *a, FLMReply reply) {
        NSString *why = FLMChainSlotsDrop([a[@"mixer"] intValue], a[@"slot"] ? [a[@"slot"] intValue] : -1, a[@"files"] ?: @[]);
        reply(@{@"hint": why ?: NSNull.null}, nil);
    });
    FLMDevRegister(@"panel_hover", ^(NSDictionary *a, FLMReply reply) { act(@"slot", @"hover", a, reply); });
    // FL's own switch of row {"slot"} of its slot list (FL's current mixer track's) painted into the panel with its top
    // left at {"x", "y"} (points), for a pixel comparison with the panel's LED; slot -1 stops it.
    FLMDevRegister(@"panel_led_stamp", ^(NSDictionary *a, FLMReply reply) {
        gDevStamp = [a[@"slot"] intValue];
        gDevStampAt = NSMakePoint([a[@"x"] doubleValue], [a[@"y"] doubleValue]);
        [gBox invalidate];
        uint8_t *own = gDevStamp >= 0 ? FLMSlotListControl(gDevStamp, YES) : NULL;
        NSDictionary<NSString *, NSNumber *> *f = FLMAnchorFields(@[@"control_width", @"control_height"]);
        reply(own && f ? @{@"w": @(*(int *)(own + f[@"control_width"].integerValue)), @"h": @(*(int *)(own + f[@"control_height"].integerValue))} : @{}, nil);
    });
    // A drag of {"files"} over a part as FL's drag hooks hand it to the panel's zone: {"part", "phase": "over" |
    // "leave" | "done"}; replies the zone's answer and the panel's state.
    FLMDevRegister(@"panel_drag", ^(NSDictionary *a, FLMReply reply) {
        FLMChainPart *part = [gView part:[a[@"part"] description]];
        NSString *phase = a[@"phase"] ?: @"over";
        NSPoint at = part ? screenOf(NSMakePoint(NSMidX(part.frame), NSMidY(part.frame))) : NSZeroPoint;
        BOOL took = FLMChainSlotsZoneEvent([phase isEqual:@"done"] ? FLMDropDone : [phase isEqual:@"leave"] ? FLMDropLeave : FLMDropOver, at, a[@"files"]);
        NSMutableDictionary *r = [panelState() mutableCopy];
        r[@"took"] = @(took);
        reply(r, nil);
    });
}

static void makeView(void) {
    gView = [FLMChainView new];
    gView.onButton = ^(NSString *command) { FLMCommandRun(command, 0); };
    gView.onHint = ^(NSString *text) { FLMHint(text); };
    gView.screenPoint = ^NSPoint(NSPoint p) { return screenOf(p); };
    gView.onCapture = ^(BOOL on) { FLMPaintCapture(gBox.control, on); };  // a knob's or a row's drag goes on outside the box
    FLMChainSlotsWire(gView, ^{ refresh(); }, ^NSDictionary *(int mixer) { return mixer == 0 ? gMaster : gShown; }, ^BOOL(NSPoint screen, NSPoint *at) {
        return panelAt(screen, at);
    });
    gView.onDirty = ^{  // FL paints the box again in its next pass; a new height first lays the Playlist out
        [gBox invalidate];
        if (!gLayingOut && gView.preferredHeight != gPlacedFor) dispatch_async(dispatch_get_main_queue(), ^{ FLMChainPanelPlace(); });
    };
    applySettings();
    [gView showTrack:nil master:nil message:@"Click a track to see its effects"];
}

void FLMChainPanelStart(void) {
    gStarted = YES;
    FLMPaintStart();
    makeView();
    FLMTrackMenuOnPopup(^(int track) { FLMChainPanelFollow(track); });  // the chain panel shows the track the menu is for
    FLMHooksOnEngineLoaded(^{
        if (!FLMInlineHookAnchor(@"playlist_layout", (void *)layoutHook, (void **)&gLayout)) FLMLog(@"panel: FL's Playlist layout not hooked");
    });
    // Inside FL's own Playlist and mixer selection setters, once FL's returned: the panel takes the new track and
    // invalidates its box there, so FL paints it in the same pass as its header and mixer selection (FL may paint
    // before the run-loop turn ends). A track's mixer channel is read natively: cheap enough for FL's one call per
    // track of a range.
    FLMSyncSelectOnSetter(^{ checkSelection(); });
    devStart();
    FLMUndoOnTravel(^{ mixValues(); });
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    [center addObserverForName:FLMProjectOpened object:nil queue:nil usingBlock:^(NSNotification *n) {
        [gView cancel];  // a hold from before is over: its strip and slots are gone
        refresh();
    }];
    [center addObserverForName:FLMControlsDirty object:nil queue:nil usingBlock:^(NSNotification *n) { mixValues(); }];
    [center addObserverForName:FLMMixerDirty object:nil queue:nil usingBlock:^(NSNotification *n) {
        for (NSNumber *t in n.userInfo[@"tracks"])
            if (t.intValue == gMixer || t.intValue <= 0) {  // the shown channel, Master, or every track (-1)
                refresh();
                return;
            }
    }];
    // No AppKit before FL's main has made its own NSApplication subclass: the main queue runs after.
    dispatch_async(dispatch_get_main_queue(), ^{
        NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
        [center addObserverForName:FLMSettingsChanged object:nil queue:nil usingBlock:^(NSNotification *n) {
            // Sync switched (its button, shortcut, menu or setting): the panel collapses to its bar with it off and
            // opens with it on; its arrow still opens or collapses it by hand in either mode.
            if ([n.object isEqual:@"ableton_mode"])
                [FLMSettings.shared setSetting:FLMSettings.shared.all[@"ableton_mode"] forKey:@"chain_panel"];
            applySettings();
            FLMChainPanelPlace();
        }];
        [center addObserverForName:FLMThemeChanged object:nil queue:nil usingBlock:^(NSNotification *n) {
            [gView themeChanged];  // its colors in FL's theme
        }];
    });
}
