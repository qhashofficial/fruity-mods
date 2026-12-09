// The ARA mod's session (ara_session.h): arming and binding, each instance's regions built from and following the
// Playlist, the deactivation window for region changes, and the teardown.
#import "ara_session.h"
#import <dlfcn.h>
#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>
#import "ara_fl.h"
#import "ara_vst3.h"
#import "anchors.h"
#import "inline_hook.h"
#import "log.h"
#import "settings.h"
#import "fl_playlist.h"
#import "fl_undo.h"
#import "strip_rule.h"
#import "clip_render.h"
#import "menu.h"
#import "fl_mixer.h"

@implementation FLMARAInstance
@end

static NSMutableArray<FLMARAInstance *> *gInstances;
static struct {
    int mixer, slot;  // mixer -1: wherever FL creates the plug-in (a project or state being loaded)
    CFAbsoluteTime since;
    BOOL automatic;  // armed by FL's own insert (a new plug-in on a slot), not by "Add ARA plug-in"
} gArmed = {-1, -1, 0, NO};
static NSIndexSet *gArmedTracks;  // a saved slot's tracks, or the track a menu asked for
static NSData *gArmedArchive;
static dispatch_source_t gTimer;

static void stopTimerIfIdle(void);
static void publishOwned(void);
static BOOL stageAtBind(FLMARAInstance *i, NSIndexSet *saved, NSString **why);

static void startTimer(void) {
    if (gTimer) return;
    gTimer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    dispatch_source_set_timer(gTimer, dispatch_time(DISPATCH_TIME_NOW, 0), 500 * NSEC_PER_MSEC, 50 * NSEC_PER_MSEC);
    dispatch_source_set_event_handler(gTimer, ^{ FLMARATick(); });
    dispatch_resume(gTimer);
}

NSArray<FLMARAInstance *> *FLMARAInstances(void) { return gInstances ? [gInstances copy] : @[]; }

static NSArray<NSNumber *> *indexes(NSIndexSet *set) {
    NSMutableArray *out = [NSMutableArray array];
    [set enumerateIndexesUsingBlock:^(NSUInteger t, BOOL *stop) { [out addObject:@(t)]; }];
    return out;
}

NSString *FLMARATracksText(NSIndexSet *tracks) {
    NSArray<NSNumber *> *list = indexes(tracks);
    if (list.count < 2) return [NSString stringWithFormat:@"track %@", list.firstObject ?: @0];
    NSString *head = [[list subarrayWithRange:NSMakeRange(0, list.count - 1)] componentsJoinedByString:@", "];
    return [NSString stringWithFormat:@"tracks %@ and %@", head, list.lastObject];
}

// The first slot's bound plug-in takes a strip's clips (`slot` -1: whichever slot); `except` doesn't count (it asks).
static FLMARAInstance *ownerOf(int mixer, int slot, FLMARAInstance *except) {
    FLMARAInstance *owner = nil;
    for (FLMARAInstance *i in gInstances)
        if (i != except && i.mixer == mixer && mixer > 0 && (!owner || i.slot < owner.slot)) owner = i;
    return owner && (slot < 0 || owner.slot < slot) ? owner : nil;
}

FLMARAInstance *FLMARAStripOwner(int mixer) { return ownerOf(mixer, -1, nil); }

NSDictionary *FLMARAArming(void) {
    return @{@"mixer": @(gArmed.mixer), @"slot": @(gArmed.slot), @"tracks": indexes(gArmedTracks ?: [NSIndexSet indexSet]),
             @"pending": @(FLMARAPending()), @"timer": @(gTimer != nil)};
}

void FLMARADisarm(NSString *why) {
    if (gArmed.slot < 0 && gArmed.mixer < 0 && !FLMARAPending()) return;
    FLMARASetPending(nil);
    FLMLog(@"ara: disarmed (%@)", why);
    gArmed.mixer = gArmed.slot = -1;
    gArmedTracks = nil;
    gArmed.automatic = NO;
    gArmedArchive = nil;
}

#pragma mark - teardown

static void unassign(FLMARAInstance *i) {
    for (NSNumber *t in indexes(i.document.tracks)) [i.document unassignTrack:t.intValue from:i.extension];
}

// The plug-in's renderer drops its regions: before the document goes while the plug-in may still live (FL's quit).
static void detach(FLMARAInstance *i) {
    if (i.format == FLMARAFormatAU) {  // the mod's window: out of render state (FL quits: it stays so), the regions dropped
        FLMARAWithGate(i.component, ^{ unassign(i); }, NULL);
        return;
    }
    FLMARASlot chain;
    if (i.mixer < 0 || !FLMARASlotAt(i.mixer, i.slot, &chain, NULL) || chain.component != i.component) return;
    FLMARAWithInactive(chain.hosted, ^{ unassign(i); });
}

static BOOL gPlaying;  // FL's song position moved at the last tick
static BOOL gDragging;   // the left button is down after a drag event (FL's drag: the plug-in waits for the drop)
static BOOL gImmediate;  // followed at FL's change itself (its history entry, undo or redo, a drag): no settling tick

// A document no instance renders from any more goes, with ARA for its factory; while FL plays it waits for FL to stop
// (the ARA SDK test plug-in's teardown of a document whose plug-in FL has just deleted during playback never returns).
static void destroyOrphans(void) {
    if (gPlaying) return;  // the next tick tries again (prune)
    for (FLMARADocument *d in [FLMARADocument all]) {
        BOOL used = NO;
        for (FLMARAInstance *i in gInstances) used |= i.document == d;
        if (used) continue;
        FLMLog(@"ara: no %s left: its document and ARA are torn down", d.factory->plugInName);
        [d destroy];
    }
}

// Instances whose plug-in left its slot (deleted, replaced, its project closed) are dropped; one never placed goes
// after 30 s.
static void prune(void) {
    for (FLMARAInstance *i in [gInstances copy]) {
        int mixer = -1, slot = -1;
        if (FLMARAFindComponent(i.component, &mixer, &slot)) {
            i.leaving = NO;
            if (i.mixer != mixer || i.slot != slot) FLMLog(@"ara: %@ is at mixer track %d slot %d", i.plugin, mixer, slot);
            i.mixer = mixer;
            i.slot = slot;
            continue;
        }
        if (i.leaving) continue;  // FL's dispose ends it (ara_au.m)
        if (i.mixer >= 0 && i.format == FLMARAFormatAU && FLMARAPlugAlive(i.component)) {
            // FL releases an AU later from its main loop (TGenericPlugin.Destroy, about 40 ms after its delete): its
            // clips are FL's again at once, its binding waits for FL's dispose of the unit, and nothing calls into it
            // meanwhile (no tracks, no selection, no window).
            FLMLog(@"ara: %@ left mixer track %d slot %d: its clips are FL's again, its binding waits for FL to dispose it", i.plugin,
                   i.mixer, i.slot);
            i.mixer = i.slot = -1;
            i.clips = nil;
            i.signature = nil;
            i.tracks = [NSIndexSet indexSet];
            i.selected = nil;
            i.leaving = YES;
            continue;
        }
        if (i.mixer < 0 && CFAbsoluteTimeGetCurrent() - i.born < 30) continue;
        if (i.format == FLMARAFormatAU && FLMARAPlugAlive(i.component)) {  // never placed in a slot, its unit alive: FL's dispose ends it
            FLMLog(@"ara: %@ was never in a mixer slot: its clips are FL's again, its binding waits for FL to dispose it", i.plugin);
            i.clips = nil;
            i.signature = nil;
            i.tracks = [NSIndexSet indexSet];
            i.selected = nil;
            i.leaving = YES;
            continue;
        }
        FLMLog(@"ara: %@ (mixer track %d slot %d) is gone: binding dropped", i.plugin, i.mixer, i.slot);
        [gInstances removeObject:i];
    }
    publishOwned();
    destroyOrphans();
}

static void teardownAtExit(void) {
    FLMARAGateQuit();  // a window's end leaves each plug-in out of render state
    for (FLMARAInstance *i in gInstances) detach(i);
    [gInstances removeAllObjects];
    gPlaying = NO;
    destroyOrphans();
}

#pragma mark - binding

static void bindArmed(void *component, FLMARAFormat format) {
    const FLMARAFormatOps *ops = FLMARAFormatGet(format);
    const ARAFactory *factory = ops ? ops->factory(component) : NULL;
    // Inside FL's load: no FL reads here. Instances FL terminated are gone already (terminate is wrapped), so a closed
    // project's documents are torn down before the new plug-in gets one.
    for (FLMARAInstance *i in [gInstances copy])
        if (i.component == component) [gInstances removeObject:i];  // a new plug-in where a dead one was
    dispatch_async(dispatch_get_main_queue(), ^{ destroyOrphans(); });  // never inside FL's load (see terminated)
    NSString *error = nil;
    FLMARADocument *document = factory ? [FLMARADocument documentForFactory:factory error:&error] : nil;
    const ARAPlugInExtensionInstance *extension = document ? ops->bind(component, document.controller) : NULL;
    if (!extension) {
        FLMLog(@"ara: binding %p failed: %@", component, error ?: @"the plug-in returned no extension");
        FLMHint([NSString stringWithFormat:@"ARA2 Support: %s couldn't be bound", factory ? factory->plugInName : "the plug-in"]);
    } else {
        static dispatch_once_t once;
        dispatch_once(&once, ^{ atexit(teardownAtExit); });  // runs before the plug-ins' own static destructors
        FLMARAInstance *instance = [FLMARAInstance new];
        instance.mixer = instance.slot = -1;
        instance.tracks = [NSIndexSet indexSet];
        instance.strip = gArmed.mixer;
        // Its empty sequence while no clip plays through it (Melodyne's editor crashes on a first region without one):
        // the track asked for, else Sync's track of the strip.
        instance.home = gArmedTracks.count ? (int)gArmedTracks.firstIndex
                        : gArmed.mixer > 0 && FLMTrackStripResolve(gArmed.mixer) == gArmed.mixer ? gArmed.mixer : 0;
        instance.component = component;
        instance.format = format;
        instance.extension = extension;
        instance.document = document;
        instance.restore = gArmedArchive;
        instance.born = CFAbsoluteTimeGetCurrent();
        instance.lastSong = -1;
        static int uids;
        instance.uid = ++uids;
        instance.plugin = [NSString stringWithFormat:@"%s %s (%s)", factory->plugInName, factory->version, ops->name];
        if (!ops->gateInstall(component)) FLMLog(@"ara: %@: no deactivation window of the mod's own (regions change by re-making it)", instance.plugin);
        if (!gInstances) gInstances = [NSMutableArray array];
        [gInstances addObject:instance];
        FLMLog(@"ara: bound %@ for %@ (component %p; playback renderer %p, editor renderer %p, editor view %p)", instance.plugin,
               gArmed.mixer > 0 ? [NSString stringWithFormat:@"mixer track %d", gArmed.mixer]
                                : [NSString stringWithFormat:@"a saved slot (%@)", FLMARATracksText(gArmedTracks ?: [NSIndexSet indexSet])],
               component, extension->playbackRendererRef, extension->editorRendererRef, extension->editorViewRef);
        NSString *why = nil;
        if (!stageAtBind(instance, gArmedTracks, &why)) FLMLog(@"ara: %@ couldn't be staged: %@", instance.plugin, why);
        if (factory->factoryID && !strncmp(factory->factoryID, "org.ara-audio.examples.", 23)) {
            // The SDK's examples count a render that comes during an edit and never uncount it (their next edit then
            // waits forever): every later edit of their document runs in the mod's own window, no render meanwhile.
            void *gated = component;
            document.guard = ^(void (^edit)(void)) {
                if (!FLMARAWithGate(gated, edit, NULL)) edit();
            };
        }
    }
    gArmed.mixer = gArmed.slot = -1;
    gArmedTracks = nil;
    gArmedArchive = nil;
}

// The clips a plug-in renders (its track's audio clips that became regions) are silent in FL's own voices, by clip,
// from FL's next audio block: the core's clip render path (FLMClipRenderOwn). A clip stays the plug-in's, wherever FL
// moves it, until its region has left the plug-in (published right after that change): its sound goes over from the
// plug-in to FL's own voice in one block, never both at once.
static void publishOwned(void) {
    NSMutableData *keys = [NSMutableData data];
    for (FLMARAInstance *i in gInstances)
        for (NSNumber *c in i.clips) {
            uint32_t key = c.unsignedIntValue;
            [keys appendBytes:&key length:sizeof key];
        }
    FLMClipRenderOwn(keys.bytes, (int)(keys.length / sizeof(uint32_t)));
}

static NSDictionary<NSNumber *, NSNumber *> *clipIDsOf(NSArray<FLMARARegionSpec *> *regions) {
    NSMutableDictionary *clips = [NSMutableDictionary dictionary];
    for (FLMARARegionSpec *r in regions) clips[@(r.clipID)] = @(r.track);
    return clips;
}

// FL disposed a plug-in off the main thread (ara_au.m): its instances go without a call into it.
static void gone(void *component) {
    for (FLMARAInstance *i in [gInstances copy])
        if (i.component == component) {
            FLMLog(@"ara: FL disposed %@ off the main thread: binding dropped", i.plugin);
            [gInstances removeObject:i];
        }
    publishOwned();
    dispatch_async(dispatch_get_main_queue(), ^{ destroyOrphans(); });
}

static void terminated(void *component) {
    FLMARAGateForget(component);
    for (FLMARAInstance *i in [gInstances copy]) {
        if (i.component != component) continue;
        unassign(i);  // terminated: inactive, its renderer still holds the regions
        FLMLog(@"ara: FL terminated %@ (mixer track %d slot %d): binding dropped", i.plugin, i.mixer, i.slot);
        [gInstances removeObject:i];
    }
    publishOwned();  // its clips are FL's again from the next block
    // Its document goes once FL's delete has returned: inside it (FL's lock held, the plug-in not yet released) the ARA
    // SDK test plug-in's document teardown waits forever while FL plays, and FL hangs re-making a plug-in then.
    dispatch_async(dispatch_get_main_queue(), ^{ destroyOrphans(); });
}

// A new plug-in in a mixer slot (FL's own load of the slot, not its undo or redo): the slot is armed for whatever FL
// creates there; the arming ends with FL's load.

static BOOL gDevNoBind;  // dev: the next insert stays a plain plug-in, as an older project's unbound one
void FLMARADevInsertUnbound(BOOL on) { gDevNoBind = on; }

static void slotLoading(int mixer, int slot) {
    if (gDevNoBind) {
        FLMLog(@"ara: mixer track %d slot %d: not armed (dev: an unbound plug-in)", mixer, slot);
        return;
    }
    if (mixer == 0) {  // no Playlist track plays through the Master: nothing to give the plug-in
        FLMLog(@"ara: mixer track 0 slot %d: not armed (the Master has no track)", slot);
        return;
    }
    if (FLMARAPending() && gArmed.mixer == mixer && gArmed.slot == slot) return;  // the same insert, armed already
    FLMARAInstance *owner = ownerOf(mixer, -1, nil);
    if (owner && owner.slot != slot) {  // a later ARA plug-in on the strip processes its audio as a plain plug-in
        FLMLog(@"ara: mixer track %d slot %d: not armed (%@ in slot %d takes the strip's clips)", mixer, slot, owner.plugin, owner.slot + 1);
        return;
    }
    if (FLMARAPending()) FLMARADisarm([NSString stringWithFormat:@"a newer insert on mixer track %d slot %d", mixer, slot]);
    NSString *error = nil;
    if (FLMARAArm(mixer, slot, nil, nil, &error)) gArmed.automatic = YES;
    else FLMLog(@"ara: mixer track %d slot %d: not armed: %@", mixer, slot, error);
}

// FL's load ended: an arming it didn't use was for a plug-in without ARA.
static void slotLoaded(int mixer, int slot) {
    if (!FLMARAPending() || gArmed.mixer != mixer || gArmed.slot != slot) return;
    FLMARASlot chain;
    if (!FLMARALoaderHooked() && FLMARASlotAt(mixer, slot, &chain, NULL) && chain.format == FLMARAFormatVST3 && chain.component &&
        FLMARAFormatGet(FLMARAFormatVST3)->factory(chain.component))
        FLMHint(@"ARA2 Support: FL's VST3 loader wasn't hooked when it loaded: restart FL with the mod");
    else if (chain.format == FLMARAFormatAU && chain.component && FLMARAFormatGet(FLMARAFormatAU)->factory(chain.component))
        FLMHint(@"ARA2 Support: that Audio Unit offers ARA but couldn't be bound: it loaded as a plain plug-in");
    else if (!gArmed.automatic) FLMHint(@"ARA2 Support: that plug-in isn't an ARA plug-in: it loaded as usual");
    FLMARADisarm([NSString stringWithFormat:@"mixer track %d slot %d got a plug-in without ARA", mixer, slot]);
}

// Hooked once FL's mixer exists (a few seconds after the engine loads, retried until it does).
static void hookRackLoadSoon(int tries) {
    if (FLMARAHookRackLoad(^(int mixer, int slot) { slotLoading(mixer, slot); }, ^(int mixer, int slot) { slotLoaded(mixer, slot); }) ||
        tries <= 0)
        return;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ hookRackLoadSoon(tries - 1); });
}

void FLMARAWatchInserts(void) {
    hookRackLoadSoon(30);
}

BOOL FLMARAArm(int mixer, int slot, NSIndexSet *tracks, NSData *archive, NSString **error) {
    if (!FLMARALoaderHooked())  // never patched late (FLMARAHookLoaderAtLoad): FL's threads may be in that code
        FLMLog(@"ara: FL's VST3 loader wasn't hooked when it loaded: only an Audio Unit can bind");
    FLMARASetTerminated(^(void *component) { terminated(component); });
    FLMARASetGone(^(void *component) { gone(component); });
    gArmed.mixer = mixer;
    gArmed.slot = slot;
    gArmedTracks = [tracks copy];
    gArmed.since = CFAbsoluteTimeGetCurrent();
    gArmedArchive = archive;
    FLMARASetPending(^(void *component, FLMARAFormat format) { bindArmed(component, format); });
    startTimer();
    FLMLog(@"ara: armed mixer track %d slot %d%@%@", mixer, slot, tracks.count ? [@" for " stringByAppendingString:FLMARATracksText(tracks)] : @"",
           archive ? @" (from a saved chunk)" : @"");
    return YES;
}

#pragma mark - the track's regions

static NSData *tempoMap(void) {
    double (*ticksToMs)(double, int32_t) = FLMAnchor(@"ara_ticks_to_ms");
    int32_t *ppq = FLMAnchor(@"ppq");
    double lastTick = 0;
    for (FLMARAInstance *i in gInstances)
        for (NSNumber *t in indexes(i.tracks)) lastTick = MAX(lastTick, FLMARATrackEndTicks(t.intValue));
    int quarters = ppq && *ppq > 0 ? MIN(100000, (int)ceil(lastTick / *ppq) + 16) : 0;
    if (!ticksToMs || quarters < 1) return nil;
    static int reach;  // tempo automation: the map grows in steps of 512 quarters and never shrinks (no update per clip move)
    quarters = MIN(100000, MAX(reach, (quarters + 511) / 512 * 512));
    reach = quarters;
    NSMutableData *map = [NSMutableData dataWithLength:(NSUInteger)(quarters + 1) * sizeof(ARAContentTempoEntry)];
    ARAContentTempoEntry *e = map.mutableBytes;
    BOOL steady = YES;
    for (int q = 0; q <= quarters; q++) {
        e[q] = (ARAContentTempoEntry){ticksToMs((double)q * *ppq, 1) / 1000.0, q};
        steady &= q < 2 || fabs((e[q].timePosition - e[q - 1].timePosition) - (e[1].timePosition - e[0].timePosition)) < 1e-9;
    }
    // One tempo all along: its two first entries (the plug-in goes on with the last tempo), so the map doesn't depend
    // on where the clips end: a clip moved in time leaves the musical context alone (Melodyne re-processes the whole
    // modification after each drag step when the map grows with the clip).
    if (steady) map.length = 2 * sizeof(ARAContentTempoEntry);
    return map;
}

static void updateTempo(FLMARAInstance *i, uint8_t *hosted) {
    int beats = 4, unit = 4;
    if (hosted) FLMARABarSignature(hosted, &beats, &unit);
    NSData *map = tempoMap();
    if (map) [i.document setTempoMap:map beatsPerBar:beats beatUnit:unit];
}

static NSDictionary<NSNumber *, NSArray<FLMARARegionSpec *> *> *byTrack(NSArray<FLMARARegionSpec *> *regions) {
    NSMutableDictionary<NSNumber *, NSMutableArray<FLMARARegionSpec *> *> *tracks = [NSMutableDictionary dictionary];
    for (FLMARARegionSpec *r in regions) {
        if (!tracks[@(r.track)]) tracks[@(r.track)] = [NSMutableArray array];
        [tracks[@(r.track)] addObject:r];
    }
    return tracks;
}

static NSIndexSet *keysOf(NSDictionary<NSNumber *, id> *tracks) {
    NSMutableIndexSet *keys = [NSMutableIndexSet indexSet];
    for (NSNumber *t in tracks) [keys addIndex:t.unsignedIntegerValue];
    return keys;
}

// Every sequence of the instance takes its track's regions (a track that left: none, until it is dropped; none at all:
// its home's empty sequence), the saved archive restored with the last of them, once every source is there (kept until
// regions come: a saved slot whose clips FL hasn't read yet).
static BOOL stage(FLMARAInstance *i, NSDictionary<NSNumber *, NSArray<FLMARARegionSpec *> *> *tracks, NSString **why) {
    NSMutableIndexSet *keys = [i.document.tracks mutableCopy];
    [keys addIndexes:keysOf(tracks)];
    if (!keys.count) [keys addIndex:(NSUInteger)i.home];
    for (NSUInteger t = keys.firstIndex; t != NSNotFound; t = [keys indexGreaterThanIndex:t]) {
        NSString *name = t ? [NSString stringWithFormat:@"Track %lu", (unsigned long)t] : @"No audio clips yet";
        if (![i.document stageTrack:(int)t name:name regions:tracks[@(t)] ?: @[] archive:t == keys.lastIndex ? i.restore : nil error:why])
            return NO;
    }
    if (tracks.count) i.restore = nil;
    return YES;
}

static int swapAll(FLMARAInstance *i) {
    int rendered = 0;
    for (NSNumber *t in indexes(i.document.tracks)) rendered = [i.document swapTrack:t.intValue on:i.extension];
    return rendered;
}

// Sequences of tracks that left it go once empty; its last one stays (its editor renderer is never without one).
// Run only while the plug-in is inactive (at its bind, in the mod's window): Melodyne 5.4.2 crashes destroying many
// regions, or an emptied sequence, while active and rendering (offline: ARA_GATE_MANY=270).
static BOOL anyLeft(FLMARAInstance *i) {
    NSMutableIndexSet *left = [i.document.tracks mutableCopy];
    [left removeIndexes:i.tracks];
    return left.count && i.document.tracks.count > 1;
}

static void dropLeft(FLMARAInstance *i) {
    for (NSNumber *t in indexes(i.document.tracks))
        if (![i.tracks containsIndex:t.unsignedIntegerValue] && i.document.tracks.count > 1) [i.document dropTrack:t.intValue from:i.extension];
}

static void retireAll(FLMARAInstance *i) {
    for (NSNumber *t in indexes(i.document.tracks)) [i.document retireTrack:t.intValue];
    dropLeft(i);
}

// What a plug-in on `strip` plays: none when it isn't the strip's first ARA plug-in (or isn't in a slot).
static NSArray<FLMARARegionSpec *> *stripRegions(FLMARAInstance *i, int mixer, int slot, NSString **why) {
    return mixer > 0 && !ownerOf(mixer, slot, i) ? FLMARAStripRegions(mixer, why) : @[];
}

// At bind time, inside the plug-in's initialize: FL hasn't activated it yet, so its renderer takes the regions without
// the lock and without a deactivation. Their sources read FL's frames in place, readable at once. A saved slot (no
// mixer track yet) takes its saved tracks' clips; the follow pass sets them right once it is in its slot.
static BOOL stageAtBind(FLMARAInstance *i, NSIndexSet *saved, NSString **why) {
    NSMutableArray<FLMARARegionSpec *> *regions = [NSMutableArray array];
    if (i.strip > 0) {
        NSArray<FLMARARegionSpec *> *r = stripRegions(i, i.strip, gArmed.slot, why);
        if (!r) return NO;
        [regions addObjectsFromArray:r];
    }
    for (NSNumber *t in i.strip > 0 ? nil : indexes(saved)) {
        NSArray<FLMARARegionSpec *> *r = FLMARATrackRegions(t.intValue, 0, why);
        if (!r) return NO;
        for (FLMARARegionSpec *x in r) x.track = t.intValue;
        [regions addObjectsFromArray:r];
    }
    NSDictionary *tracks = byTrack(regions);
    updateTempo(i, NULL);
    if (!stage(i, tracks, why)) return NO;
    int rendered = swapAll(i);
    i.tracks = keysOf(tracks);
    retireAll(i);
    i.signature = i.strip > 0 ? FLMARAStripSignature(i.strip) : @"";  // a saved slot: compared once it is in its slot
    i.clips = clipIDsOf(regions);
    publishOwned();
    FLMLog(@"ara: %@: %d regions given to %@ before FL activates it", rendered ? FLMARATracksText(i.tracks) : @"no track", rendered, i.plugin);
    NSString *name = @(i.document.factory->plugInName);  // "Melodyne edits the audio clips of tracks 3 and 5" (docs/guide/ara.md)
    NSString *note = rendered ? [NSString stringWithFormat:@"%@ edits the audio clips of %@", name, FLMARATracksText(i.tracks)]
                              : [NSString stringWithFormat:@"%@ is bound: audio clips that play through its mixer track join it", name];
    dispatch_async(dispatch_get_main_queue(), ^{ FLMARATell(note); });  // after FL's load; the note touches nothing of FL
    return YES;
}

// Regions added or removed on a plug-in whose renderer the mod doesn't change after activation (Melodyne crashes on
// such a change): FL makes it again in the same slot, and the new one gets the strip's regions at its bind, before FL
// activates it, with the old document's archive restored (by persistent IDs: edits of clips still there come back, a
// removed clip's are left out). Runs after this tick: FL's delete terminates the instance. The plug-in's own state
// goes over (FLMARAReinsert); the Fruity Wrapper's own settings start from the database preset.
static void reinsert(FLMARAInstance *i) {
    NSData *archive = [i.document archive] ?: i.restore;
    NSString *name = @(i.document.factory->plugInName);
    int mixer = i.mixer, slot = i.slot;
    FLMLog(@"ara: mixer track %d: regions added or removed: %@ in slot %d is made again with them (archive %lu bytes)", mixer, i.plugin,
           slot, (unsigned long)archive.length);
    dispatch_async(dispatch_get_main_queue(), ^{
        NSString *error = FLMARAReinsert(mixer, slot, name, archive);
        if (error) FLMLog(@"ara: %@ couldn't be made again: %@", name, error);
        FLMARATell(error ? [NSString stringWithFormat:@"%@ couldn't take mixer track %d's new clips: %@", name, mixer, error]
                         : [NSString stringWithFormat:@"%@ updated with mixer track %d's clips", name, mixer]);
    });
}

// Regions added or removed: the plug-in's renderer changes only while it is inactive, under its lock.
static BOOL rebuild(FLMARAInstance *i, NSDictionary<NSNumber *, NSArray<FLMARARegionSpec *> *> *tracks, NSString **why) {
    __block BOOL staged = NO;
    __block int rendered = 0;
    __block NSString *stageError = nil;
    double window = 0;
    // The mod's own deactivation window (FLMARAWithGate): FL's process calls answered with silence for its length.
    BOOL done = FLMARAWithGate(i.component, ^{
        NSString *e = nil;
        staged = stage(i, tracks, &e);
        stageError = e;
        if (!staged) return;
        rendered = swapAll(i);
        i.tracks = keysOf(tracks);
        retireAll(i);  // the old regions and emptied sequences destroyed while it is inactive
    }, &window);
    if (!done || !staged) {
        if (why) *why = done ? stageError : @"the plug-in didn't stop rendering";
        return NO;
    }
    FLMLog(@"ara: mixer track %d: %d regions of %@ in slot %d (plug-in inactive for %.1f ms, the mod's own window)", i.mixer, rendered,
           FLMARATracksText(i.tracks), i.slot, window);
    return YES;
}

// Sync moves a mixer track with its Playlist track a moment after FL moved the track (a track inserted, deleted or
// moved above it, their undo): the clips of one of the instance's tracks seen together on another track wait up to 2 s
// for its strip to follow before they leave it.
static BOOL waitForStrip(FLMARAInstance *i, NSArray<FLMARARegionSpec *> *regions) {
    NSMutableDictionary<NSNumber *, NSNumber *> *lost = [i.clips mutableCopy];
    [lost removeObjectsForKeys:clipIDsOf(regions).allKeys];
    NSDictionary<NSNumber *, NSNumber *> *now = lost.count && FLMTrackStripHasResolver() ? FLMARAClipTracks() : nil;
    NSSet *from = [NSSet setWithArray:lost.allValues], *to = [NSSet setWithArray:[now objectsForKeys:lost.allKeys notFoundMarker:@0]];
    // A whole track of it moved: every clip it had there left at once, all onto one other track.
    BOOL away = now && from.count == 1 && to.count == 1 && ![to containsObject:@0] && ![to isEqual:from] &&
                [i.clips allKeysForObject:from.anyObject].count == lost.count;
    if (!away) {
        i.movedAt = 0;
        return NO;
    }
    if (!i.movedAt) i.movedAt = CFAbsoluteTimeGetCurrent();
    return CFAbsoluteTimeGetCurrent() - i.movedAt <= 2;
}

// Its sequences look like their Playlist tracks (name and colour).
static void lookTracks(FLMARAInstance *i) {
    NSArray<NSDictionary *> *rows = i.tracks.count && i.signature ? FLMPlaylistTracks((int)i.tracks.lastIndex) : nil;
    NSMutableString *look = [NSMutableString string];
    for (NSNumber *t in rows ? indexes(i.tracks) : nil) {
        NSDictionary *row = t.unsignedIntegerValue <= rows.count ? rows[t.unsignedIntegerValue - 1] : nil;
        [look appendFormat:@"%@|%@|%@;", t, row[@"name"], row[@"color"]];
    }
    if (!rows || [look isEqual:i.look]) return;
    for (NSNumber *t in indexes(i.tracks)) {
        NSDictionary *row = t.unsignedIntegerValue <= rows.count ? rows[t.unsignedIntegerValue - 1] : nil;
        NSString *name = [row[@"name"] length] ? row[@"name"] : [NSString stringWithFormat:@"Track %@", t];
        [i.document lookTrack:t.intValue name:name color:[row[@"color"] unsignedIntValue]];
    }
    i.look = look;
}

// The instances follow the Playlist: a changed signature of their strip's clips is acted on once it stayed the same for
// one tick (FL's edits, undo and redo land in several steps), at once from FL's own edit functions. Moves, trims,
// offsets and clips onto another of its tracks change the regions in place, also during FL's drag (the plug-in shows
// the clip where it is held); regions added or removed wait for the drop and while FL plays (the song position moved
// since the last tick) go in through the mod's deactivation window.
static void follow(void) {
    BOOL seen = NO, anyPlaying = NO;  // FL plays when any plug-in's song position moved since the last tick
    for (FLMARAInstance *i in gInstances) {
        if (i.mixer < 0) continue;
        FLMARASlot chain;
        if (!FLMARASlotAt(i.mixer, i.slot, &chain, NULL) || chain.component != i.component) continue;
        int64_t song = [FLMARAHostedState(chain.hosted)[@"song_samples"] longLongValue];
        BOOL playing = i.lastSong >= 0 && song != i.lastSong;
        if (i.lastSong >= 0) seen = YES;
        anyPlaying |= playing;
        i.lastSong = song;
        if (!i.timed) {  // the first tick in a slot: the time signature FL gives the plug-in, the clips' routing
            FLMARASetPlaybackRate([FLMARAHostedState(chain.hosted)[@"fl_rate"] doubleValue]);
            updateTempo(i, chain.hosted);
            i.timed = YES;
        }
        lookTracks(i);
        // A sequence an in-place move emptied goes in a window of its own once FL stops (none while it renders).
        if (!gDragging && !playing && anyLeft(i)) FLMARAWithGate(i.component, ^{ dropLeft(i); }, NULL);
        int strip = ownerOf(i.mixer, i.slot, i) ? -1 : i.mixer;  // a later ARA plug-in on the strip takes none
        NSString *now = strip > 0 ? FLMARAStripSignature(strip) : @"none";
        if ([now isEqual:i.signature]) {
            i.pending = nil;
            continue;
        }
        BOOL settle = !gDragging && !gImmediate && ![now isEqual:i.pending];  // seen at a tick: wait one more
        i.pending = now;
        if (settle && !playing) continue;
        NSString *why = nil;
        NSArray<FLMARARegionSpec *> *regions = strip > 0 ? FLMARAStripRegions(strip, &why) : @[];
        if (!regions) {
            FLMLog(@"ara: mixer track %d can't be read: %@", i.mixer, why);
            i.signature = now;
            continue;
        }
        if (waitForStrip(i, regions)) continue;
        if (settle) {  // FL plays: regions whose clips left are silent now, in place
            int silenced = 0;
            for (NSNumber *t in indexes(i.document.tracks)) silenced += [i.document silenceTrack:t.intValue keeping:regions];
            if (silenced) {
                i.clips = clipIDsOf(regions);
                publishOwned();
                FLMLog(@"ara: mixer track %d: %d regions whose clips left it are silent now (FL plays)", i.mixer, silenced);
            }
            i.silenced += silenced;
            continue;
        }
        NSDictionary<NSNumber *, NSArray<FLMARARegionSpec *> *> *tracks = byTrack(regions);
        updateTempo(i, chain.hosted);
        [i.document refreshSources:regions];  // FL freed or replaced frames a source read: the new ones
        if ([i.document moveTracks:tracks on:i.extension]) {
            FLMARAGateRelocate(i.component);  // its renderer starts over before FL's next block: the moved regions play at once
            i.tracks = keysOf(tracks);
            FLMLog(@"ara: mixer track %d: %lu regions changed in place%@%@", i.mixer, (unsigned long)regions.count, gDragging ? @" (FL's drag)" : @"",
                   playing ? @" while FL plays" : @"");
        } else if (gDragging) {
            continue;  // regions added or removed during FL's drag: at the drop
        } else if (!getenv("FLMODS_ARA_REINSERT") && rebuild(i, tracks, &why)) {
            // Regions added or removed, also while FL plays: in the mod's own deactivation window (FL keeps calling a
            // plug-in's process even with its slot switched off, so a swap under FL's lock alone lets those calls in).
        } else if (playing) {
            // The window didn't open (a render didn't end): the change waits for FL to stop; clips gone are silent.
            if (!i.deferred) {
                FLMLog(@"ara: mixer track %d: regions added or removed while FL plays: %@: applied once it stops", i.mixer, why ?: @"");
                NSString *where = [NSString stringWithFormat:@"%@ on mixer track %d", @(i.document.factory->plugInName), i.mixer];
                FLMARATell(i.silenced ? [NSString stringWithFormat:@"%@ stops playing the clips that left now and is updated when FL stops", where]
                                      : [NSString stringWithFormat:@"New clips join %@ when FL stops", where]);
            }
            i.deferred = YES;
            continue;  // `pending` stays: the next tick tries again
        } else {
            reinsert(i);  // stopped and the window didn't open (or FLMODS_ARA_REINSERT, dev): FL makes the plug-in again
        }
        i.deferred = NO;
        i.silenced = 0;
        i.signature = now;
        i.pending = nil;
        i.clips = clipIDsOf(regions);
        i.look = nil;  // tracks that joined take their looks
        i.selected = nil;
    }
    if (seen) gPlaying = anyPlaying;  // a plug-in just made again has no history yet: the last answer stands
    publishOwned();
}

// What every bound plug-in declares (content-based fades take overlapping clips, time stretching FL's stretched clips;
// without them FL plays those clips itself), as other ARA hosts use a plug-in's declared transformations.
static void updateTransformations(void) {
    uint32_t all = gInstances.count ? UINT32_MAX : 0;
    BOOL convert = YES;  // the ARA SDK's example plug-ins render nothing for a source at another rate
    for (FLMARAInstance *i in gInstances) {
        all &= i.document.factory->supportedPlaybackTransformationFlags;
        const char *factoryID = i.document.factory->factoryID;
        if (factoryID && !strncmp(factoryID, "org.ara-audio.examples.", 23)) convert = NO;
    }
    FLMARASetRatesConverted(convert);
    if (all != FLMARATransformations()) FLMLog(@"ara: plug-in transformations in use: 0x%x", all);
    FLMARASetTransformations(all);
}

// FL's Playlist selection goes to the plug-ins' editor views: its selected tracks' sequences and their regions.
static void syncSelection(void) {
    NSIndexSet *selected = FLMPlaylistSelection();
    for (FLMARAInstance *i in gInstances) {
        NSIndexSet *now = [i.tracks indexesPassingTest:^BOOL(NSUInteger t, BOOL *stop) { return [selected containsIndex:t]; }];
        if ([now isEqual:i.selected ?: [NSIndexSet indexSet]]) continue;
        i.selected = now;
        if ([i.document selectTracks:indexes(now) on:i.extension])
            FLMLog(@"ara: %@ selected in %@'s editor view", now.count ? FLMARATracksText(now) : @"no track", i.plugin);
    }
}

// FL's clip edit followed in the same turn of the main run loop as FL's own function (the core's FLMClipRenderOnEdit):
// once FL's handler and its locks have returned, before FL takes the next event. The tick stays as the safety net.
void FLMARAFollowNow(void) {
    static BOOL queued;
    if (queued || !gInstances.count) return;
    queued = YES;
    CFTimeInterval edited = CACurrentMediaTime();
    // In the run loop mode FL runs now (its clip drag tracks the mouse in a loop of its own, where the main queue isn't
    // served): once FL's handler for this event has returned, before FL takes the next one.
    CFRunLoopRef main = CFRunLoopGetMain();
    CFStringRef mode = CFRunLoopCopyCurrentMode(main) ?: (CFStringRef)CFRetain(kCFRunLoopDefaultMode);
    // Also in the common modes: a block queued in FL's drag loop mode at the drop never runs once FL has left that loop
    // (the tick would follow 470-600 ms late).
    CFTypeRef modes[2] = {mode, kCFRunLoopCommonModes};
    CFArrayRef both = CFArrayCreate(NULL, modes, 2, &kCFTypeArrayCallBacks);
    CFRunLoopPerformBlock(main, both, ^{
        queued = NO;
        // Not under a modal window (FL's frames below it may hold its locks). FL's own clip drag runs an event-tracking
        // loop: its edits are followed there, between its drag steps.
        if (NSApp.modalWindow) return;
        gImmediate = YES;
        prune();
        follow();
        gImmediate = NO;
        FLMLogDebug(@"ara: followed FL's clip edit %.2f ms after it", (CACurrentMediaTime() - edited) * 1000);
    });
    CFRelease(both);
    CFRelease(mode);
    CFRunLoopWakeUp(main);
}

void FLMARAFollowFLChanges(void) {
    // While FL drags a clip the plug-in's regions follow it in place; regions added or removed wait for the drop.
    [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskLeftMouseDragged | NSEventMaskLeftMouseUp handler:^NSEvent *(NSEvent *event) {
        BOOL dropped = gDragging && event.type == NSEventTypeLeftMouseUp;
        gDragging = event.type == NSEventTypeLeftMouseDragged;
        if (dropped) FLMARAFollowNow();  // after FL's own handler of the release
        return event;
    }];
    // FL freed or replaced frames a source read (its reads give silence meanwhile): every track is read again.
    if (!FLMARAWatchSamples(^{
            for (FLMARAInstance *i in gInstances) i.signature = nil;
            FLMARAFollowNow();
        }))
        FLMLog(@"ara: FL's FreeData isn't hooked: a sample FL replaces while bound stays silent until the plug-in is made again");
    FLMClipRenderOnEdit(^{ FLMARAFollowNow(); });
}

// "Edit with" on a track, no strip rule: an audio clip FL put on the Master there (a sample dropped on the track) plays
// through the plug-in's mixer track, as FL routes a sample dropped on an audio track to its own; then it joins.
// Only while FL is stopped (a route change while FL plays is heard), and by the track number recorded at the insert.
static void routeHome(void) {
    NSDictionary<NSNumber *, NSSet<NSNumber *> *> *tracks = nil;
    for (FLMARAInstance *i in gPlaying || FLMTrackStripHasResolver() ? nil : gInstances) {
        if (i.home < 1 || i.mixer < 1 || ownerOf(i.mixer, i.slot, i)) continue;
        if (!tracks) tracks = FLMARAChannelTracks();
        for (NSNumber *c in tracks)
            if ([tracks[c] isEqual:[NSSet setWithObject:@(i.home)]] && FLMChannelMixer(c.intValue) == 0 && FLMChannelSetMixer(c.intValue, i.mixer))
                FLMLog(@"ara: channel %@'s clips on track %d play through mixer track %d (%@) now", c, i.home, i.mixer, i.plugin);
    }
}

void FLMARATick(void) {
    FLMARAGateRepair();
    for (FLMARADocument *d in [FLMARADocument all]) [d idle];  // ARA asks hosts to call this periodically, outside edits
    if (FLMARAFLBusy()) return;  // FL's nested loops drain the main queue too
    updateTransformations();
    syncSelection();
    if (gArmed.mixer >= 0 && gArmed.slot >= 0 && CFAbsoluteTimeGetCurrent() - gArmed.since > 300) FLMARADisarm(@"nothing picked in 5 minutes");
    prune();
    follow();
    routeHome();
    stopTimerIfIdle();
}

static void stopTimerIfIdle(void) {
    if (gTimer && !gInstances.count && gArmed.slot < 0 && !FLMARAPending()) {
        dispatch_source_cancel(gTimer);
        gTimer = nil;
    }
}

NSData *FLMARAArchiveForWrapper(void *wrapper, NSIndexSet **tracks) {
    for (FLMARAInstance *i in gInstances) {
        FLMARASlot chain;
        if (i.mixer < 0 || !FLMARASlotAt(i.mixer, i.slot, &chain, NULL) || chain.plug != wrapper || chain.component != i.component) continue;
        NSData *archive = i.restore ?: [i.document archive];  // not built yet: what it was loaded with
        if (!archive) FLMLog(@"ara: %@ couldn't archive its sources: saved without its edits", i.plugin);
        *tracks = i.tracks;
        return archive ?: [NSData data];
    }
    return nil;
}
