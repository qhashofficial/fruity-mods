// The executor of planned operations (actions.h, FLMOpsRun): each op through FL's own functions; in dev runs three of
// them fall back to the FL script's command when FL's call failed.
#import "actions.h"
#import "derive.h"
#import "fpc.h"
#import "sync_core.h"
#import <Cocoa/Cocoa.h>
#import "anchors.h"
#import "bridge.h"
#import "fl_events.h"
#import "clip_render.h"
#import "fl_mixer.h"
#import "fl_native.h"
#import "fl_playlist.h"
#import "fl_undo.h"
#import "hooks.h"
#import "log.h"
#import "menu.h"
#import "plan.h"
#import "settings.h"
#import "unsync.h"

static int arg(NSDictionary *op, NSString *key) { return [op[key] intValue]; }

// What the running action's bus_route left alone (children that don't play to Master), for its closing hint.
static NSMutableArray<NSString *> *gNotes;

// bus_route / bus_unroute name the children they left alone.
static void noteSkipped(NSDictionary *op, NSDictionary *result) {
    NSArray *skipped = [result[@"skipped"] isKindOfClass:NSArray.class] ? result[@"skipped"] : @[];
    if (!skipped.count) return;
    BOOL one = skipped.count == 1, route = [op[@"op"] isEqual:@"bus_route"];
    NSString *note = [NSString stringWithFormat:@"mixer track%@ %@ %@: left as %@", one ? @"" : @"s", [skipped componentsJoinedByString:@", "],
                                                route ? (one ? @"doesn't play to Master" : @"don't play to Master")
                                                      : (one ? @"isn't on the bus" : @"aren't on the bus"),
                                                one ? @"it is" : @"they are"];
    FLMLog(@"ops: %@: %@", op[@"op"], note);
    if (route) [gNotes addObject:note];
}

static void attachPayload(NSString *what, dispatch_block_t undo, dispatch_block_t redo) {
    if (!FLMUndoPayload(undo, redo)) FLMLog(@"ops: %@ has no undo payload (FL's level isn't 0)", what);
}

// FL doesn't record mixer names and colors: the payload puts the old ones back. Names go into the strip's record only
// (FLMStripSetLook): FL's SetName would hand them on to linked channels and tracks.
static BOOL mixerName(int track, NSString *_Nullable name, NSNumber *_Nullable color) {
    NSString *oldName = FLMMixerName(track);
    NSNumber *oldColor = @(FLMMixerColor(track));
    if (!oldName || !FLMStripSetLook(track, name, color)) return NO;
    attachPayload(@"mx_name", ^{ FLMStripSetLook(track, name ? oldName : nil, color ? oldColor : nil); },
                  ^{ FLMStripSetLook(track, name, color); });
    return YES;
}

// FL records no Playlist name or color set this way: the payload puts the old ones back (an action's head entry, which
// snapshots the Playlist, would too; a follow riding on FL's entry has none).
static BOOL playlistName(int track, NSString *_Nullable name, NSNumber *_Nullable color) {
    const void *names[501];
    uint32_t colors[501];
    if (track < 1 || track > 500 || !FLMPlaylistLooks(names, colors)) return NO;
    NSString *oldName = name ? FLMFpcString(names[track]) : nil;
    NSNumber *oldColor = color ? @(colors[track]) : nil;
    if (!FLMPlaylistSetNameColor(track, name, color)) return NO;
    attachPayload(@"pl_name", ^{ FLMPlaylistSetNameColor(track, oldName, oldColor); }, ^{ FLMPlaylistSetNameColor(track, name, color); });
    return YES;
}

// FL's own route of an instrument track's channel moves its mixer track to the number, one history entry per step: the
// target is set without that move and without an entry, the payload sets it back.
static BOOL channelRoute(int channel, int mixer) {
    int old = FLMChannelMixer(channel);
    if (old < 0 || !FLMChannelSetMixer(channel, mixer)) return NO;
    attachPayload(@"channel_route", ^{ FLMChannelSetMixer(channel, old); }, ^{ FLMChannelSetMixer(channel, mixer); });
    return YES;
}

// FL doesn't record the mod's separator: the payload puts the old one back. Past the last insert there is no strip to
// set apart.
static BOOL mixerSeparator(int track, BOOL on) {
    int old = FLMMixerSeparator(track);
    if (old < 0) return track > FLMMixerLastInsert();
    if (!FLMMixerSetSeparator(track, on)) return NO;
    attachPayload(@"mx_separator", ^{ FLMMixerSetSeparator(track, old); }, ^{ FLMMixerSetSeparator(track, on); });
    return YES;
}

// FL's mixer insert moves the audio tracks' links along; its undo doesn't move them back: once FL has undone the insert
// they are put back as they were, and its redo gets them as they were after it.
static BOOL mixerInsert(int after) {
    NSDictionary *links0 = FLMPlaylistAudioLinks();
    if (FLMMixerInsertAfter(after) <= 0) return NO;
    NSDictionary *links1 = FLMPlaylistAudioLinks();
    if (![links0 isEqual:links1]) {
        FLMUndoAfterUndo(^{ FLMPlaylistSetAudioLinks(links0); });
        attachPayload(@"mx_insert_after links", ^{}, ^{ FLMPlaylistSetAudioLinks(links1); });
    }
    return YES;
}

// FL's grouped-with-above byte of first..last as FL's Group and Ungroup write it (the byte, then FL's layout); the
// action's head entry, which snapshots the Playlist, undoes it.
static BOOL playlistGrouped(int first, int last, BOOL on) {
    if (first < 1 || last < first || last > 500) return NO;
    for (int t = first; t <= last; t++)
        if (!FLMPlaylistSetGrouped(t, on)) return NO;
    FLMPlaylistRelayout();
    return YES;
}

// The native core's reorder: the Playlist rows through FL's swaps (the head entry's Playlist snapshot undoes them), the
// strips by FL's mixer permutation once (strips sfrom..sfrom+scount-1 to sto: the moved rows' own). The payload
// permutes the strips back with the inverse map: FL's own "mixer track map" undo entry inverts only the map of a strip
// delete, so it is never used here.
static BOOL reorder(int from, int count, int to, BOOL strips, NSNumber *_Nullable grouped, int sfrom, int scount, int sto) {
    if (!FLMPlaylistRotate(from, count, to)) return NO;
    if (grouped) {  // the byte FL's Group and Ungroup write, then FL's layout as they end
        FLMPlaylistSetGrouped(to, grouped.boolValue);
        FLMPlaylistRelayout();
    }
    int32_t map[502], inv[502];
    FLMRotationMap(sfrom, scount, sto, map);
    for (int t = 0; t < 502; t++) inv[map[t]] = t;
    if (strips && !FLMMixerPermute(map)) return NO;
    FLMClipRenderRefresh();  // FL's swaps renumbered the clips in place: while FL plays they follow now
    if (!strips) return YES;
    NSData *m = [NSData dataWithBytes:map length:sizeof map], *i = [NSData dataWithBytes:inv length:sizeof inv];
    attachPayload(@"reorder", ^{ FLMMixerPermute(i.bytes); }, ^{ FLMMixerPermute(m.bytes); });
    return YES;
}

// FL records its strip delete, but its undo brings the strip back with FL's default fader, pan and stereo separation:
// once FL has undone it they are put back as they were.
static BOOL mixerDelete(int strip) {
    NSMutableArray<NSNumber *> *raw = [NSMutableArray array];
    for (int p = 0; p < 3; p++) [raw addObject:@(FLMEventRaw(FLMEventMixer(strip, (FLMMixerParam)p)))];
    if (!FLMMixerDeleteAt(strip)) return NO;
    FLMUndoAfterUndo(^{
        for (int p = 0; p < 3; p++) FLMEventSetRaw(FLMEventMixer(strip, (FLMMixerParam)p), raw[(NSUInteger)p].intValue);
    });
    return YES;
}

static BOOL devRun(void) {
    const char *dev = getenv("FLMODS_DEV");
    return dev && strcmp(dev, "1") == 0;
}

// bus_route / bus_unroute: the children routed to Master go to the bus, or back; the ones left alone are noted.
static BOOL reroute(NSDictionary *op, BOOL toBus) {
    NSArray *skipped = FLMNativeReroute(op[@"children"], toBus ? 0 : arg(op, @"bus"), toBus ? arg(op, @"bus") : 0);
    if (skipped) noteSkipped(op, @{@"skipped": skipped});
    return skipped != nil;
}

// nil: done; else the error.
static NSString *runNative(NSDictionary *op) {
    NSString *name = op[@"op"], *mode = op[@"mode"];
    BOOL ok;
    if ([name isEqual:@"pl_insert_above"]) ok = FLMPlaylistInsertAbove(arg(op, @"track"));
    else if ([name isEqual:@"pl_grouped"]) ok = playlistGrouped(arg(op, @"first"), arg(op, @"last"), [op[@"on"] boolValue]);
    else if ([name isEqual:@"pl_delete"]) ok = FLMPlaylistDelete(arg(op, @"track"));
    else if ([name isEqual:@"pl_mode"] && [mode isEqual:@"audio"]) ok = FLMPlaylistSetModeAudio(arg(op, @"track"), arg(op, @"mixer"));
    else if ([name isEqual:@"pl_mode"] && [mode isEqual:@"instrument"]) ok = FLMPlaylistSetModeInstrument(arg(op, @"track"), arg(op, @"channel"));
    else if ([name isEqual:@"pl_mode"] && [mode isEqual:@"free"]) ok = FLMPlaylistSetModeFree(arg(op, @"track"));
    else if ([name isEqual:@"pl_mode"]) ok = NO;
    else if ([name isEqual:@"mx_insert_after"]) ok = mixerInsert(arg(op, @"track"));
    else if ([name isEqual:@"mx_name"]) ok = mixerName(arg(op, @"track"), op[@"name"], op[@"color"]);
    else if ([name isEqual:@"reorder"])
        ok = reorder(arg(op, @"from"), arg(op, @"count"), arg(op, @"to"), [op[@"strips"] boolValue], op[@"grouped"],
                     op[@"strip_from"] ? arg(op, @"strip_from") : arg(op, @"from"), op[@"strip_count"] ? arg(op, @"strip_count") : arg(op, @"count"),
                     op[@"strip_to"] ? arg(op, @"strip_to") : arg(op, @"to"));
    else if ([name isEqual:@"pl_unsync"]) ok = FLMUnsyncSet(arg(op, @"track"), [op[@"on"] boolValue]);
    else if ([name isEqual:@"mx_separator"]) ok = mixerSeparator(arg(op, @"track"), [op[@"on"] boolValue]);
    else if ([name isEqual:@"channel_route"]) ok = channelRoute(arg(op, @"channel"), arg(op, @"mixer"));
    // FL records the dock
    else if ([name isEqual:@"mx_dock"]) ok = FLMMixerDock(arg(op, @"track"), [op[@"side"] description]);
    else if ([name isEqual:@"bus_route"]) ok = reroute(op, YES);  // FL records each route
    else if ([name isEqual:@"bus_unroute"]) ok = reroute(op, NO);
    else if ([name isEqual:@"pl_name"]) ok = playlistName(arg(op, @"track"), op[@"name"], op[@"color"]);
    else if ([name isEqual:@"mx_delete_strip"]) {
        // A strip still needed is never deleted with its track (its track's own instruments don't count).
        NSString *needed = FLMStripNeeded(arg(op, @"track"), [op[@"own"] isKindOfClass:NSArray.class] ? op[@"own"] : @[],
                                          [NSSet setWithArray:[op[@"senders"] isKindOfClass:NSArray.class] ? op[@"senders"] : @[]]);
        if (needed) return [NSString stringWithFormat:@"mixer track %d is still needed: %@", arg(op, @"track"), needed];
        ok = mixerDelete(arg(op, @"track"));
    } else return [@"unknown op " stringByAppendingString:name ?: @"(none)"];
    return ok ? nil : [NSString stringWithFormat:@"%@ failed", name];
}

NSString *FLMStripNeeded(int strip, NSArray<NSNumber *> *own, NSSet<NSNumber *> *senders) {
    NSArray<NSNumber *> *from = FLMNativeInputs(strip);
    if (!from) return @"its sends can't be read";
    for (NSNumber *x in from)
        if (![senders containsObject:x]) return [NSString stringWithFormat:@"mixer track %@ sends into it", x];
    for (int c = 0; c < FLMChannelCount(); c++)  // automation clips (type 5) route no sound
        if (FLMChannelMixer(c) == strip && FLMChannelType(c) != 5 && ![own containsObject:@(c)]) return @"other instruments play through it";
    return FLMMixerLinked(strip) ? @"an audio track links it" : nil;
}

// The action's model before its ops (FLMOpsSetBase), for the derive op.
static FLMModel *gBase;

void FLMOpsSetBase(FLMModel *before) { gBase = before; }

// derive: the channel groups' routes, colors and separators after the ops before it, from the model before them.
static NSArray<NSDictionary *> *_Nullable deriveOps(NSDictionary *op) {
    FLMModel *now = FLMModelRead();
    if (!gBase || !now) return nil;
    NSMutableDictionary *settings = [FLMSettings.shared.all mutableCopy];
    settings[@"_default_track_color"] = @(FLMPlaylistDefaultColor());
    NSArray *orig = [op[@"orig"] isKindOfClass:NSArray.class] ? op[@"orig"] : nil;
    NSArray *ops = FLMDeriveGroups(gBase, now, orig, settings);
    FLMLog(@"ops: derive: %lu ops", (unsigned long)ops.count);
    gBase = now;  // a second derive in the same action starts from here
    return ops;
}

static void runFrom(NSArray<NSDictionary *> *ops, NSUInteger i, BOOL scriptRan, FLMDone done) {
    for (; i < ops.count; i++) {
        NSDictionary *op = ops[i];
        if ([op[@"op"] isEqual:@"derive"]) {  // its ops run in its place
            NSArray *more = deriveOps(op);
            if (!more) {
                done(@"derive: FL's Playlist can't be read");
                return;
            }
            NSMutableArray *rest = [more mutableCopy];
            [rest addObjectsFromArray:[ops subarrayWithRange:NSMakeRange(i + 1, ops.count - i - 1)]];
            runFrom(rest, 0, scriptRan, done);
            return;
        }
        NSString *error = runNative(op);
        if (!error) continue;
        // Dev only: a script command of the same name (pl_name is playlist_set) stands in, logged, when FL's own call
        // failed.
        BOOL fallback = devRun() && [@[@"bus_route", @"bus_unroute", @"pl_name"] containsObject:op[@"op"]];
        if (fallback) FLMLog(@"ops: %@ (native) failed: the script stands in (dev)", op[@"op"]);
        if (!fallback) {
            FLMLog(@"ops: %@ (op %lu of %lu)", error, (unsigned long)i + 1, (unsigned long)ops.count);
            done(error);
            return;
        }
        NSMutableDictionary *cmd = [op mutableCopy];
        [cmd removeObjectForKey:@"op"];
        cmd[@"cmd"] = [op[@"op"] isEqual:@"pl_name"] ? @"playlist_set" : op[@"op"];
        [FLMBridge.shared send:cmd reply:^(NSDictionary *r, NSString *e) {
            if (e) {
                FLMLog(@"ops: %@ failed: %@", op[@"op"], e);
                done([NSString stringWithFormat:@"%@: %@", op[@"op"], e]);
            } else {
                noteSkipped(op, r);
                runFrom(ops, i + 1, YES, done);
            }
        }];
        return;
    }
    if (!scriptRan) {
        done(nil);
        return;
    }
    // The reply comes after FL has handled every earlier script command.
    [FLMBridge.shared send:@{@"cmd": @"echo"} reply:^(NSDictionary *r, NSString *e) {
        done(e ? [@"echo: " stringByAppendingString:e] : nil);
    }];
}

void FLMOpsRun(NSArray<NSDictionary *> *ops, FLMDone done) {
    runFrom(ops, 0, NO, done);
}

NSArray<NSString *> *FLMOpsTakeNotes(void) {
    NSArray *notes = gNotes ?: @[];
    gNotes = [NSMutableArray array];
    return notes;
}

