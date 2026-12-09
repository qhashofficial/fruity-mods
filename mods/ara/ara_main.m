// The ARA mod's entry point and what the user and the dev channel reach: "Add ARA plug-in" in the Mods menu and FL's
// track menu, the saved state wired to the session, the dev commands.
#import "paths.h"
#import "ara.h"
#import <AppKit/AppKit.h>
#import <mach/mach.h>
#import <dlfcn.h>
#import <stdatomic.h>
#import <mach/mach_time.h>
#import "ara_fl.h"
#import "ara_session.h"
#import "ara_state.h"
#import "ara_vst3.h"
#import "ara_dev.h"
#import "ara_au.h"
#import "ara_plug.h"
#import "ara_db.h"
#import "anchors.h"
#import "fl_native.h"
#import "clip_render.h"
#import "dev.h"
#import "fl_mixer.h"
#import "fl_playlist.h"
#import "fl_undo.h"
#import "fpc.h"
#import "log.h"
#import "settings.h"
#import "hooks.h"
#import "menu.h"
#import "strip_rule.h"
#import "track_menu.h"

static void tell(NSString *text) { FLMARATell(text); }

static NSIndexSet *one(int track) { return track > 0 ? [NSIndexSet indexSetWithIndex:(NSUInteger)track] : nil; }

// The first ARA plug-in of a strip takes its clips; another one there would play nothing (a bound renderer without
// regions answers with silence). nil, or why not.
static NSString *stripTaken(int strip) {
    FLMARAInstance *owner = strip > 0 ? FLMARAStripOwner(strip) : nil;
    return owner ? [NSString stringWithFormat:@"%@ in slot %d of mixer track %d already edits the audio clips that play through it",
                                              owner.plugin, owner.slot + 1, strip]
                 : nil;
}

// FL's own insert path (as ilmcp.addEffect: the plugin database's preset, FL's "insert effect plugin" entry, the
// rack's load); nil, or why not.
static NSString *insertPlugin(int mixer, int slot, NSString *name, NSString **file);
static BOOL gNoHistory;  // the delete and insert leave no entry in FL's history (the automatic re-insert)
static NSString *deleteInSlot(int mixer, int slot, NSString *preset);

// The track's strip: a feature's rule (Sync: strip N), else the mixer track its audio clips play through, else (no
// clips yet) a mixer track nothing plays through. -1 with `why`.
static int stripFor(int track, NSString **why) {
    int strip = FLMTrackStripResolve(track);
    if (strip > 0) return strip;
    // A mod owns the track-to-strip rule (Sync mode) and has no strip for this track yet: a free mixer track would
    // play elsewhere than the rule says, so none is picked.
    if (FLMTrackStripHasResolver()) {
        *why = [NSString stringWithFormat:@"Track %d has no mixer track of its own yet (Sync mode): FL's mixer needs a track %d first, "
                                          @"then add ARA again", track, track];
        return -1;
    }
    NSString *clips = nil;
    BOOL changed = NO;  // a clip FL pitches or stretches must keep its own mixer track: the plug-in's plays only regions
    NSDictionary<NSNumber *, NSSet<NSNumber *> *> *tracksOf = FLMARAChannelTracks();
    NSSet<NSNumber *> *overlapping = FLMARAOverlapChannels(track);
    for (NSNumber *c in tracksOf)
        changed |= [tracksOf[c] containsObject:@(track)] && (FLMARAChannelProcessing(c.intValue) != nil || [overlapping containsObject:c]);
    if (!changed && (strip = FLMARATrackStrip(track, &clips)) >= 0) {
        if (strip == 0) *why = [NSString stringWithFormat:@"Track %d plays through the Master: route its audio to a mixer track first", track];
        return strip > 0 ? strip : -1;
    }
    if (clips && ![clips hasSuffix:@"has no audio clips"]) {
        *why = clips;
        return -1;
    }
    if ((strip = FLMARAFreeStrip()) > 0) return strip;
    strip = FLMMixerInsertAfter(FLMMixerLastInsert());  // every mixer track in use: FL's own new one at the end
    if (strip < 1) *why = @"No free mixer track for it, and FL made no new one";
    return strip;
}

// "Add ARA: <name>": the plug-in goes straight into the first free slot of the track's strip through FL's own insert,
// after FL's menu has closed and outside any modal loop, armed so it binds to the track (no audio clips yet: they
// join when they arrive).
static void addNamed(int track, NSString *name, BOOL ownStrip) {
    NSString *why = nil;
    int strip = track > 0 && ownStrip ? FLMARAFreeStrip() : -1;
    if (track > 0 && ownStrip && strip < 1) strip = FLMMixerInsertAfter(FLMMixerLastInsert());
    if (track > 0 && !ownStrip) strip = stripFor(track, &why);
    int slot = strip > 0 ? FLMARAFirstFreeSlot(strip) : -1;
    if (track < 1) why = @"Select a Playlist track first";
    else if (stripTaken(strip)) why = stripTaken(strip);
    else if (strip > 0 && slot < 0) why = [NSString stringWithFormat:@"Mixer track %d has no free slot", strip];
    if (why) {
        tell(why);
        return;
    }
    __block int tries = 0;
    __block void (^attempt)(void);
    attempt = ^{
        if (FLMARAFLBusy() && ++tries < 40) {  // FL's menu or a dialog still open
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 100 * NSEC_PER_MSEC), dispatch_get_main_queue(), attempt);
            return;
        }
        NSString *error = nil, *file = nil;
        if (FLMARAFLBusy()) error = @"FL is busy: try again";
        else if (!FLMARAArm(strip, slot, one(track), nil, &error)) {}
        else if ((error = insertPlugin(strip, slot, FLMARAPreferredFile(name) ?: name, &file))) FLMARADisarm(@"the insert failed");
        if (error) tell(error);
        attempt = nil;
    };
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 150 * NSEC_PER_MSEC), dispatch_get_main_queue(), attempt);
}

// Track `track`'s audio clips go to an ARA plug-in the user picks for a free slot of the track's strip: the strip a
// feature resolves (Sync mode: strip N), else the mixer track the clips' channel plays through.
static void addPlugin(int track) {
    NSString *why = nil;
    int strip = -1, slot = -1;
    if (FLMARAFLBusy()) why = @"Close FL's open dialog first";
    else if (track < 1) why = @"Select a Playlist track first";
    else if ((strip = stripFor(track, &why)) > 0 && stripTaken(strip)) why = stripTaken(strip);
    else if (strip > 0 && (slot = FLMARAFirstFreeSlot(strip)) < 0)
        why = [NSString stringWithFormat:@"Mixer track %d has no free slot", strip];
    if (!why && !FLMARAArm(strip, slot, one(track), nil, &why)) {}
    // FL's picker isn't opened from here: opened by the mod it can come up modal while FL holds a lock, and a pick or
    // Escape inside it then deadlocks FL.
    tell(why ?: [NSString stringWithFormat:@"Insert an ARA plug-in in mixer track %d, slot %d: it plays the audio clips that play through it",
                                          strip, slot + 1]);
}

// The track's mixer track holds an ARA plug-in the mod hasn't bound (what "Use with ARA" re-makes).
static BOOL unboundARAPlugin(int track) {
    int strip = track > 0 ? FLMTrackStripResolve(track) : -1;
    if (track > 0 && strip < 1) strip = FLMARATrackStrip(track, NULL);
    if (FLMARAStripOwner(strip)) return NO;  // another one on the strip has its clips: this one stays plain
    for (int slot = 0; strip > 0 && slot < 10; slot++) {
        FLMARASlot chain;
        if (!FLMARASlotAt(strip, slot, &chain, NULL) || !chain.component || !FLMARAFormatGet(chain.format)->factory(chain.component)) continue;
        BOOL bound = NO;
        for (FLMARAInstance *i in FLMARAInstances()) bound |= i.component == chain.component;
        if (!bound) return YES;
    }
    return NO;
}

// "Use with ARA" for a plug-in already in a slot of the track's mixer track: FL deletes it (its own "(delete) effect"
// preset, as its slot menu does) and inserts the same plug-in from its database, which binds it. Its settings start
// fresh. Only for a plug-in that offers ARA's factory itself, re-made in its own format (an AU from its database file).
static void useWithARA(int track) {
    NSString *why = nil;
    int strip = track > 0 ? FLMTrackStripResolve(track) : -1;  // where the track plays now (no new mixer track for this)
    if (track > 0 && strip < 1) strip = FLMARATrackStrip(track, &why);
    if (strip > 0 && !why) why = stripTaken(strip);
    if (strip < 1 || why) {
        FLMARATell(why ?: @"Select a Playlist track first");
        return;
    }
    for (int slot = 0; slot < 10; slot++) {
        NSString *name = FLMNativeSlotName(strip, slot);
        FLMARASlot chain;
        if (!name.length || !FLMARASlotAt(strip, slot, &chain, NULL) || !chain.component || !FLMARAFormatGet(chain.format)->factory(chain.component))
            continue;
        // its own format's entry: FL's lookup by name takes one of two entries of the same name
        NSString *entry = FLMARADatabaseFile(name, chain.format) ?: name;
        FLMARAFormat format = chain.format;
        NSString *system = [NSBundle.mainBundle.resourcePath stringByAppendingPathComponent:@"FL/Data/System/(delete) effect.fst"];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 100 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
            BOOL group = FLMUndoBegin(@"Use plug-in with ARA", 0);  // one undo step for FL's delete and insert
            NSString *error = deleteInSlot(strip, slot, system);
            if (!error && !FLMARAArm(strip, slot, one(track), nil, &error)) {}
            CFAbsoluteTime t0 = CFAbsoluteTimeGetCurrent();
            if (!error) error = insertPlugin(strip, slot, entry, NULL);
            if (group) FLMUndoEnd();
            BOOL bound = NO;  // bound inside FL's load
            for (FLMARAInstance *i in FLMARAInstances()) bound |= i.strip == strip && i.born >= t0;
            if (!error && !bound)
                error = format == FLMARAFormatVST3 && !FLMARALoaderHooked() ? @"FL's VST3 loader wasn't hooked when it loaded: restart FL with the mod"
                                                                            : [NSString stringWithFormat:@"%@ loaded again without ARA", name];
            FLMARATell(error ?: [NSString stringWithFormat:@"%@ on mixer track %d now edits its audio clips with ARA. Its settings start "
                                                           @"fresh; edits it made without ARA aren't used", name, strip]);
        });
        return;
    }
    FLMARATell([NSString stringWithFormat:@"No ARA plug-in on mixer track %d", strip]);
}

static NSDictionary *status(void) {
    FLMARATick();
    NSMutableArray *instances = [NSMutableArray array];
    for (FLMARAInstance *i in FLMARAInstances()) {
        FLMARASlot chain;
        NSString *why = nil;
        BOOL ok = i.mixer >= 0 && FLMARASlotAt(i.mixer, i.slot, &chain, &why) && chain.component == i.component;
        NSMutableArray *tracks = [NSMutableArray array];
        [i.tracks enumerateIndexesUsingBlock:^(NSUInteger t, BOOL *stop) { [tracks addObject:@(t)]; }];
        NSMutableDictionary *d = [@{@"mixer": @(i.mixer), @"slot": @(i.slot), @"tracks": tracks, @"track": tracks.firstObject ?: @0,
                                    @"home": @(i.home), @"uid": @(i.uid), @"plugin": i.plugin, @"owned": @(i.clips.count),
                                    @"built": @(i.signature != nil), @"in_slot": @(ok), @"why": why ?: @"",
                                    @"format": @(FLMARAFormatGet(i.format)->name)} mutableCopy];
        if (ok) [d addEntriesFromDictionary:FLMARAHostedState(chain.hosted)];
        if (ok) d[@"wrapper_vmt"] = [NSString stringWithFormat:@"%p (hooked %p)", *(void **)chain.plug, FLMARAStateVMT()];
        int beats = 0, unit = 0;
        if (ok && FLMARABarSignature(chain.hosted, &beats, &unit)) d[@"signature"] = [NSString stringWithFormat:@"%d/%d", beats, unit];
        [instances addObject:d];
    }
    NSMutableArray *documents = [NSMutableArray array];
    for (FLMARADocument *d in [FLMARADocument all]) [documents addObject:d.stats];
    return @{@"loader_hooked": @(FLMARALoaderHooked()), @"au_hooked": @(FLMARAAUHooked()), @"armed": FLMARAArming(), @"modal": @(FLMARAFLBusy()), @"instances": instances, @"documents": documents,
             @"violations": @([FLMARADocument assertCount])};
}

static void pollAnalysis(FLMARADocument *document, int left, FLMReply reply) {
    [document idle];
    if ([document analysisIncomplete] && left > 0) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 100 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
            pollAnalysis(document, left - 1, reply);
        });
        return;
    }
    reply(@{@"complete": @(![document analysisIncomplete]), @"notes": document.notes, @"stats": document.stats}, nil);
}

// One sample per `every` ms of the strip's peak levels and of the song position the plug-in on that strip is told
// (ProcessContext.projectTimeSamples), until `left` samples are taken.
static void samplePeaks(int mixer, int left, double every, CFAbsoluteTime t0, NSMutableArray *series, FLMReply reply) {
    float *peaks = *(float **)FLMAnchor(@"mixer_peaks");
    id song = NSNull.null;
    for (FLMARAInstance *i in FLMARAInstances()) {
        FLMARASlot chain;
        if (i.mixer == mixer && FLMARASlotAt(mixer, i.slot, &chain, NULL)) song = FLMARAHostedState(chain.hosted)[@"song_samples"];
    }
    [series addObject:@[@(round((CFAbsoluteTimeGetCurrent() - t0) * 1000)), song, @(peaks[mixer * 4]), @(peaks[mixer * 4 + 1])]];
    if (left <= 1) {
        reply(@{@"columns": @[@"ms", @"song_samples", @"left", @"right"], @"series": series}, nil);
        return;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(every * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
        samplePeaks(mixer, left - 1, every, t0, series, reply);
    });
}

static NSString *insertPlugin(int mixer, int slot, NSString *name, NSString **file) {
    if (FLMARAFLBusy()) return @"FL shows a dialog or a menu: close it first";  // an insert from inside FL's modal loop blocks on FL's lock
    FLMARASlot chain;
    NSString *why = nil;
    FLMARASlotAt(mixer, slot, &chain, &why);
    void (*presetPath)(void **, const void *, int32_t) = FLMAnchor(@"ara_plugin_db_preset_path");
    void (*saveInsert)(void *, const void *, int32_t, int32_t) = FLMAnchor(@"ara_undo_save_insert_effect");
    void (*release)(void **) = FLMAnchor(@"fpc_unicodestr_release");
    void **undo = FLMAnchor(@"undo_manager");
    NSInteger loadSlot = FLMAnchorField(@"ara_rack_load_preset");
    if (!chain.rack || !presetPath || !saveInsert || !release || !undo || !*undo || loadSlot < 0)
        return [NSString stringWithFormat:@"can't insert: %@", chain.rack ? @"anchors missing" : why];
    void *path = NULL;
    if (![name hasPrefix:@"/"]) presetPath(&path, FLMFpcConstString(name), 1);  // an absolute path: that preset file as it is
    int64_t length = path ? *(int64_t *)((uint8_t *)path - 8) : 0;  // an FPC string's length precedes it
    NSString *found = length > 0 && length < 4096 ? [NSString stringWithCharacters:path length:(NSUInteger)length]
                      : [NSFileManager.defaultManager fileExistsAtPath:name] ? name : @"";
    if (path) release(&path);
    if (!found.length) {  // FL's lookup by name can miss an entry its database folder has: the entry's own file
        NSString *file = [NSHomeDirectory() stringByAppendingFormat:@"/Documents/Image-Line/FL Studio/Presets/Plugin database/Installed/Effects/VST3/%@.fst", name];
        if ([NSFileManager.defaultManager fileExistsAtPath:file]) found = file;
    }
    if (!found.length) return [NSString stringWithFormat:@"%@ isn't in FL's plugin database: scan plug-ins in Options, Manage plugins", name];
    if (!gNoHistory) saveInsert(*undo, FLMFpcConstString(@"insert effect plugin"), mixer, slot);
    void (*load)(void *, int32_t, const void *, int32_t, int32_t, int32_t) = (*(void ***)chain.rack)[loadSlot / 8];
    load(chain.rack, -2, FLMFpcConstString(found), 0, 1, 1);
    FLMARASlot after;
    BOOL ok = FLMARASlotAt(mixer, slot, &after, &why);
    FLMLog(@"ara: inserted %@ into mixer track %d slot %d: %@", found, mixer, slot,
           ok ? [NSString stringWithFormat:@"%s in place", FLMARAFormatGet(after.format)->name] : why);
    if (file) *file = found;
    return ok ? nil : why;
}

static NSString *deleteInSlot(int mixer, int slot, NSString *preset) {
    FLMARASlot chain;
    FLMARASlotAt(mixer, slot, &chain, NULL);
    NSInteger loadSlot = FLMAnchorField(@"ara_rack_load_preset");
    // FL's replace entry, as FL's own replace of a loaded slot records it (an insert entry says the slot was empty).
    // FL's undo of a delete made this way gives back an empty Fruity Wrapper with either entry, for every format.
    void (*saveReplace)(void *, const void *, int32_t, int32_t) = FLMAnchor(@"undo_save_replace_effect");
    void **undo = FLMAnchor(@"undo_manager");
    if (!chain.rack || loadSlot < 0 || ![NSFileManager.defaultManager fileExistsAtPath:preset]) return @"FL's delete isn't reachable";
    if (!chain.plug) return @"the slot holds no plug-in";
    if (FLMARAFLBusy()) return @"FL shows a dialog or a menu: close it first";
    if (saveReplace && undo && *undo && !gNoHistory) saveReplace(*undo, FLMFpcConstString(@"remove effect plugin"), mixer, slot);
    void (*load)(void *, int32_t, const void *, int32_t, int32_t, int32_t) = (*(void ***)chain.rack)[loadSlot / 8];
    load(chain.rack, -2, FLMFpcConstString(preset), 0, 1, 1);
    return nil;
}

// The plug-in's open editor window: FL titles it "<plug-in> (<mixer track>)". nil when none, or when several of that
// plug-in are open (left alone then; the mixer track's name in the title could tell them apart).
static NSWindow *editorWindow(NSString *name) {
    NSWindow *found = nil;
    for (NSWindow *w in NSApp.windows) {
        if (!w.isVisible || ![w.title hasPrefix:name]) continue;
        if (found) return nil;
        found = w;
    }
    return found;
}

NSString *FLMARAReinsert(int mixer, int slot, NSString *name, NSData *archive) {
    NSString *system = [NSBundle.mainBundle.resourcePath stringByAppendingPathComponent:@"FL/Data/System/(delete) effect.fst"];
    FLMARASlot chain;
    // The plug-in's own settings go over as its state (Melodyne's in ARA mode holds no audio: 2.4 kB; offline, set on
    // the new bound and active instance, it keeps rendering its regions: ARA_STATE). Its window opens where it was.
    const FLMARAFormatOps *ops = FLMARASlotAt(mixer, slot, &chain, NULL) && chain.component ? FLMARAFormatGet(chain.format) : NULL;
    NSData *state = ops ? ops->state(chain.component) : nil;
    // its own format's entry: FL's lookup by name takes one of two entries of the same name
    NSString *entry = FLMARADatabaseFile(name, chain.format) ?: name;
    NSWindow *window = editorWindow(name);
    NSRect frame = window.frame;
    gNoHistory = YES;  // FL's undo of the clip change then just changes the clips back (the plug-in follows again)
    CFAbsoluteTime t0 = CFAbsoluteTimeGetCurrent();
    NSString *error = deleteInSlot(mixer, slot, system);
    if (!error && !FLMARAArm(mixer, slot, nil, archive, &error)) {}
    if (!error) error = insertPlugin(mixer, slot, entry, NULL);
    gNoHistory = NO;
    FLMLog(@"ara: %@ on mixer track %d slot %d made again in %.1f ms (main thread)", name, mixer, slot, (CFAbsoluteTimeGetCurrent() - t0) * 1000);
    if (!error && state.length && FLMARASlotAt(mixer, slot, &chain, NULL) && chain.component)
        FLMLog(@"ara: %@'s own state (%lu bytes) set on the new instance: %d", name, (unsigned long)state.length,
               FLMARAFormatGet(chain.format)->setState(chain.component, state));
    void (^opened)(NSDictionary *) = ^(NSDictionary *r) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 300 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
                NSWindow *again = editorWindow(name);
                [again setFrame:frame display:YES];
                FLMLog(@"ara: %@'s window opened again%@", name, again ? @" where it was" : @": not found");
            });
        };
    if (!error && window) opened(FLMNativeSlotOpen(mixer, slot) ? @{} : nil);
    return error;
}

// {"mixer", "slot", "name" (or a preset file's path), "history": false = no FL entry, "bind": false = stays plain}
static void insertEffect(NSDictionary *a, FLMReply reply) {
    gNoHistory = a[@"history"] && ![a[@"history"] boolValue];
    FLMARADevInsertUnbound(a[@"bind"] && ![a[@"bind"] boolValue]);  // "bind": false, an older project's plain plug-in
    NSString *name = [a[@"name"] description];  // "format": "au", the database's Audio Unit entry of that name
    if ([a[@"format"] isEqual:@"au"]) name = FLMARADatabaseFile(name, FLMARAFormatAU) ?: name;
    NSString *file = nil, *error = insertPlugin([a[@"mixer"] intValue], [a[@"slot"] intValue], name, &file);
    FLMARADevInsertUnbound(NO);
    gNoHistory = NO;
    reply(@{@"file": file ?: @"", @"vst3": @(error == nil), @"why": error ?: @"", @"status": status()}, nil);
}

static void registerDevCommands(void) {
    FLMARADevMeasureRegister();  // ara_time, ara_probe, ara_null (ara_dev.m)
    FLMDevRegister(@"ara_clip_bytes", ^(NSDictionary *a, FLMReply reply) {  // {"track"}: its audio clips' raw records (RE)
        reply(@{@"clips": FLMARAClipBytes([a[@"track"] intValue])}, nil);
    });
    FLMDevRegister(@"ara_channel_strings", ^(NSDictionary *a, FLMReply reply) {  // {"channel"}: UnicodeString fields of the channel (RE)
        void **channels = FLMAnchor(@"channels_object");
        void *(*channelAt)(void *, int) = FLMAnchor(@"channel_at");
        uint8_t *ch = channels && *channels && channelAt ? channelAt(*channels, [a[@"channel"] intValue]) : NULL;
        NSMutableDictionary *out = [NSMutableDictionary dictionary];
        for (NSUInteger off = 0; ch && off < 0x900; off += 8) {
            uintptr_t p = *(uintptr_t *)(ch + off);
            if (p < 0x100000000ull || p > 0x0000800000000000ull || (p & 1)) continue;
            vm_size_t got = 0;
            uint8_t head[16];
            if (vm_read_overwrite(mach_task_self(), (vm_address_t)(p - 8), 16, (vm_address_t)head, &got) != KERN_SUCCESS) continue;
            int64_t len = *(int64_t *)head;
            if (len < 1 || len > 200) continue;
            unichar buf[200];
            if (vm_read_overwrite(mach_task_self(), (vm_address_t)p, (vm_size_t)len * 2, (vm_address_t)buf, &got) != KERN_SUCCESS) continue;
            NSString *text = [NSString stringWithCharacters:buf length:(NSUInteger)len];
            BOOL printable = YES;
            for (NSUInteger k = 0; k < text.length && printable; k++) printable = [text characterAtIndex:k] >= 32 && [text characterAtIndex:k] < 0xFFFE;
            if (printable) out[[NSString stringWithFormat:@"0x%lx", (unsigned long)off]] = text;
        }
        reply(@{@"strings": out, @"i32": ^{
            NSMutableArray *v = [NSMutableArray array];
            for (NSUInteger off = 0; ch && off < 0x900; off += 4) [v addObject:@(*(uint32_t *)(ch + off))];
            return v;
        }()}, nil);
    });
    FLMDevRegister(@"ara_channel_tracks", ^(NSDictionary *a, FLMReply reply) {  // audio clip channel → its Playlist tracks
        NSMutableDictionary *out = [NSMutableDictionary dictionary];
        NSDictionary<NSNumber *, NSSet<NSNumber *> *> *t = FLMARAChannelTracks();
        for (NSNumber *c in t) out[c.stringValue] = @{@"tracks": t[c].allObjects, @"fl_changes": FLMARAChannelProcessing(c.intValue) ?: @""};
        reply(out, nil);
    });
    FLMDevRegister(@"ara_audio_channels", ^(NSDictionary *a, FLMReply reply) {  // every audio clip channel's candidate fields (RE)
        void **channels = FLMAnchor(@"channels_object");
        void *(*channelAt)(void *, int) = FLMAnchor(@"channel_at");
        int count = FLMChannelCount();
        NSMutableArray *out = [NSMutableArray array];
        for (int c = 0; channels && *channels && channelAt && c < count; c++) {
            uint8_t *ch = channelAt(*channels, c);
            if (!ch || FLMChannelType(c) != 4) continue;
            uint8_t *sample = *(uint8_t **)(ch + FLMAnchorField(@"ara_channel_sample"));
            // The anchors' fields at their raw offsets: ara_sample_file +0xb0 (an FPC string),
            // ara_channel_stretch_pitch +0x2dc, ara_sample_format +0x79, ara_sample_frames +0x98.
            const uint16_t *file = sample ? *(const uint16_t **)(sample + 0xb0) : NULL;
            int64_t length = file ? *(const int64_t *)((const uint8_t *)file - 8) : 0;
            [out addObject:@[@(c), @(*(int32_t *)(ch + 0x2dc)), sample ? @(sample[0x79]) : @-1, sample ? @(*(int64_t *)(sample + 0x98)) : @0,
                             length > 0 && length < 1024 ? [NSString stringWithCharacters:file length:(NSUInteger)length] : @"",
                             [FLMARAChannelTracks()[@(c)] allObjects] ?: @[]]];
        }
        reply(@{@"columns": @[@"channel", @"pitch", @"format", @"frames", @"file", @"tracks"], @"rows": out}, nil);
    });
    FLMDevRegister(@"ara_sample_fields", ^(NSDictionary *a, FLMReply reply) {  // {"channel"}: raw TWAVSample fields (RE)
        void **channels = FLMAnchor(@"channels_object");
        void *(*channelAt)(void *, int) = FLMAnchor(@"channel_at");
        uint8_t *channel = channels && *channels && channelAt ? channelAt(*channels, [a[@"channel"] intValue]) : NULL;
        uint8_t *sample = channel ? *(uint8_t **)(channel + FLMAnchorField(@"ara_channel_sample")) : NULL;
        if (!sample) {
            reply(nil, @"no sample");
            return;
        }
        if (a[@"bytes"]) {  // the raw object and the channel's, as hex (RE)
            NSUInteger n = [a[@"bytes"] unsignedIntegerValue];
            reply(@{@"sample": [[NSData dataWithBytes:sample length:n] base64EncodedStringWithOptions:0],
                    @"channel": [[NSData dataWithBytes:channel length:MAX(n, (NSUInteger)0x900)] base64EncodedStringWithOptions:0]}, nil);
            return;
        }
        reply(@{@"rate_80": @(*(double *)(sample + 0x80)), @"f88": @(*(double *)(sample + 0x88)), @"f1a0": @(*(double *)(sample + 0x1a0)),
                @"i158": @(*(int32_t *)(sample + 0x158)), @"d160": @(*(double *)(sample + 0x160)), @"i168": @(*(int32_t *)(sample + 0x168)),
                @"frames": @(*(int64_t *)(sample + 0x98))}, nil);
    });
    FLMDevRegister(@"ara_status", ^(NSDictionary *a, FLMReply reply) { reply(status(), nil); });
    FLMDevRegister(@"ara_add", ^(NSDictionary *a, FLMReply reply) {  // {"track", "name"}: what the menus do
        if (a[@"name"]) addNamed([a[@"track"] intValue], a[@"name"], [a[@"own_strip"] boolValue]);  // own_strip: a new mixer track
        else addPlugin([a[@"track"] intValue]);
        reply(status(), nil);
    });
    FLMDevRegister(@"ara_arm", ^(NSDictionary *a, FLMReply reply) {  // {"mixer", "slot", "track"}: without the picker
        NSString *error = nil;
        if (!FLMARAArm([a[@"mixer"] intValue], [a[@"slot"] intValue], one([a[@"track"] intValue]), nil, &error)) reply(nil, error);
        else reply(status(), nil);
    });
    FLMDevRegister(@"ara_insert", ^(NSDictionary *a, FLMReply reply) { insertEffect(a, reply); });  // {"mixer", "slot", "name"}
    FLMDevRegister(@"ara_delete", ^(NSDictionary *a, FLMReply reply) {  // {"mixer", "slot"}: FL's own delete, one undo step
        NSString *system = [NSBundle.mainBundle.resourcePath stringByAppendingPathComponent:@"FL/Data/System/(delete) effect.fst"];
        NSString *error = deleteInSlot([a[@"mixer"] intValue], [a[@"slot"] intValue], system);
        reply(@{@"error": error ?: NSNull.null}, nil);
    });
    FLMDevRegister(@"ara_use", ^(NSDictionary *a, FLMReply reply) {  // {"track"}: the track menu's "Use its plug-in with ARA"
        useWithARA([a[@"track"] intValue]);
        reply(@{}, nil);
    });
    FLMDevRegister(@"ara_regions", ^(NSDictionary *a, FLMReply reply) {  // {"track", "shift_bars"}: the regions it would get
        NSString *why = nil;
        int track = [a[@"track"] intValue];
        NSArray<FLMARARegionSpec *> *regions = FLMARATrackRegions(track, [a[@"shift_bars"] intValue], &why);
        if (!regions) {
            reply(nil, why);
            return;
        }
        NSMutableArray *out = [NSMutableArray array];
        for (FLMARARegionSpec *r in regions)
            [out addObject:@{@"name": r.name, @"start": @(r.start), @"duration": @(r.duration), @"source_start": @(r.sourceStart)}];
        NSString *stripWhy = nil;
        int strip = FLMARATrackStrip(track, &stripWhy);
        reply(@{@"regions": out, @"strip": @(strip), @"resolved_strip": @(FLMTrackStripResolve(track)), @"why": stripWhy ?: @""}, nil);
    });
    FLMDevRegister(@"ara_analyze", ^(NSDictionary *a, FLMReply reply) {  // note analysis of every source; replies once done (10 s at most)
        FLMARADocument *document = [FLMARADocument all].firstObject;
        if (!document) {
            reply(nil, @"no ARA document");
            return;
        }
        FLMLog(@"ara: note analysis requested for %d sources", [document requestNotes]);
        pollAnalysis(document, 100, reply);
    });
    FLMDevRegister(@"ara_notes", ^(NSDictionary *a, FLMReply reply) {  // the notes the plug-in has now, without asking for analysis
        FLMARADocument *document = [FLMARADocument all].firstObject;
        [document idle];
        reply(document ? @{@"notes": document.notes, @"incomplete": @([document analysisIncomplete])} : @{@"notes": @[]}, nil);
    });
    FLMDevRegister(@"ara_peaks", ^(NSDictionary *a, FLMReply reply) {  // {"mixer", "count", "every_ms"}: its peak levels over time
        float **peaks = FLMAnchor(@"mixer_peaks");
        if (!peaks || !*peaks) {
            reply(nil, @"no peak levels");
            return;
        }
        int count = MAX(1, MIN([a[@"count"] intValue], 2000));
        double every = MAX(10, [a[@"every_ms"] doubleValue] ?: 50);
        samplePeaks([a[@"mixer"] intValue], count, every, CFAbsoluteTimeGetCurrent(), [NSMutableArray array], reply);
    });
    FLMDevRegister(@"ara_request", ^(NSDictionary *a, FLMReply reply) {  // {"action", "seconds"}: as if the plug-in asked
        FLMARADocument *document = [FLMARADocument all].firstObject;
        if (!document) {
            reply(nil, @"no ARA document");
            return;
        }
        [document requestFromPlugIn:a[@"action"] at:[a[@"seconds"] doubleValue]];
        reply(@{}, nil);
    });
    FLMDevRegister(@"ara_backups", ^(NSDictionary *a, FLMReply reply) {  // the current project's backup files
        NSString *dir = FLMARABackupDir();
        reply(@{@"dir": dir, @"files": [NSFileManager.defaultManager contentsOfDirectoryAtPath:dir error:nil] ?: @[]}, nil);
    });
}

int fm_mod_main(const FMHost *host) {
    FLMARAVst3Start();
    FLMARAAUStart();  // the AU host loads later: its pointers are rebound then
    FLMARAKeepTooltipParents();
    FLMARAHookLoaderAtLoad();  // first: FL loads its VST3 loader early
    FLMLog(@"ara: started from %s (FL %s, API %d.%d)", host->mod_dir, host->fl_build, host->abi_major, host->abi_minor);
    // The platform's services ARA uses: a hook is in FL only when a loaded mod asked for its service.
    FLMTrackMenuStart();
    FLMHooksOnEngineLoaded(^{
        FLMUndoStart();  // ARA's binds ride on FL's entries
        FLMClipRenderStart();  // its regions' clips silenced in FL, FL's clip edits followed
    });
    // A bound plug-in's state carries the mod's chunk (its track and the plug-in's ARA archive), as other ARA hosts
    // keep ARA data in the project; every save also leaves a backup under the support dir. A state with the chunk binds
    // its plug-in when FL makes it again (a project opened, FL's undo or redo); one without stays as it is (a plug-in
    // used without ARA keeps its own edits).
    FLMARAStateStart(^NSData *(void *wrapper, NSIndexSet **tracks) { return FLMARAArchiveForWrapper(wrapper, tracks); },
                     ^(NSIndexSet *tracks, NSData *archive) {
                         NSString *error = nil;
                         if (!FLMARAArm(-1, -1, tracks, archive, &error)) FLMLog(@"ara: a saved ARA slot can't be bound: %@", error);
                     },
                     ^{
                         if (FLMARAPending()) FLMARADisarm(@"FL created no ARA plug-in while loading the slot");
                     });
    FLMHooksOnEngineLoaded(^{
        FLMARAWatchInserts();  // every new ARA plug-in on a track's mixer strip binds, as in other ARA hosts
        FLMARAFollowFLChanges();
    });
    static NSArray<NSString *> *found;
    // The plug-ins' playback requests drive FL's transport (ARA's playback controller). FL's loop range has no call to
    // set it: cycle requests are only logged.
    [FLMARADocument setTransport:^(NSString *action, double a, double b) {
        if ([action hasPrefix:@"cycle"]) return;
        if (!FLMNativeTransport(action, a)) FLMLog(@"ara: FL's transport didn't take %@", action);
    }];
    // A plug-in on the track's mixer track that isn't bound (an older project's): its repair, shown only then.
    FLMTrackMenuAddVisible(@"ara.use", @"Use its plug-in with ARA", ^BOOL(int track) { return unboundARAPlugin(track); },
                                    ^(int track) { useWithARA(track); });
    NSString *cache = [FLMModDataDir(@"ara") stringByAppendingPathComponent:@"modules.plist"];
    // "Edit with <name>" (other DAWs' "Edit with Melodyne"): the plug-in on the track, bound. At most 6 in the menu.
    void (^offer)(NSArray<NSString *> *) = ^(NSArray<NSString *> *names) {
        static NSMutableSet *offered;
        if (!offered) offered = [NSMutableSet set];
        for (NSString *name in names) {
            if ([offered containsObject:name]) continue;
            [offered addObject:name];
            if (offered.count <= 6)  // FL's track menu takes it at its next popup
                FLMTrackMenuAdd([@"ara.add." stringByAppendingString:name], [@"Edit with " stringByAppendingString:name], nil,
                                ^(int track) { addNamed(track, name, NO); });
        }
        found = [[(found ?: @[]) arrayByAddingObjectsFromArray:names] valueForKeyPath:@"@distinctUnionOfObjects.self"];
    };
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSArray<NSString *> *names = FLMARADatabasePlugins(cache);
        dispatch_async(dispatch_get_main_queue(), ^{
            FLMLog(@"ara: ARA plug-ins in FL's plugin database: %@", names.count ? [names componentsJoinedByString:@", "] : @"none yet");
            offer(names);
        });
    });
    // A module FL loads with ARA's factory class joins the list from now on (and its database names the menu).
    FLMARAOnARAModule(^(NSString *module) {
        FLMARARememberModule(module, cache);
        NSDictionary<NSString *, NSString *> *db = FLMARADatabaseModules();
        NSArray *names = [db keysOfEntriesPassingTest:^BOOL(NSString *k, NSString *v, BOOL *stop) { return [v isEqual:module]; }].allObjects;
        FLMLog(@"ara: %@ is an ARA plug-in (%@)", module.lastPathComponent, names.count ? [names componentsJoinedByString:@", "] : @"not in FL's database");
        FLMARADatabaseMarkARA(names, FLMARAFormatVST3);
        offer(names);
    });
    registerDevCommands();
    return 0;
}
