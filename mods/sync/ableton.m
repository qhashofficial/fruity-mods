// Sync mode's watcher (ableton.h): each pass compares FL's Playlist with the last baseline and follows FL's own changes
// (strips inserted or deleted, instruments routed, looks), mirrors the selection, and routes live while the mouse
// drags.
#import "ableton.h"
#import <Cocoa/Cocoa.h>
#import "actions.h"
#import "anchors.h"
#import "bridge.h"
#import "chain_panel.h"
#import "clip_render.h"
#import "derive.h"
#import "sync_core.h"
#import "header_panel.h"
#import "hooks.h"
#import "fl_mixer.h"
#import "fl_native.h"
#import "fl_playlist.h"
#import "fl_theme.h"
#import "fl_undo.h"
#import "log.h"
#import "pattern_sync.h"
#import "plan.h"
#import "settings.h"
#import "sync_look.h"
#import "menu.h"
#import "sync_mixer.h"
#import "unsync.h"

// The watcher polls at 4 Hz and also runs right after FL's history entries and mouse releases. Hooking FL's track
// operations would remove what lag remains, should it ever show.

static NSTimer *gTimer;
static FLMModel *gBaseline;         // the model at the end of the last pass (nil: take one next pass)
static BOOL gWasInSync;
static uint64_t gSerial;            // FL's newest entry at the baseline
static FLMWatchMark gMark;          // and what else the baseline was taken under
static uint64_t gCurrent;           // the entry at FL's level at the baseline
static NSArray<NSNumber *> *gTargets;  // every channel's mixer target at the baseline

static NSArray<NSNumber *> *readTargets(void) {
    NSMutableArray *out = [NSMutableArray array];
    for (int c = 0; c < FLMChannelCount(); c++) [out addObject:@(FLMChannelMixer(c))];
    return out;
}

static void putTargets(NSArray<NSNumber *> *targets) {
    for (int c = 0; c < (int)targets.count && c < FLMChannelCount(); c++)
        if (FLMChannelMixer(c) != targets[(NSUInteger)c].intValue) FLMChannelSetMixer(c, targets[(NSUInteger)c].intValue);
}

static BOOL gMouseDown;  // a left-button gesture FL is handling: its press seen, its release not yet
static BOOL gLive;       // channel targets set during it (livePass), no entry yet
static CFTimeInterval gLastMouse;  // its newest event
static uint64_t gLookedResets;     // the project-open look pass ran for this history reset
static NSMutableDictionary<NSNumber *, NSNumber *> *gHomes;  // channel -> the track it was placed on last (FLMChannelHomes)
static NSMutableDictionary<NSNumber *, NSNumber *> *gArrivals;  // placed on a track since the baseline: channel -> track

// What a track places: the one instrument of a single-instrument track, and the instruments of its sync patterns (an
// empty sync pattern's by FL's link: its clip has no notes).
static NSSet<NSNumber *> *placed(FLMTrack *_Nullable t) {
    NSMutableSet *s = [NSMutableSet setWithArray:t.syncInstruments ?: @[]];
    if (t.instruments.count == 1) [s addObjectsFromArray:t.instruments];
    return s;
}

// A channel that appeared on a track since the baseline was placed there last: that track wins it.
static void notePlacements(FLMModel *before, FLMModel *now) {
    if (!gHomes) gHomes = [NSMutableDictionary dictionary], gArrivals = [NSMutableDictionary dictionary];
    NSArray<NSNumber *> *orig = FLMPlanOrigins(FLMPlaylistStructure(NO));  // tracks FL inserted or deleted shift the others
    for (FLMTrack *t in now.tracks) {
        NSSet *was = placed([before track:orig[(NSUInteger)t.index - 1].intValue]);
        for (NSNumber *c in placed(t))
            if (![was containsObject:c]) gHomes[c] = gArrivals[c] = @(t.index);
    }
    for (NSNumber *c in gHomes.allKeys)
        if (![placed([now track:gHomes[c].intValue]) containsObject:c]) [gHomes removeObjectForKey:c];
    now.homeOverrides = gHomes;
}
static uint64_t gFollowedSerial;   // FL's newest entry when the last follow ended
static CFTimeInterval gFollowedAt;

static BOOL modeOn(void) { return [FLMSettings.shared.all[@"ableton_mode"] boolValue]; }

static BOOL recording(void) {
    int *n = FLMAnchor(@"recording_count");
    return n && *n != 0;
}

FLMWatchMark FLMAbletonMark(void) {
    return (FLMWatchMark){.travels = FLMUndoTravelCount(), .resets = FLMUndoResetCount(),
                          .arrangement = (uintptr_t)FLMPlaylistArrangement(), .entries = FLMUndoEntryCount(),
                          .onlyReset = FLMUndoOnlyReset(), .grouped = FLMUndoGroupedSince(gSerial)};
}

BOOL FLMAbletonMayFollow(FLMWatchMark base, FLMWatchMark now) {
    return base.travels == now.travels && base.resets == now.resets && base.arrangement == now.arrangement &&
           now.entries >= 1 && !now.onlyReset && !now.grouped;
}

// The selection follows whatever FL's history holds (a project just opened has only its reset entry): only an undo or
// redo, another project or arrangement, or a mod action's own selecting is no click of the user's.
static BOOL selectMayFollow(FLMWatchMark base, FLMWatchMark now) {
    return base.travels == now.travels && base.resets == now.resets && base.arrangement == now.arrangement && !now.grouped;
}

static void takeBaseline(FLMModel *_Nullable m) {
    if (m) m.homeOverrides = gHomes;
    [gArrivals removeAllObjects];
    gBaseline = m;
    gWasInSync = m ? FLMInSync(m) : NO;
    gSerial = FLMUndoNewestSerial();
    gCurrent = FLMUndoSerialAt(-1);
    gTargets = readTargets();
    gLive = NO;
    FLMPlaylistStructure(YES);  // FL's inserts and deletes count from here
    FLMMixerStructure(YES);
    gMark = FLMAbletonMark();
    FLMSyncLookTake();
    FLMSyncSelectTake();  // what a follow-up, undo or a mod action selected isn't the user's click
}

static NSArray<NSDictionary *> *routes(FLMModel *m) {
    FLMPlan *plan = FLMPlanRoute(m);
    if (plan.error) FLMLog(@"sync: %@", plan.error);
    return plan.ops;
}

// Strip numbers after the follow's strip ops: strips inserted push the later ones down (nil for any other op).
static NSDictionary *_Nullable shifted(NSDictionary *_Nullable byStrip, NSArray<NSDictionary *> *ops) {
    for (NSDictionary *op in ops) {
        if (![op[@"op"] isEqual:@"mx_insert_after"]) return nil;
        int k = [op[@"track"] intValue] + 1;
        NSMutableDictionary *next = [NSMutableDictionary dictionary];
        [byStrip enumerateKeysAndObjectsUsingBlock:^(NSNumber *x, id v, BOOL *stop) { next[@(x.intValue >= k ? x.intValue + 1 : x.intValue)] = v; }];
        byStrip = next;
    }
    return byStrip;
}

// FL changed which tracks are grouped under which (its own Group, its header's resize-drag grouping), rows not moved.
static BOOL groupsChanged(FLMModel *before, FLMModel *now) {
    for (int i = 1; i <= MAX((int)before.tracks.count, (int)now.tracks.count); i++)
        if (FLMGroupStrip(before, i) != FLMGroupStrip(now, i)) return YES;
    return NO;
}

// A project that followed Sync mode's rule follows it again after the user's change: strips inserted or deleted where
// Playlist tracks were (FLMPlanStrips), then the instrument of every owning track (FLMTrack.owner) routed to its number
// (never a name, never a strip moved). It rides on FL's entry for the change (FL may also have merged a quick Playlist
// move into its newest move entry), else it is a step of its own. YES when it runs: it takes the baseline when done (a
// route waits for the script).
static BOOL follow(FLMModel *before, FLMModel *now, BOOL flEntry) {
    BOOL moved = [FLMUndoNewestName() isEqual:@"move playlist track(s)"];
    // FL's Insert one and Delete always make an entry: a change without one is a move FL merged into an older entry.
    NSArray *changes = FLMPlaylistStructure(NO);  // FL's own inserts and deletes since the baseline: never a content diff
    NSArray *links = FLMPlanLinks(now).ops;  // FL's instrument-track link moves with its clips
    NSArray *strips = [links arrayByAddingObjectsFromArray:FLMPlanStrips(before, changes).ops];
    strips = [strips arrayByAddingObjectsFromArray:FLMPlanUnsyncKept(before, now, changes).ops];  // FL's track mode took a mark
    // FL's own strip inserts and deletes: the Playlist follows them.
    NSArray *mixer = changes.count ? @[] : FLMMixerStructure(NO);
    FLMPlan *rows = FLMPlanRows(before, mixer);
    if (rows.error) {  // a strip deleted whose track has clips: FL's delete is taken back
        BOOL undone = flEntry && FLMUndoNewestStep();
        FLMHint([@"Mods: Mixer track delete undone: " stringByAppendingString:rows.error]);
        FLMLog(@"sync: FL's strip delete %@: %@", undone ? @"undone" : @"NOT undone (no entry of FL's)", rows.error);
        takeBaseline(FLMModelRead());
        return YES;
    }
    if (mixer.count) changes = mixer;
    strips = [strips arrayByAddingObjectsFromArray:rows.ops];
    if (changes.count) FLMLog(@"sync: FL's own %@ since the baseline: %@", mixer.count ? @"strip changes" : @"track changes",
                              [[changes valueForKey:@"description"] componentsJoinedByString:@" "]);
    BOOL groups = !changes.count && groupsChanged(before, now);  // FL's own grouping (its header drag): no rows moved
    if (!strips.count && !groups && !routes(now).count && !gLive) return NO;
    // Then the channel groups kept whole (derive.h): routes, Group colors and separators of what FL's change moved in
    // or out. A sync pattern's instrument that arrived on an unnamed or plain-colored track gives it its name and a
    // color.
    for (NSNumber *c in gArrivals)
        if ([[now track:gArrivals[c].intValue].syncInstruments containsObject:c])
            strips = [strips arrayByAddingObjectsFromArray:FLMSyncLooksFor(now, gArrivals[c].intValue, c.intValue)];
    strips = [strips arrayByAddingObject:@{@"op": @"derive", @"orig": changes.count ? FLMPlanOrigins(changes) : NSNull.null}];
    // What FL changes right after its entry (its own posted messages: a Split's instrument tracks get their channel's
    // mixer track a moment later) is part of that change: the follow joins the previous one instead of becoming a step
    // of its own.
    BOOL aftermath = !flEntry && gFollowedSerial && FLMUndoNewestSerial() == gFollowedSerial && CACurrentMediaTime() - gFollowedAt < 1;
    BOOL ride = flEntry || moved || aftermath;
    // FL's one entry since the baseline (no move FL merges into older entries): FL's undo of it brings back neither the
    // channel targets it changed (its Split pattern) nor a strip's name or color, which FL never records. Once FL has
    // undone it the baseline's are put back; the strips FL named for its own reasons get theirs back now, and the
    // changed tracks' strips take their tracks' looks. A step of its own puts back what was there right before it.
    BOOL flOwn = flEntry && !moved && FLMUndoSerialAt(1) == gCurrent && gCurrent;
    NSArray *targets0 = flOwn || gLive ? gTargets : readTargets();  // a drag's live routes aren't the state before it
    id looks0 = flOwn ? FLMSyncLooksBaseline() : FLMSyncLooksNow();
    NSIndexSet *changed = flOwn ? FLMPlanChangedTracks(before, now, changes) : [NSIndexSet indexSet];
    if (!(ride ? FLMUndoJoinNewest() : FLMUndoBegin(@"Follow Playlist", 0))) return NO;
    BOOL restore = (flOwn || !ride) && FLMUndoAfterUndo(^{
        putTargets(targets0);
        FLMSyncLooksPut(looks0);
    });
    NSArray *first = [routes(now) filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"op == 'channel_route'"]];
    FLMLog(@"sync: following the Playlist%@ (%lu strips in or out, %lu routes%@%@)", ride ? @"" : @" (own step)", (unsigned long)strips.count,
           (unsigned long)first.count, first.count ? [NSString stringWithFormat:@", first channel %@ to %@", first[0][@"channel"], first[0][@"mixer"]] : @"",
           gLive ? @", live routes" : @"");
    NSDictionary *stray = flOwn ? FLMSyncLooksChanged(looks0) : nil;  // strips FL named or colored in its entry
    FLMOpsTakeNotes();
    FLMOpsSetBase(before);
    FLMOpsRun(strips, ^(NSString *e1) {
        FLMModel *m = e1 ? nil : FLMModelRead();
        m.homeOverrides = gHomes;
        FLMOpsRun(m ? routes(m) : @[], ^(NSString *e2) {
            // Once no instrument track's channel plays through them (FL would hand a strip's name on to it): FL's
            // strips get their looks back, past the strips the follow inserted, then the changed tracks' strips take
            // their tracks' looks.
            [shifted(stray, strips) enumerateKeysAndObjectsUsingBlock:^(NSNumber *x, NSArray *look, BOOL *stop) {
                FLMStripSetLook(x.intValue, look[0], look[1]);
            }];
            if (!e1 && !e2 && changed.count) FLMSyncLookStrips(FLMModelRead() ?: now, changed);
            FLMUndoEnd();  // on every path: an open group would block FL's undo
            if ([e1 containsString:@"is still needed"]) {  // FL deleted a track whose strip is still needed: taken back
                BOOL undone = FLMUndoNewestStep();
                FLMHint([NSString stringWithFormat:@"Mods: Delete undone: %@", [e1 substringFromIndex:[e1 rangeOfString:@"mixer track"].location]]);
                FLMLog(@"sync: FL's delete taken back%@: %@", undone ? @"" : @" (FL's undo refused it)", e1);
                takeBaseline(FLMModelRead());
                return;
            }
            if (restore) {  // redo: what the follow left, once FL and the payloads have redone everything
                NSArray *targets1 = readTargets();
                id looks1 = FLMSyncLooksNow();
                FLMModel *m1 = FLMModelRead();
                NSMutableDictionary *tracks1 = [NSMutableDictionary dictionary];  // FL's redo gives its instrument tracks other looks
                [changed enumerateIndexesUsingBlock:^(NSUInteger i, BOOL *stop) {
                    FLMTrack *t = [m1 track:(int)i];
                    if (t) tracks1[@(i)] = @[t.name, @(t.color)];
                }];
                FLMUndoPayload(^{}, ^{
                    putTargets(targets1);
                    FLMSyncLooksPut(looks1);
                    [tracks1 enumerateKeysAndObjectsUsingBlock:^(NSNumber *i, NSArray *look, BOOL *stop) {
                        FLMPlaylistSetNameColor(i.intValue, look[0], look[1]);
                    }];
                });
            }
            NSArray *notes = FLMOpsTakeNotes();  // after FL's own hints for the routes
            if (notes.count) FLMHint([@"Mods: " stringByAppendingString:[notes componentsJoinedByString:@"; "]]);
            NSString *error = e1 ?: e2 ?: (m ? nil : @"FL's Playlist can't be read");
            if (error) FLMLog(@"sync: following the Playlist stopped: %@", error);
            FLMModel *after = FLMModelRead();
            gFollowedSerial = FLMUndoNewestSerial();
            gFollowedAt = CACurrentMediaTime();
            if (after && !FLMInSync(after)) FLMLog(@"sync: still not following the rule; waiting for Sync");
            takeBaseline(after);
        });
    });
    return YES;
}

// While FL is stopped (a route change can't be heard then), each audio clip channel's target goes to the strip of the
// track its newest clip is on: the Channel rack shows the track the user placed it on. Never inside FL's own edit
// functions.
static void routeStopped(void) {
    if (!FLMClipRenderActive() || FLMNativePlaying() != 0) return;
    NSDictionary<NSNumber *, NSNumber *> *newest = FLMClipRenderNewestTracks();
    for (NSNumber *channel in newest) {
        int strip = FLMClipStrip(newest[channel].intValue, channel.intValue);
        if (strip > 0 && FLMChannelMixer(channel.intValue) != strip && FLMChannelSetMixer(channel.intValue, strip))
            FLMLog(@"sync: audio channel %@ on strip %d (FL stopped)", channel, strip);
    }
}

void FLMAbletonTick(void) {
    if (FLMQuitting()) return;  // FL frees its forms and records now
    FLMThemeRefresh();  // FL's theme colors for the mod's controls
    FLMChainPanelPlace();
    FLMHeaderPanelTick();
    if (!modeOn()) {
        gBaseline = nil;
        return;
    }
    routeStopped();
    if (gMouseDown && !NSEvent.pressedMouseButtons && CACurrentMediaTime() - gLastMouse > 5) gMouseDown = NO;  // its release never came
    if (FLMUndoBusy() || NSApp.modalWindow || NSEvent.pressedMouseButtons || gMouseDown || recording() || FLMMixerShiftPending()) return;
    FLMModel *m = FLMModelReadRecent();
    if (!m) return;
    if (m.mixedSyncPatterns.count) FLMSyncPatternsDemote(m);  // a sync pattern that got a second instrument: sync mode off
    // Just on, after undo/redo, another project (being) opened, another arrangement, or a mod action's own change:
    // nothing to follow.
    if (!gBaseline || !FLMAbletonMayFollow(gMark, FLMAbletonMark())) {
        if (gBaseline && selectMayFollow(gMark, FLMAbletonMark())) FLMSyncSelectPass(m);  // e.g. a project just opened
        FLMWatchMark mark = FLMAbletonMark();
        if (mark.resets != gMark.resets) [gHomes removeAllObjects];  // another project: its channels are others
        if (mark.onlyReset && mark.resets != gLookedResets) {  // a project just opened: its strips take their tracks' looks
            gLookedResets = mark.resets;
            FLMSyncLookAll(m, YES);
        }
        takeBaseline(m);
        return;
    }
    notePlacements(gBaseline, m);
    uint64_t serial = FLMUndoNewestSerial();
    BOOL flEntry = serial != 0 && serial != gSerial;  // FL made an entry since the last pass
    if (gLive && !flEntry) {  // a drag FL made nothing of (cancelled): its live routes go back
        putTargets(gTargets);
        gLive = NO;
    }
    FLMSyncSelectPass(m);
    NSArray *changes = FLMPlaylistStructure(NO);
    BOOL strips = gWasInSync && (FLMPlanStrips(gBaseline, changes).ops.count || FLMPlanLinks(m).ops.count || FLMMixerStructure(NO).count ||
                                 FLMPlanUnsyncKept(gBaseline, m, changes).ops.count);  // the follow-up moves strips with their looks
    BOOL groups = gWasInSync && !changes.count && groupsChanged(gBaseline, m);
    if (!strips) FLMSyncLookPass(gBaseline, flEntry);
    if (gWasInSync && (!FLMInSync(m) || strips || groups || gLive) && follow(gBaseline, m, flEntry)) return;
    takeBaseline(m);
}

// The timer runs while the mode is on or the chain panel needs placing. FL's mixer shows Playlist names while it's on.
// Sync just switched on: every strip takes its track's look as one step (looks crossed only with FL's rename entries
// while it was off). A project opened with Sync on gets the same at its first pass, without an entry.
static void lookAllStep(void) {
    FLMModel *m = FLMModelRead();
    if (!m || FLMUndoBusy() || !FLMSyncLookAll(m, NO)) return;
    if (FLMUndoOnlyReset()) {  // a project just opened, nothing done in it yet: as at opening, no entry
        FLMSyncLookAll(m, YES);
        return;
    }
    id before = FLMSyncLooksNow();
    if (!FLMUndoBegin(@"Sync mode on", 0)) return;
    FLMSyncLookAll(m, YES);
    id after = FLMSyncLooksNow();
    FLMUndoPayload(^{ FLMSyncLooksPut(before); }, ^{ FLMSyncLooksPut(after); });
    FLMUndoEnd();
}

// Sync mode's two rules, set while it is on: Playlist track N shows strip N (strip_rule.h), and a track's audio clips
// play on that strip (clip render). Sync's rule alone answers -1 for a track whose new channel FL put on the Master (a
// file dropped from the Browser): it counts such a track as unmanaged until its channel is routed, and Sync leaves
// audio clip channels' routes to the clips (FLMPlanSetAudioClipsPerClip), so the clip would play on the Master. The
// track's own strip, when it exists, is the answer then.
static void syncRules(BOOL on) {
    if (!on) {
        FLMTrackStripSetResolver(nil);
        FLMClipRenderSetTrackStrips(nil);
        return;
    }
    int (^resolver)(int) = ^int(int track) { return FLMTrackStrip(FLMModelReadRecent(), track, YES); };
    FLMTrackStripSetResolver(resolver);
    FLMClipRenderSetTrackStrips(^int(int track, BOOL hasClips) {  // an unsync track's clips play as FL routes them (-1)
        int strip = hasClips ? resolver(track) : -1, own = FLMUnsyncLiveRank(track);
        return strip > 0 ? strip : own >= 1 && own <= FLMMixerLastInsert() ? own : -1;
    });
}

static BOOL gModeWas, gStarted;

static void startOrStop(void) {
    if (!gStarted || modeOn() != gModeWas) syncRules(modeOn());
    if (modeOn() && !gModeWas && gStarted) lookAllStep();  // switched on (not FL's start)
    gModeWas = modeOn();
    gStarted = YES;
    BOOL wanted = (modeOn() || FLMChainPanelActive()) && !FLMQuitting();
    FLMMixerSetPlaylistNames(modeOn());
    FLMMarkBusesInSync(modeOn());
    if (!modeOn()) {
        gBaseline = nil;
        [gHomes removeAllObjects];
        FLMSyncForget();
    }
    if (wanted && !gTimer) {
        gTimer = [NSTimer scheduledTimerWithTimeInterval:0.25 repeats:YES block:^(NSTimer *t) { FLMAbletonTick(); }];
    } else if (!wanted && gTimer) {
        [gTimer invalidate];
        gTimer = nil;
    }
}

// Right after a click, not at the next tick: a click on a track header or a strip selects the other side at once.
static void selectionCheck(void) {
    if (!modeOn() || !gBaseline || FLMUndoBusy() || NSApp.modalWindow || recording() || !selectMayFollow(gMark, FLMAbletonMark()))
        return;  // the next tick takes a new baseline
    FLMModel *m = FLMModelReadRecent();
    if (m) FLMSyncSelectPass(m);
}

// While the user drags (clips, a header or strip selection): the selection mirrored with the watcher's pairs (no model
// read) and, when a clip changed lanes, its channel routed to its new track's strip without an entry, so playback and
// the meters follow before the drop. The drop's follow (FL's entry for the drag) puts the routes from before back on
// undo.
static void livePass(BOOL route) {
    if (!modeOn() || !gBaseline || FLMUndoBusy() || NSApp.modalWindow || recording()) return;
    CFTimeInterval t0 = CACurrentMediaTime();
    FLMWatchMark mark = FLMAbletonMark();
    if (selectMayFollow(gMark, mark)) FLMSyncSelectPass(gBaseline);
    unsigned long n = 0;
    FLMModel *m = route && gWasInSync && FLMAbletonMayFollow(gMark, mark) ? FLMModelRead() : nil;
    if (m) notePlacements(gBaseline, m);
    for (NSDictionary *op in m ? FLMPlanRoute(m).ops : @[])  // the whole Playlist read (about 1 ms) at up to 30 Hz
        if ([op[@"op"] isEqual:@"channel_route"] && FLMChannelSetMixer([op[@"channel"] intValue], [op[@"mixer"] intValue])) n++;
    // An instrument track's only clip dragged away: its channel plays on the track it went to already; FL's link moves
    // at the drop.
    for (NSDictionary *op in m ? FLMPlanLinks(m).ops : @[]) {
        int strip = op[@"channel"] ? FLMOwnStrip(m, [op[@"track"] intValue]) : -1;
        if (strip >= 1 && FLMChannelMixer([op[@"channel"] intValue]) != strip && FLMChannelSetMixer([op[@"channel"] intValue], strip)) n++;
    }
    gLive = gLive || n;
    if (n) FLMLog(@"sync: %lu channels routed live (%.2f ms)", n, (CACurrentMediaTime() - t0) * 1000);
    else FLMLogDebug(@"sync: live pass%@ %.2f ms", m ? @" with routes" : @"", (CACurrentMediaTime() - t0) * 1000);
}

static CFTimeInterval gLastSelect, gLastRoute;
static BOOL gTrailing;

// At most 60 passes a second (routes 30), and one 40 ms after the last event, with what FL made of it.
static void liveSoon(void) {
    CFTimeInterval now = CACurrentMediaTime();
    if (now - gLastSelect >= 1.0 / 60) {
        BOOL route = now - gLastRoute >= 1.0 / 30;
        gLastSelect = now;
        if (route) gLastRoute = now;
        dispatch_async(dispatch_get_main_queue(), ^{ livePass(route); });  // once FL has handled the event
    }
    if (gTrailing) return;
    gTrailing = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 40 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        gTrailing = NO;
        if (gMouseDown) livePass(YES);
    });
}

void FLMAbletonStart(void) {
    // Right after an undo or redo, before the user changes anything else: what is in sync now.
    FLMUndoOnTravel(^{
        if (modeOn()) takeBaseline(FLMModelRead());
    });
    FLMHooksOnEngineLoaded(^{  // after the platform's FLMClipRenderStart: audio clip channels route themselves per clip
        FLMPlanSetAudioClipsPerClip(FLMClipRenderActive());
    });
    FLMHooksOnEngineLoaded(^{  // with FL's anchors
        if (!FLMMixerStructureStart()) FLMLog(@"sync: FL's own strip inserts and deletes aren't seen: the Playlist won't follow them");
        // A strip FL deletes takes its track with it (the follow), so a track that isn't empty keeps its strip.
        FLMMixerStructureVeto(^NSString *(NSIndexSet *strips) {
            FLMModel *m = modeOn() ? FLMModelRead() : nil;
            if (!m) return nil;
            NSMutableArray *changes = [NSMutableArray array];
            [strips enumerateIndexesWithOptions:NSEnumerationReverse usingBlock:^(NSUInteger x, BOOL *stop) { [changes addObject:@[@"-", @(x)]]; }];
            NSString *error = FLMPlanRows(m, changes).error;
            if (error) FLMHint([@"Mods: Mixer track not deleted: " stringByAppendingString:error]);
            return error;
        });
        if (!FLMSyncSelectHook(^{  // a selection mirrored the moment FL's setter ran, with the watcher's pairs
                if (modeOn() && gBaseline && !FLMUndoBusy() && selectMayFollow(gMark, FLMAbletonMark())) FLMSyncSelectPass(gBaseline);
            }))
            FLMLog(@"sync: FL's selection setters not hooked; the selection follows on clicks and ticks");
    });
    FLMUndoOnEntry(^{  // FL's change followed right after its entry, not at the next tick
        if (modeOn()) FLMAbletonTick();
    });
    FLMSyncLookDevStart();
    dispatch_async(dispatch_get_main_queue(), ^{
        [NSNotificationCenter.defaultCenter addObserverForName:FLMSettingsChanged object:nil queue:nil
                                                    usingBlock:^(NSNotification *n) { startOrStop(); }];
        [NSNotificationCenter.defaultCenter addObserverForName:FLMFLQuits object:nil queue:nil usingBlock:^(NSNotification *n) {
            startOrStop();  // the tick stops: no read of FL's freed objects on the way out
            FLMLog(@"sync: FL quits: the watcher's tick stopped");
        }];
        NSEventMask mask = NSEventMaskLeftMouseDown | NSEventMaskLeftMouseDragged | NSEventMaskLeftMouseUp;
        [NSEvent addLocalMonitorForEventsMatchingMask:mask handler:^NSEvent *(NSEvent *event) {
            gLastMouse = CACurrentMediaTime();
            if (event.type != NSEventTypeLeftMouseUp) {
                gMouseDown = YES;
                liveSoon();
                return event;
            }
            dispatch_async(dispatch_get_main_queue(), ^{  // once FL has handled the release
                gMouseDown = NO;
                livePass(YES);
                selectionCheck();
                FLMAbletonTick();  // the drop's follow now, not at the next tick
            });
            return event;
        }];
        startOrStop();
    });
}
