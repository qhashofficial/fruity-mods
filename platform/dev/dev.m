// The platform's dev commands (dev.h), FLMODS_DEV=1 only: undo, Playlist geometry, events, the mixer and FL's track
// functions for the development tools, and the test FL's closed links.
#import <mach/mach.h>
#import "clip_render.h"
#import "dev.h"
#import "hooks.h"
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import "anchors.h"
#import "fl_events.h"
#import "fl_geometry.h"
#import "fl_mixer.h"
#import "fl_native.h"
#import "fl_playlist.h"
#import "fl_undo.h"
#import "log.h"
#import "settings.h"

static NSMutableDictionary<NSString *, FLMDevHandler> *gCommands;

// ---- the test FL keeps links closed ----

static void dropped(NSURL *url) { FLMLog(@"dev: the dev instance keeps a link closed: %@", url.absoluteString); }

static void replace(Class cls, NSString *selector, id block) {
    Method m = class_getInstanceMethod(cls, NSSelectorFromString(selector));
    if (m) method_setImplementation(m, imp_implementationWithBlock(block));
}

BOOL FLMDevKeepLinksClosed(void) {
    NSDictionary *env = NSProcessInfo.processInfo.environment;
    Class ws = NSClassFromString(@"NSWorkspace");
    if (![env[@"FLMODS_DEV"] isEqual:@"1"] || ![env[@"FLMODS_INSTANCE"] isEqual:@"dev"] || !ws) return NO;
    NSError *cancelled = [NSError errorWithDomain:NSCocoaErrorDomain code:NSUserCancelledError userInfo:nil];
    replace(ws, @"openURL:", ^BOOL(id self, NSURL *url) {
        dropped(url);
        return NO;
    });
    replace(ws, @"openURL:configuration:completionHandler:", ^(id self, NSURL *url, id configuration, void (^done)(id, NSError *)) {
        dropped(url);
        if (done) done(nil, cancelled);
    });
    replace(ws, @"openURLs:withApplicationAtURL:configuration:completionHandler:",
            ^(id self, NSArray<NSURL *> *urls, NSURL *app, id configuration, void (^done)(id, NSError *)) {
                for (NSURL *url in urls) dropped(url);
                if (done) done(nil, cancelled);
            });
    replace(ws, @"openURLs:withAppBundleIdentifier:options:additionalEventParamDescriptor:launchIdentifiers:",
            ^BOOL(id self, NSArray<NSURL *> *urls, NSString *bundle, NSUInteger options, id descriptor, void *ids) {
                for (NSURL *url in urls) dropped(url);
                return NO;
            });
    return YES;
}

void FLMDevRegister(NSString *cmd, FLMDevHandler handler) {
    const char *dev = getenv("FLMODS_DEV");
    if (!dev || strcmp(dev, "1") != 0) return;
    if (!gCommands) gCommands = [NSMutableDictionary dictionary];
    gCommands[cmd] = [handler copy];
}

@implementation FLMDev

+ (FLMReply)mailbox:(NSMutableDictionary *)box {
    return [^(NSDictionary *result, NSString *error) {
        box[@"result"] = result ?: NSNull.null;
        box[@"error"] = error ?: NSNull.null;
        box[@"done"] = @YES;
    } copy];
}

+ (void)run:(NSDictionary *)cmd reply:(FLMReply)reply {
    NSString *name = [cmd[@"cmd"] isKindOfClass:NSString.class] ? cmd[@"cmd"] : @"(none)";
    FLMDevHandler handler = gCommands[name];
    if (!handler) {
        reply(nil, [@"unknown dev command: " stringByAppendingString:name]);
        return;
    }
    @try {
        handler(cmd, reply);
    } @catch (NSException *e) {  // a bad argument must not take FL down
        FLMLog(@"dev %@: %@", name, e.reason);
        reply(nil, [NSString stringWithFormat:@"%@: %@", e.name, e.reason]);
    }
}

@end

// ---- undo ----

typedef void (*UndoStepFn)(int64_t param, uint32_t flags);
typedef void (*GotoLevelFn)(void *mgr, int level);

// The undo core's dev test action: three FL entries in one group, plus a payload that only logs.
static void undoTest(void) {
    if (!FLMUndoBegin(@"Test", 0)) return;
    FLMPlaylistInsertAbove(41);
    FLMPlaylistGroupUnder(42, 43);
    FLMUndoPayload(^{ FLMLog(@"undo test: payload undo"); }, ^{ FLMLog(@"undo test: payload redo"); });
    FLMUndoEnd();
}

// Undo commands drive FL's own functions; while FL records they would only show its error box.
static BOOL refuseWhileRecording(FLMReply reply) {
    if (![FLMUndoState()[@"recording"] boolValue]) return NO;
    reply(nil, @"FL is recording");
    return YES;
}

// ---- Playlist geometry ----

// [x, y, w, h] in the window's points, origin top left (as view_tree gives them), or null for an empty rect.
static id topLeft(NSWindow *w, NSRect r) {
    if (NSIsEmptyRect(r)) return NSNull.null;
    CGFloat h = NSHeight(w.contentView.frame);
    return @[@(round(NSMinX(r) * 100) / 100), @(round((h - NSMaxY(r)) * 100) / 100), @(round(NSWidth(r) * 100) / 100),
             @(round(NSHeight(r) * 100) / 100)];
}

static NSDictionary *geometryJSON(FLMPlaylistGeometry *g) {
    NSMutableArray *tracks = [NSMutableArray array];
    for (NSNumber *t in g.visibleTracks) {
        NSRect mute = [g muteOfTrack:t.intValue];
        [tracks addObject:@{@"i": t, @"header": topLeft(g.window, [g headerOfTrack:t.intValue]),
                            @"mute": NSIsEmptyRect(mute) ? NSNull.null : topLeft(g.window, mute)}];
    }
    NSView *form = FLMPlaylistFormView();
    NSRect frame = g.window.frame;
    return @{@"window": @(g.window.windowNumber), @"window_frame": @[@(NSMinX(frame)), @(NSMinY(frame)), @(NSWidth(frame)), @(NSHeight(frame))],
             @"form": topLeft(g.window, [form convertRect:form.bounds toView:nil]), @"ruler": topLeft(g.window, g.ruler),
             @"headers": topLeft(g.window, g.headers), @"grid": topLeft(g.window, g.grid),
             @"strip": @(g.strip), @"points_per_tick": @(g.pointsPerTick), @"ppq": @(g.ppq), @"song_end": @(g.songEnd),
             @"scale": @(g.scale), @"x0": @([g xOfTick:0]), @"tracks": tracks,
             @"hide_collapsed": @(FLMAnchor(@"playlist_hide_collapsed") && *(uint8_t *)FLMAnchor(@"playlist_hide_collapsed"))};
}

// ---- events and the knob gesture ----

static NSDictionary *eventJSON(uint32_t event) {
    int min = 0, max = 0;
    BOOL ok = FLMEventRange(event, &min, &max);
    uint8_t *knobUndo = FLMAnchor(@"undo_knob_tweaks_option");
    return @{@"id": @(event), @"value": @(FLMEventGet(event)), @"raw": ok ? @(FLMEventRaw(event)) : NSNull.null,
             @"min": ok ? @(min) : NSNull.null, @"max": ok ? @(max) : NSNull.null,
             @"knob_undo": knobUndo ? @(*knobUndo) : NSNull.null};
}

// One Set per value, `pause` seconds apart, then End; replies with the event afterwards.
static void gestureSteps(NSArray *values, NSUInteger i, double pause, uint32_t event, FLMReply reply) {
    if (i == values.count) {
        FLMEventGestureEnd();
        reply(eventJSON(event), nil);
        return;
    }
    if (!FLMEventGestureSet([values[i] doubleValue])) {
        FLMEventGestureEnd();
        reply(nil, @"knob gesture: set refused");
        return;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((i + 1 < values.count ? pause : 0) * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{ gestureSteps(values, i + 1, pause, event, reply); });
}

static FLMMixerParam paramNamed(id p) {
    if ([p isEqual:@"pan"]) return FLMMixerPan;
    if ([p isEqual:@"stereo"]) return FLMMixerStereo;
    return [p isKindOfClass:NSNumber.class] ? (FLMMixerParam)[p intValue] : FLMMixerVolume;
}

// Runs `block` once no mod action is open or pending (checked every 20 ms, at most `tries` times).
static void whenIdle(int tries, dispatch_block_t block) {
    if (!FLMUndoBusy() || tries <= 0) {
        block();
        return;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ whenIdle(tries - 1, block); });
}

static void startDevStart(void);

// A second call returns at once (every service's Start is idempotent).
void FLMDevStart(void) {
    static BOOL started;
    if (started) return;
    started = YES;
    startDevStart();
}

static void startDevStart(void) {
    FLMDevRegister(@"clip_render", ^(NSDictionary *a, FLMReply reply) { reply(FLMClipRenderStats(), nil); });  // per-clip render counters
    FLMDevRegister(@"undo_state", ^(NSDictionary *a, FLMReply reply) {  // optional "names": how many entry names (16)
        NSMutableDictionary *s = [FLMUndoStateNames(a[@"names"] ? [a[@"names"] intValue] : 16) mutableCopy];
        s[@"busy"] = @(FLMUndoBusy());  // a step is done once no mod group is open or pending
        reply(s, nil);
    });
    FLMDevRegister(@"undo_step", ^(NSDictionary *a, FLMReply reply) {  // what Cmd+Z queues
        UndoStepFn step = FLMAnchor(@"undo_shortcut_step");
        if (!step) {
            reply(nil, @"anchor undo_shortcut_step unavailable");
            return;
        }
        if (refuseWhileRecording(reply)) return;
        step(-1, 1);
        reply(FLMUndoState(), nil);
    });
    FLMDevRegister(@"undo_goto", ^(NSDictionary *a, FLMReply reply) {  // what a History click does
        GotoLevelFn go = FLMAnchor(@"undo_goto_level");  // the hooked function
        void **mgr = FLMAnchor(@"undo_manager");
        if (!go || !mgr || !*mgr) {
            reply(nil, @"FL's undo history is unavailable");
            return;
        }
        if (refuseWhileRecording(reply)) return;
        go(*mgr, [a[@"level"] intValue]);
        reply(FLMUndoState(), nil);
    });
    // FL's own GotoLevel, past the platform's hook.
    FLMDevRegister(@"undo_goto_plain", ^(NSDictionary *a, FLMReply reply) {
        if (!FLMUndoGotoPlain([a[@"level"] intValue])) reply(nil, @"FL's undo history is unavailable");
        else reply(FLMUndoState(), nil);
    });
    FLMDevRegister(@"undo_test", ^(NSDictionary *a, FLMReply reply) {
        undoTest();
        reply(FLMUndoState(), nil);
    });

    // ---- Playlist geometry ----
    FLMDevRegister(@"pl_geometry", ^(NSDictionary *a, FLMReply reply) {
        CFTimeInterval t0 = CACurrentMediaTime();
        FLMPlaylistGeometry *g = FLMPlaylistGeometryRead();
        FLMLogDebug(@"geometry: read in %.2f ms", (CACurrentMediaTime() - t0) * 1000);
        if (g) reply(geometryJSON(g), nil);
        else reply(nil, @"no Playlist geometry (hidden, or an anchor missing)");
    });
    // FL's own vertical scroll of the Playlist by dy FL pixels (its scrollbar, as FL's scroll-to-clip does): a
    // synthetic scroll-wheel event can't be given to FL in-process (MacVcl asks it for an eventNumber, which AppKit
    // refuses).
    FLMDevRegister(@"pl_scroll", ^(NSDictionary *a, FLMReply reply) {
        int before = FLMPlaylistScrollBy(0);
        if (before == INT_MIN) {
            reply(nil, @"FL's Playlist scrollbar is unavailable");
            return;
        }
        reply(@{@"before": @(before), @"after": @(FLMPlaylistScrollBy([a[@"dy"] doubleValue]))}, nil);
    });
    // A Playlist track record as int32s (research: what FL's header paint caches there).
    FLMDevRegister(@"pl_record", ^(NSDictionary *a, FLMReply reply) {
        void *(*arrangement)(void) = FLMAnchor(@"playlist_current_arrangement");
        NSInteger base = FLMAnchorField(@"track_record_base"), stride = FLMAnchorField(@"playlist_track_stride");
        const uint8_t *arr = arrangement ? arrangement() : NULL;
        int track = [a[@"track"] intValue];
        if (!arr || base < 0 || stride <= 0 || track < 1 || track > 500) {
            reply(nil, @"no track record");
            return;
        }
        const int32_t *rec = (const int32_t *)(arr + base + track * stride);
        NSMutableArray *ints = [NSMutableArray array];
        for (NSInteger i = 0; i < stride / 4; i++) [ints addObject:@(rec[i])];
        reply(@{@"ints": ints}, nil);
    });
    FLMDevRegister(@"pl_expand", ^(NSDictionary *a, FLMReply reply) {
        if (!FLMPlaylistSetExpanded([a[@"track"] intValue], [a[@"expanded"] boolValue])) reply(nil, @"not a group's parent");
        else reply(@{}, nil);
    });
    // ---- events ----
    FLMDevRegister(@"event", ^(NSDictionary *a, FLMReply reply) {
        uint32_t event = a[@"id"] ? (uint32_t)[a[@"id"] longLongValue] : FLMEventMixer([a[@"mixer"] intValue], paramNamed(a[@"param"]));
        reply(eventJSON(event), nil);
    });
    // The open project's changes dropped: FL's own "project changed" flag cleared, so FL quits without asking to save.
    FLMDevRegister(@"discard_changes", ^(NSDictionary *a, FLMReply reply) {
        typedef void (*FlagFn)(int32_t flag);
        FlagFn changed = FLMAnchor(@"project_changed");
        if (!changed) {
            reply(nil, @"FL's changed flag is unavailable");
            return;
        }
        changed(0);
        reply(@{}, nil);
    });
    // Master's volume to its minimum without a history entry, so a test FL stays silent. 0x809D is REC_NoSaveUndo with
    // the update flags; 0x8011 would leave the value as it is.
    FLMDevRegister(@"mute", ^(NSDictionary *a, FLMReply reply) {
        typedef int32_t (*RecFn)(uint32_t event, int32_t value, uint32_t flags);
        RecFn rec = FLMAnchor(@"process_rec_event");
        uint32_t master = FLMEventMixer(0, FLMMixerVolume);
        int min, max;
        if (!rec || !FLMEventRange(master, &min, &max)) {
            reply(nil, @"Master's volume is unavailable");
            return;
        }
        rec(master, min, 0x809D);  // the flags FL's own knob undo restores values with
        // FL applies it a moment later: read it back then.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 200 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ reply(eventJSON(master), nil); });
    });
    FLMDevRegister(@"knob_gesture", ^(NSDictionary *a, FLMReply reply) {  // {"id"} or {"mixer", "param"}
        uint32_t event = a[@"id"] ? (uint32_t)[a[@"id"] longLongValue] : FLMEventMixer([a[@"mixer"] intValue], paramNamed(a[@"param"]));
        NSArray *values = [a[@"values"] isKindOfClass:NSArray.class] ? a[@"values"] : @[];
        if (!FLMEventGestureBegin(event)) {
            reply(nil, @"knob gesture: begin refused");
            return;
        }
        gestureSteps(values, 0, [a[@"pause_ms"] doubleValue] / 1000, event, reply);
    });
    // ---- settings, the mixer and channels ----
    FLMDevRegister(@"setting", ^(NSDictionary *a, FLMReply reply) {
        if (![a[@"key"] isKindOfClass:NSString.class] || !a[@"value"]) {
            reply(nil, @"setting needs key and value");
            return;
        }
        [FLMSettings.shared setSetting:a[@"value"] forKey:a[@"key"]];
        reply(FLMSettings.shared.all, nil);
    });
    // FL's own Move left/right on one strip (MoveSelected with a history entry, as its menu calls it): what the user
    // presses.
    FLMDevRegister(@"mixer_move", ^(NSDictionary *a, FLMReply reply) {
        uint64_t (*move)(int, int, int) = FLMAnchor(@"mixer_move_selected");
        if (!move || !FLMMixerSelectOnly([a[@"track"] intValue])) {
            reply(nil, @"mixer_move: unavailable");
            return;
        }
        move([a[@"direction"] intValue], 1, 1);
        reply(@{}, nil);
    });
    // Research: FL's mixer permutation (anchor mixer_permute) with the calls FL's MoveSelected makes around it, less
    // its selection logic. In order: mixer_ui_bracket(1); the current strip remapped (mixer_current_track);
    // mixer_permute(map, save_undo); playlist_caches(playlist_current_arrangement()); mixer_layout(form, 0xc);
    // mixer_strip_refresh(form, current); mixer_after_move(); mixer_changed(7, 0); mixer_after_move2();
    // mixer_ui_bracket(0). The raw offsets below are those anchors' in FL 26.2.0.5708 only, from the engine base that
    // mixer_move_selected gives. {"map": [new t <- old map[t]] for 0..501 (identity where missing), "save_undo"} ->
    // {"ms"}
    FLMDevRegister(@"mixer_permute", ^(NSDictionary *a, FLMReply reply) {
        uint8_t *move = FLMAnchor(@"mixer_move_selected");
        if (!move) {
            reply(nil, @"mixer_permute: no anchor");
            return;
        }
        uint8_t *base = move - 0x5728f0;
        static int32_t map[502];
        NSArray *m = [a[@"map"] isKindOfClass:NSArray.class] ? a[@"map"] : @[];
        for (int t = 0; t < 502; t++) map[t] = t < (int)m.count ? [m[t] intValue] : t;
        int32_t dst[502];
        for (int t = 0; t < 502; t++) dst[map[t]] = t;
        int *current = (int *)(base + 0x249c888);
        void *form = FLMFormInstance(@"TFXForm");
        CFTimeInterval t0 = CACurrentMediaTime();
        ((void (*)(int))(base + 0x57ee50))(1);
        int cur = *current >= 0 && *current < 502 ? dst[*current] : *current;
        ((void (*)(int32_t *, int))(base + 0x572480))(map, [a[@"save_undo"] boolValue] ? 1 : 0);
        *current = cur;
        ((void (*)(void *))(base + 0x21f080))(((void *(*)(void))(base + 0x21c6e0))());
        if (form) {
            ((void (*)(void *, int))(base + 0x56cb30))(form, 0xc);
            ((void (*)(void *, int))(base + 0x565f50))(form, cur);
        }
        ((void (*)(void))(base + 0x35c220))();
        ((void (*)(int, int))(base + 0x84cd70))(7, 0);
        ((void (*)(void))(base + 0x69ad90))();
        ((void (*)(int))(base + 0x57ee50))(0);
        reply(@{@"ms": @((CACurrentMediaTime() - t0) * 1000)}, nil);
    });
    // Research: FL's own Playlist track swap (anchor playlist_swap) on the current arrangement, the reference a
    // one-pass permutation is checked against; raw offsets as above. {"a", "b"} -> {"ms"}
    FLMDevRegister(@"playlist_swap", ^(NSDictionary *a, FLMReply reply) {
        uint8_t *base = (uint8_t *)FLMAnchor(@"mixer_move_selected") - 0x5728f0;
        void *arr = ((void *(*)(void))(base + 0x21c6e0))();
        CFTimeInterval t0 = CACurrentMediaTime();
        ((void (*)(void *, int, int))(base + 0x21f550))(arr, [a[@"a"] intValue], [a[@"b"] intValue]);
        reply(@{@"ms": @((CACurrentMediaTime() - t0) * 1000)}, nil);
    });
    FLMDevRegister(@"mixer_name", ^(NSDictionary *a, FLMReply reply) {
        int track = [a[@"track"] intValue];
        NSString *name = FLMMixerName(track);
        uint32_t color = FLMMixerColor(track);
        if (!name) {
            reply(nil, @"no such mixer track");
            return;
        }
        reply(@{@"name": name, @"color": color == FLMNoColor ? NSNull.null : @(color), @"last_insert": @(FLMMixerLastInsert()),
                @"separator": @(FLMMixerSeparator(track)),
                @"linked": @(FLMMixerLinked(track))}, nil);
    });
    FLMDevRegister(@"channel", ^(NSDictionary *a, FLMReply reply) {
        int c = [a[@"channel"] intValue];
        if (a[@"set"] && !FLMChannelSetMixer(c, [a[@"set"] intValue])) {  // FLMChannelSetMixer, no history entry
            reply(nil, @"channel: target not set");
            return;
        }
        reply(@{@"mixer": @(FLMChannelMixer(c)), @"type": @(FLMChannelType(c)), @"count": @(FLMChannelCount())}, nil);
    });

    // FL's own track functions; ungroup {first, last} and delete_track {track} through the track menu's
    // handlers as FL's menu calls them (hooked). Replies once no mod action is open or pending.
    FLMDevRegister(@"fl_op", ^(NSDictionary *a, FLMReply reply) {
        NSString *name = a[@"name"];
        int track = [a[@"track"] intValue];
        BOOL ok = [name isEqual:@"move_track_up"] ? FLMPlaylistMove(track, -1)
                : [name isEqual:@"move_track_down"] ? FLMPlaylistMove(track, 1)
                : [name isEqual:@"insert_track"] ? FLMPlaylistInsertAbove(track)
                : [name isEqual:@"ungroup"] ? FLMPlaylistMenuItem(@"ungroup", [a[@"first"] intValue], [a[@"last"] intValue])
                : [name isEqual:@"delete_track"] ? FLMPlaylistMenuItem(@"delete", track, track)
                : [name isEqual:@"split_pattern"] ? FLMPatternSplitByChannel([a[@"pattern"] intValue], a[@"options"] ? [a[@"options"] unsignedIntValue] : 1)
                                                    : NO;
        NSDictionary *result = @{@"error": ok ? NSNull.null : [NSString stringWithFormat:@"fl_op %@ %d failed", name, track]};
        whenIdle(50, ^{ reply(result, nil); });
    });
    FLMNativeDevStart();
}
