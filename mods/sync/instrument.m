// The step that puts an instrument on a Playlist track (instrument.h): FL's own creation on the track, FL's choice of a
// mixer track answered with the track's own strip, then the looks; and the hook that gives that answer.
#import "instrument.h"
#import "anchors.h"
#import "fl_mixer.h"
#import "fl_native.h"
#import "fl_playlist.h"
#import "fl_undo.h"
#import "fpc.h"
#import "hooks.h"
#import "inline_hook.h"
#import "instr_rules.h"
#import "log.h"
#import "menu.h"
#import "pattern_sync.h"
#import "plan.h"
#import "settings.h"
#import "sync_core.h"

typedef NS_ENUM(int, FLMInstrSource) { FLMFromPreset, FLMFromCopy, FLMFromAdopt };

static int gStrip;      // the answer to FL's free-mixer-track choice; 0: FL's own
static NSMutableArray<NSNumber *> *gStripQueue;  // answers for several channels in a row (FL's Clone), first first
static BOOL gRunning;   // the step is inside FL's calls
static CFTimeInterval gRunningSince, gQueueSince;  // an action FL left half-way (it raised past the mod) can't stay set
static void (*gAssign)(void *chan, int32_t keep, int32_t show);

static NSDictionary *setting(void) { return FLMSettings.shared.all; }

static uint8_t *channelAt(int index) {
    void **list = FLMAnchor(@"channels_object");
    uint8_t *(*at)(void *, int32_t) = FLMAnchor(@"channel_at");
    return list && *list && at && index >= 0 ? at(*list, index) : NULL;
}

// FL asks for a free mixer track for a new channel: while the step runs, the answer is the track's own strip, set as
// FL's event sets a target, and FL's naming of that strip after the channel is left out (a strip shows its track's
// name).
static void assignHook(void *chan, int32_t keep, int32_t show) {
    CFTimeInterval now = CACurrentMediaTime();
    if (gStripQueue.count && now - gQueueSince > 10) [gStripQueue removeAllObjects];
    if (gStrip && (!gRunning || now - gRunningSince > 10)) gStrip = 0, gRunning = NO;
    NSInteger off = FLMAnchorField(@"sync_channel_index");
    int strip = gStripQueue.count ? gStripQueue.firstObject.intValue : gStrip;
    if (gStripQueue.count) [gStripQueue removeObjectAtIndex:0];
    if (strip > 0 && chan && off >= 0) {
        int index = *(int32_t *)((uint8_t *)chan + off);
        if (FLMChannelSetMixer(index, strip)) {
            FLMLog(@"instrument: channel %d on mixer track %d", index, strip);
            return;
        }
        FLMLog(@"instrument: channel %d could not take mixer track %d: FL's own choice", index, strip);
    }
    gAssign(chan, keep, show);
}

void FLMInstrumentStripQueue(NSArray<NSNumber *> *strips) {
    gStripQueue = [strips mutableCopy];
    gQueueSince = CACurrentMediaTime();
}

BOOL FLMInstrumentChannelTakesMixer(int channel) {
    BOOL (*takes)(void *) = FLMAnchor(@"sync_channel_takes_mixer");
    uint8_t *ch = channelAt(channel);
    return takes && ch ? takes(ch) : YES;  // FL asks for a mixer track for such a channel's copy
}

void FLMInstrumentStart(void) {
    FLMHooksOnEngineLoaded(^{
        if (!FLMInlineHookAnchor(@"sync_channel_assign_free_mixer", (void *)assignHook, (void **)&gAssign))
            FLMLog(@"instrument: FL's free mixer track choice not hooked: adding instruments to tracks is off");
    });
}

BOOL FLMInstrumentRunning(void) { return gRunning && CACurrentMediaTime() - gRunningSince < 10; }

static int gSpotTrack, gSpotTick, gSpotLength;
static CFAbsoluteTime gSpotUntil;

void FLMInstrumentSetClipSpot(int track, int tick, int length) {
    gSpotTrack = track;
    gSpotTick = tick;
    gSpotLength = length;
    gSpotUntil = CFAbsoluteTimeGetCurrent() + 300;  // a backstop: the menu clears it when it closes without a pick
}

BOOL FLMInstrumentPlaceClip(int track, int pattern, int tick, int length) {
    NSDictionary *f = FLMAnchorFields(@[@"arr_clips", @"list_data", @"list_item_size", @"list_count", @"clip_source",
                                        @"clip_track_reversed", @"clip_length", @"sync_clip_start_offset", @"sync_clip_end_offset"]);
    int32_t (*move)(void *, int64_t, int64_t, int32_t) = FLMAnchor(@"clip_list_move");
    void **lock = FLMAnchor(@"sync_playlist_lock");
    void (*enter)(void *) = FLMAnchor(@"sync_lock_enter"), (*leave)(void *) = FLMAnchor(@"sync_lock_leave");
    uint8_t *arr = (uint8_t *)FLMPlaylistArrangement();
    if (!f || !arr || !move || !lock || !*lock || !enter || !leave || track < 1 || track > 500 || pattern < 1 || tick < 0 || length < 1)
        return NO;
    BOOL placed = NO;
    enter(*lock);  // FL's own clip moves hold it: its audio thread walks the list
    uint8_t *list = *(uint8_t **)(arr + [f[@"arr_clips"] integerValue]);
    uint8_t *items = list ? *(uint8_t **)(list + [f[@"list_data"] integerValue]) : NULL;
    uint32_t size = list ? *(uint32_t *)(list + [f[@"list_item_size"] integerValue]) : 0;
    uint32_t count = list ? *(uint32_t *)(list + [f[@"list_count"] integerValue]) : 0;
    for (uint32_t i = 0; items && size && i < count && !placed; i++) {
        uint8_t *clip = items + i * size;
        if (*(uint16_t *)(clip + [f[@"clip_source"] integerValue]) != 0x5000 + pattern ||
            *(uint16_t *)(clip + [f[@"clip_track_reversed"] integerValue]) != 500 - track)
            continue;
        *(uint32_t *)(clip + [f[@"clip_length"] integerValue]) = (uint32_t)length;
        *(int32_t *)(clip + [f[@"sync_clip_start_offset"] integerValue]) = 0;
        *(int32_t *)(clip + [f[@"sync_clip_end_offset"] integerValue]) = length;
        move(list, i, tick, 1);  // FL's Playlist wrapper (TPLRecChannel) passes 1
        placed = YES;
    }
    leave(*lock);
    if (placed) FLMPlaylistRelayout();
    return placed;
}

NSArray<NSDictionary *> *FLMInstrumentChannels(void) {
    FLMModel *m = FLMModelRead();
    NSMutableArray *out = [NSMutableArray array];
    for (int c = 0, n = FLMChannelCount(); c < n; c++) {
        int type = FLMChannelType(c);
        if (type < 0 || type == 3 || type == 4 || type == 5) continue;
        int track = 0;
        for (FLMTrack *t in m.tracks)
            if ((t.mode == 3 && t.linkChannel == c) || (t.mode == 0 && [t.instruments containsObject:@(c)])) {
                track = t.index;
                break;
            }
        NSString *name = FLMNativeChannelInfo(c)[@"name"] ?: [NSString stringWithFormat:@"Channel %d", c + 1];
        [out addObject:@{@"channel": @(c), @"name": name, @"track": @(track)}];
    }
    return out;
}

// FL's channel clone (ChanCloneActionExecute) of one channel: the copy right after it, its state and plug-in's state
// copied, named by FL's unique-name rule, with FL's entry "clone channel(s)". The copy's index, -1 when unavailable.
static int copyChannel(int source) {
    void (*prepare)(void *) = FLMAnchor(@"sync_channel_copy_prepare");
    void *(*make)(int32_t, int32_t, int32_t) = FLMAnchor(@"sync_channel_new");
    void (*flags)(void *, int32_t) = FLMAnchor(@"sync_channel_copy_flags");
    void (*state)(void *, void *, int32_t) = FLMAnchor(@"sync_channel_copy_state");
    void (*unique)(void *, void **, const void *) = FLMAnchor(@"sync_channel_unique_name");
    void (*save)(void *, const void *, int32_t, int32_t, int32_t) = FLMAnchor(@"sync_undo_save_inserted_channel");
    void (*release)(void **) = FLMAnchor(@"fpc_unicodestr_release");
    void **undo = FLMAnchor(@"undo_manager");
    NSDictionary *f = FLMAnchorFields(@[@"sync_channel_name", @"sync_channel_vmt_set_name", @"sync_channel_editor_pos"]);
    uint8_t *src = channelAt(source);
    if (!prepare || !make || !flags || !state || !unique || !save || !release || !undo || !*undo || !f || !src) return -1;
    uint8_t *editor = *(uint8_t **)(src + [f[@"sync_channel_editor_pos"] integerValue]);
    prepare(src);
    uint8_t *copy = make(source + 1, 0, 0);
    if (!copy) return -1;
    NSInteger editorFlags = FLMAnchorField(@"sync_editor_flags");
    flags(copy, editor && editorFlags >= 0 && (*(uint32_t *)(editor + editorFlags) & 4) != 0);
    state(src, copy, 1);
    void *name = NULL;
    unique(src, &name, *(void **)(src + [f[@"sync_channel_name"] integerValue]));
    ((void (*)(void *, const void *))(*(void ***)copy)[[f[@"sync_channel_vmt_set_name"] integerValue] / 8])(copy, name);
    if (name) release(&name);
    save(*undo, FLMFpcConstString(@"clone channel(s)"), source + 1, 0, 0);
    return source + 1;
}

static void setChannelName(int channel, NSString *name) {
    NSDictionary *f = FLMAnchorFields(@[@"sync_channel_vmt_set_name"]);
    void (*unique)(void *, void **, const void *) = FLMAnchor(@"sync_channel_unique_name");
    void (*release)(void **) = FLMAnchor(@"fpc_unicodestr_release");
    uint8_t *ch = channelAt(channel);
    if (!f || !unique || !release || !ch || [FLMNativeChannelInfo(channel)[@"name"] isEqual:name]) return;
    void *unique1 = NULL;
    unique(ch, &unique1, FLMFpcConstString(name));
    ((void (*)(void *, const void *))(*(void ***)ch)[[f[@"sync_channel_vmt_set_name"] integerValue] / 8])(ch, unique1);
    if (unique1) release(&unique1);
}

static void setChannelNameExact(int channel, NSString *name) {
    NSInteger slot = FLMAnchorField(@"sync_channel_vmt_set_name");
    uint8_t *ch = channelAt(channel);
    if (slot >= 0 && ch) ((void (*)(void *, const void *))(*(void ***)ch)[slot / 8])(ch, FLMFpcConstString(name));
}

// FL's undo of its own mixer track choice ("auto assign mixer track") puts every strip's name back through FL's
// SetName, which hands names on to the channels of instrument tracks (a strip can take its channel's name, another
// channel lose its "#2"), and the undo of a pattern made outside FL's own creation leaves FL's current pattern on it.
// Once FL has undone the whole step, every channel's name, every strip's stored name and FL's current pattern are as
// they were before it.
void FLMInstrumentKeepNamesOnUndo(void) {
    int *current = FLMAnchor(@"sync_pattern_current");
    void (*jump)(uint32_t) = FLMAnchor(@"sync_pattern_jump");
    int pattern = current ? *current : 0;
    NSMutableArray<NSString *> *channels = [NSMutableArray array], *strips = [NSMutableArray array];
    for (int c = 0, n = FLMChannelCount(); c < n; c++) [channels addObject:FLMNativeChannelInfo(c)[@"name"] ?: @""];
    for (int x = 0, last = FLMMixerLastInsert(); x <= last; x++) [strips addObject:FLMMixerName(x) ?: @""];
    if (!FLMUndoAfterUndo(^{
            for (int c = 0; c < (int)channels.count && c < FLMChannelCount(); c++)
                if (![FLMNativeChannelInfo(c)[@"name"] isEqual:channels[(NSUInteger)c]]) setChannelNameExact(c, channels[(NSUInteger)c]);
            for (int x = 1; x < (int)strips.count && x <= FLMMixerLastInsert(); x++)
                if (![FLMMixerName(x) isEqual:strips[(NSUInteger)x]]) FLMStripSetLook(x, strips[(NSUInteger)x], nil);
            if (jump && current && pattern >= 1 && *current != pattern) jump((uint32_t)pattern);  // FL's current pattern, as before
        }))
        FLMLog(@"instrument: names not kept for undo (FL's level isn't 0)");
}

static void setChannelColor(int channel, uint32_t color) {
    NSInteger off = FLMAnchorField(@"channel_color");
    uint8_t *ch = channelAt(channel);
    if (ch && off >= 0) *(uint32_t *)(ch + off) = color;
}

// The pattern FL just made for `channel` (FL's current one, linked to it), 0 when none.
static int newPattern(int channel) {
    int *current = FLMAnchor(@"sync_pattern_current");
    return current && *current >= 1 && *current <= 999 && FLMPatternLink(*current) == channel ? *current : 0;
}

// Where an instrument for `track` goes: FLMInstrumentPlace, and a track that can't take one refused when the setting
// sync.used_track says so.
static FLMInstrPlace placeFor(FLMModel *m, int track, BOOL sync, NSString *_Nullable *_Nullable why) {
    FLMInstrPlace place = FLMInstrumentPlace(m, track, sync, why);
    if (place != FLMInstrBelow || ![setting()[@"sync.used_track"] isEqual:@"refuse"]) return place;
    if (why) *why = @"This track already plays something: pick an empty track";
    return FLMInstrRefused;
}

static void finish(NSString *_Nullable error, BOOL hint, FLMDone _Nullable done) {
    if (error) {
        FLMInstrumentSetClipSpot(0, 0, 0);  // a ghost's place waits for this step only
        FLMLog(@"instrument: %@", error);
        if (hint) FLMHint(error);
        else FLMAlert(error);
    }
    if (done) done(error);
}

typedef void (^FLMInstrNext)(NSString *_Nullable error, BOOL undoIt, NSString *_Nullable name, int track);

// One track's part of the step, inside the step's open undo group: the track and strip ops, FL's own call, the looks.
static void onTrack(FLMInstrSource source, int track, NSString *_Nullable path, int channel, FLMInstrNext next) {
    void **form = FLMAnchor(@"playlist_form");
    int *target = FLMAnchor(@"playlist_target_track");
    uint32_t (*addFile)(void *, uint32_t, const void *, int32_t, uint32_t, int32_t) = FLMAnchor(@"sync_playlist_add_file");
    void (*useChannel)(void *, uint32_t, uint32_t, int32_t, int32_t) = FLMAnchor(@"playlist_mode_instrument");
    void (*patternClip)(void *, uint32_t, uint32_t) = FLMAnchor(@"sync_instrument_pattern_clip");
    void (*rackRefresh)(void *, int32_t, int32_t) = FLMAnchor(@"sync_stepseq_refresh");
    void **rack = FLMAnchor(@"sync_stepseq_form");
    void (*patternName)(uint32_t, const void *) = FLMAnchor(@"sync_pattern_set_name");
    void (*patternColor)(uint32_t, uint32_t) = FLMAnchor(@"sync_pattern_set_color");
    FLMModel *m0 = FLMModelRead();
    NSString *why = nil;
    FLMInstrPlace place = m0 ? placeFor(m0, track, YES, &why) : FLMInstrRefused;
    if (place == FLMInstrRefused) return next(why ?: @"FL's Playlist can't be read right now", YES, nil, track);
    int T = place == FLMInstrBelow ? track + 1 : track;
    NSMutableArray *ops = [NSMutableArray array];
    if (place == FLMInstrBelow) [ops addObjectsFromArray:FLMPlanAddTrack(m0, track, YES).ops];
    for (int x = m0.mixerLast, rank = FLMSyncRank(m0, T); place == FLMInstrHere && x < rank; x++)
        [ops addObject:@{@"op": @"mx_insert_after", @"track": @(x)}];  // strips appended up to the track's own
    FLMOpsSetBase(m0);
    FLMOpsRun(ops, ^(NSString *e) {
        FLMModel *m1 = e ? nil : FLMModelRead();
        int S = m1 ? FLMOwnStrip(m1, T) : -1;
        if (!e && S < 1) e = @"The mixer is full";
        if (e) return next(e, YES, nil, T);
        FLMTrack *t1 = [m1 track:T];
        if (t1.parent >= 1 && ![m1 track:t1.parent].expanded) FLMPlaylistSetExpanded(t1.parent, YES);
        uint32_t plain = FLMPlaylistDefaultColor();
        NSString *ownName = t1.name.length ? t1.name : nil;
        NSNumber *ownColor = t1 && t1.color != plain ? @(t1.color) : nil;
        NSNumber *color = ownColor ?: FLMInstrumentColor(m1, T, plain, ![setting()[@"sync.instrument_colors"] isEqual:@"fl"]);
        int ch = channel;
        gRunning = YES;
        gRunningSince = CACurrentMediaTime();
        gStrip = S;
        *target = T;
        if (source == FLMFromPreset) {
            uint32_t flags = 2 | ([setting()[@"sync.open_instrument"] boolValue] ? 0 : 1);
            addFile(*form, (uint32_t)T, FLMFpcConstString(path), 0, flags, -1);
        } else {
            if (source == FLMFromCopy) ch = copyChannel(channel);
            if (ch < 0) {
                gStrip = 0;
                return next(@"Copy with preset isn't available in this FL", YES, nil, T);
            }
            FLMChannelSetMixer(ch, S);
            useChannel((void *)FLMPlaylistArrangement(), (uint32_t)T, (uint32_t)ch, 0, 1);
            if (FLMChannelMixer(ch) != S) FLMChannelSetMixer(ch, S);
            patternClip((void *)FLMPlaylistArrangement(), (uint32_t)T, (uint32_t)ch);
            FLMPlaylistRelayout();
        }
        gStrip = 0;
        NSDictionary *row = FLMPlaylistTracks(T).lastObject;
        if ([row[@"mode"] intValue] != 3 || [row[@"bc"] intValue] < 0) return next(nil, YES, nil, T);  // FL refused: its message
        ch = [row[@"bc"] intValue];
        if (FLMChannelMixer(ch) != S) FLMChannelSetMixer(ch, S);
        // Looks: the track's own name and color win; else FL's name (the instrument's) and the palette's color.
        NSString *name = ownName ?: FLMNativeChannelInfo(ch)[@"name"] ?: @"";
        uint32_t c = color ? color.unsignedIntValue : [FLMNativeChannelInfo(ch)[@"color"] unsignedIntValue];
        if (ownName) setChannelName(ch, ownName);
        setChannelColor(ch, c);
        int pattern = newPattern(ch);
        if (!pattern) return next(@"No free pattern", YES, nil, T);  // nothing of the step stays
        patternName((uint32_t)pattern, FLMFpcConstString(name));
        patternColor((uint32_t)pattern, c);
        FLMPatternSetSyncRaw(pattern, YES);  // a pattern the mod makes is a sync pattern
        if (gSpotTrack == T && CFAbsoluteTimeGetCurrent() < gSpotUntil) {  // the Control + Option ghost's place
            gSpotTrack = 0;
            if (!FLMInstrumentPlaceClip(T, pattern, gSpotTick, gSpotLength)) FLMLog(@"instrument: the clip not placed at the ghost");
        }
        rackRefresh(*rack, 1, 1);
        NSMutableArray *looks = [NSMutableArray arrayWithObject:@{@"op": @"mx_name", @"track": @(S), @"color": @(c)}];
        NSMutableDictionary *pl = [@{@"op": @"pl_name", @"track": @(T), @"color": @(c)} mutableCopy];
        if (ownName) pl[@"name"] = ownName;
        [looks insertObject:pl atIndex:0];
        FLMOpsRun(looks, ^(NSString *e2) {
            // FL's redo brings the channel back as its entry saved it: what the step set after it is set again.
            FLMUndoPayload(^{}, ^{
                if (ownName) setChannelName(ch, ownName);
                setChannelColor(ch, c);
                if (FLMChannelMixer(ch) != S) FLMChannelSetMixer(ch, S);
                patternName((uint32_t)pattern, FLMFpcConstString(name));
                patternColor((uint32_t)pattern, c);
                FLMPatternSetSyncRaw(pattern, YES);
            });
            if (e2) FLMLog(@"instrument: looks: %@", e2);
            FLMLog(@"instrument: channel %d on track %d, mixer track %d, pattern %d", ch, T, S, pattern);
            if (source == FLMFromCopy && [setting()[@"sync.open_instrument"] boolValue]) {
                void (*showEditor)(void *) = FLMAnchor(@"slot_show_editor");
                if (showEditor) showEditor(channelAt(ch));
            }
            next(nil, NO, name, T);
        });
    });
}

// The step for one or more tracks (FL's own Add instrument and Track mode act on every selected free track, a drop of
// several files gives each its track) as one undo step: refusals first; the tracks bottom-up, so a track inserted below
// one doesn't move those still to come. `items`: @[track, preset path or NSNull].
static void step(FLMInstrSource source, NSArray<NSArray *> *items, int channel, FLMDone _Nullable done) {
    NSString *error = FLMPreflightError(FLMAnchorsProblem(), FLMHooksProblem());
    if (error) return finish(error, NO, done);
    int *recording = FLMAnchor(@"recording_count");
    void **form = FLMAnchor(@"playlist_form");
    if (!gAssign || !form || !*form || !FLMAnchor(@"playlist_target_track") || !FLMAnchor(@"sync_playlist_add_file") ||
        !FLMAnchor(@"playlist_mode_instrument") || !FLMAnchor(@"sync_instrument_pattern_clip") || !FLMAnchor(@"sync_stepseq_refresh") ||
        !FLMAnchor(@"sync_stepseq_form") || !FLMAnchor(@"sync_pattern_set_name") || !FLMAnchor(@"sync_pattern_set_color"))
        return finish(@"Adding an instrument to a track isn't available in this FL", YES, done);
    if (FLMUndoBusy()) return finish(@"Fruity Mods is still busy with the previous action", YES, done);
    if (recording && *recording) return finish(@"Not while recording", YES, done);
    FLMModel *m0 = FLMModelRead();
    if (!m0) return finish(@"FL's Playlist can't be read right now: nothing changed", YES, done);
    BOOL sync = [setting()[@"ableton_mode"] boolValue];
    NSMutableArray<NSArray *> *todo = [NSMutableArray array];
    NSString *why = nil;
    NSArray *sorted = [items sortedArrayUsingComparator:^NSComparisonResult(NSArray *x, NSArray *y) { return [x[0] compare:y[0]]; }];
    for (NSArray *item in sorted.reverseObjectEnumerator) {
        NSString *no = nil;
        if (placeFor(m0, [item[0] intValue], sync, &no) != FLMInstrRefused) [todo addObject:item];
        else if (!why) why = no;
    }
    if (!todo.count) return finish(why ?: @"No track to add an instrument to", YES, done);
    if (!(source == FLMFromAdopt ? FLMUndoJoinNewest() : FLMUndoBegin(@"Add instrument", FLMUndoAreaPlaylist)))
        return finish(@"FL's undo history is not available: nothing changed", NO, done);
    FLMInstrumentKeepNamesOnUndo();
    NSMutableArray<NSNumber *> *landed = [NSMutableArray array];
    NSMutableOrderedSet<NSString *> *names = [NSMutableOrderedSet orderedSet];
    __block void (^run)(NSUInteger);
    run = ^(NSUInteger i) {
        if (i == todo.count) {
            dispatch_async(dispatch_get_main_queue(), ^{ run = nil; });  // the chain lets go of itself once it returned
            gRunning = NO;
            FLMUndoEnd();
            if (source == FLMFromPreset) {  // bottom-up, so the topmost track's file ends first in the list
                NSArray *recent = [setting()[@"sync.recent_instruments"] isKindOfClass:NSArray.class] ? setting()[@"sync.recent_instruments"] : @[];
                for (NSArray *item in todo) recent = FLMRecentPush(recent, item[1], 8);
                [FLMSettings.shared setSetting:recent forKey:@"sync.recent_instruments"];
            }
            NSString *what = names.count == 1 ? names.firstObject
                             : names.count > 1 ? [NSString stringWithFormat:@"%lu instruments", (unsigned long)names.count] : @"Instrument";
            FLMHint(landed.count == 1 ? [NSString stringWithFormat:@"%@ on track %@", what, landed[0]]
                                      : [NSString stringWithFormat:@"%@ on %lu tracks", what, (unsigned long)landed.count]);
            if (done) done(nil);
            return;
        }
        NSString *path = [todo[i][1] isKindOfClass:NSString.class] ? todo[i][1] : nil;
        onTrack(source, [todo[i][0] intValue], path, channel, ^(NSString *e, BOOL undoIt, NSString *name, int T) {
            if (e || undoIt) {
                dispatch_async(dispatch_get_main_queue(), ^{ run = nil; });  // the chain lets go of itself once it returned
                gStrip = 0;
                gRunning = NO;
                FLMUndoEnd();
                if (undoIt) FLMUndoNewestStep();  // nothing of the step stays (FL's own message stands when it refused)
                return finish(e, YES, done);
            }
            if (name.length) [names addObject:name];
            [landed insertObject:@(T) atIndex:0];
            run(i + 1);
        });
    };
    run(0);
}

void FLMInstrumentAddPresets(NSArray<NSArray *> *pairs, FLMDone done) {
    for (NSArray *pair in pairs)
        if (![NSFileManager.defaultManager fileExistsAtPath:pair[1]]) return finish(@"That instrument's preset file is gone", YES, done);
    step(FLMFromPreset, pairs, -1, done);
}

void FLMInstrumentAddPresetMany(NSArray<NSNumber *> *tracks, NSString *presetPath, FLMDone done) {
    NSMutableArray *pairs = [NSMutableArray array];
    for (NSNumber *t in tracks) [pairs addObject:@[t, presetPath]];
    FLMInstrumentAddPresets(pairs, done);
}

void FLMInstrumentAddPreset(int track, NSString *presetPath, FLMDone done) { FLMInstrumentAddPresetMany(@[@(track)], presetPath, done); }
void FLMInstrumentAddCopy(int track, int sourceChannel, FLMDone done) { step(FLMFromCopy, @[@[@(track), NSNull.null]], sourceChannel, done); }
void FLMInstrumentAdopt(int track, int channel, FLMDone done) { step(FLMFromAdopt, @[@[@(track), NSNull.null]], channel, done); }

// FL's "Add audio track" picked in the menu shown for a track: that track (or, when it can't take one, a new sync track
// right below it, in its group: the + rules) becomes an audio track on its own mixer track, as one step.
void FLMInstrumentAudioTrack(int track, FLMDone done) {
    int *recording = FLMAnchor(@"recording_count");
    if (FLMUndoBusy()) return finish(@"Fruity Mods is still busy with the previous action", YES, done);
    if (recording && *recording) return finish(@"Not while recording", YES, done);
    FLMModel *m0 = FLMModelRead();
    NSString *why = nil;
    FLMInstrPlace place = m0 ? placeFor(m0, track, [setting()[@"ableton_mode"] boolValue], &why) : FLMInstrRefused;
    if (place == FLMInstrRefused) return finish(why ?: @"FL's Playlist can't be read right now: nothing changed", YES, done);
    if (!FLMUndoBegin(@"Add audio track", FLMUndoAreaPlaylist)) return finish(@"FL's undo history is not available: nothing changed", NO, done);
    int T = place == FLMInstrBelow ? track + 1 : track;
    NSMutableArray *ops = [NSMutableArray array];
    if (place == FLMInstrBelow) [ops addObjectsFromArray:FLMPlanAddTrack(m0, track, YES).ops];
    for (int x = m0.mixerLast, rank = FLMSyncRank(m0, T); place == FLMInstrHere && x < rank; x++)
        [ops addObject:@{@"op": @"mx_insert_after", @"track": @(x)}];  // strips appended up to the track's own
    FLMOpsSetBase(m0);
    FLMOpsRun(ops, ^(NSString *e) {
        FLMModel *m1 = e ? nil : FLMModelRead();
        int S = m1 ? FLMOwnStrip(m1, T) : -1;
        if (!e && S < 1) e = @"The mixer is full";
        if (!e && !FLMPlaylistSetModeAudio(T, S)) e = @"FL didn't make the track an audio track: nothing changed";
        FLMUndoEnd();
        if (e) FLMUndoNewestStep();  // nothing of the step stays
        else FLMHint([NSString stringWithFormat:@"Audio track %d on mixer track %d", T, S]);
        finish(e, YES, done);
    });
}
