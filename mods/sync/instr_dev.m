// Dev commands of instruments on tracks and track duplicates (FLMODS_DEV=1): the step, its parts and their state.
#import <Cocoa/Cocoa.h>
#import "sync.h"
#import "commands.h"
#import "dev.h"
#import "anchors.h"
#import "fpc.h"
#import "fl_mixer.h"
#import "fl_native.h"
#import "fl_playlist.h"
#import "header_plus.h"
#import "instr_hooks.h"
#import "instr_menu.h"
#import "instr_rules.h"
#import "instrument.h"
#import "model.h"
#import "pattern_file.h"
#import "pattern_ghost.h"
#import "pattern_guard.h"
#import "pattern_icons.h"
#import "pattern_sync.h"
#import "track_dup.h"
#import "settings.h"

// A generator's file in FL's plug-in database of this home ("3x Osc"), nil when none.
static NSString *_Nullable presetPath(NSString *name) {
    NSString *db = [NSHomeDirectory() stringByAppendingPathComponent:@"Documents/Image-Line/FL Studio/Presets/Plugin database/Generators"];
    for (NSString *f in [NSFileManager.defaultManager enumeratorAtPath:db])
        if ([f.lastPathComponent isEqual:[name stringByAppendingString:@".fst"]]) return [db stringByAppendingPathComponent:f];
    return nil;
}

void FLMInstrDevStart(void) {
    // {track, name | path | copy: channel} -> {error}: the step for that track (name: a generator of FL's database).
    FLMDevRegister(@"instr_add", ^(NSDictionary *a, FLMReply reply) {
        FLMDone done = ^(NSString *error) { reply(@{@"error": error ?: NSNull.null}, nil); };
        int track = [a[@"track"] intValue];
        if (a[@"copy"]) return FLMInstrumentAddCopy(track, [a[@"copy"] intValue], done);
        NSString *path = a[@"path"] ?: presetPath([a[@"name"] description]);
        if (!path) return reply(nil, [NSString stringWithFormat:@"no preset for %@", a[@"name"]]);
        FLMInstrumentAddPreset(track, path, done);
    });
    // {track} -> {place: "here" | "below" | "refused", why, color, preset (of "name", optional)}
    FLMDevRegister(@"instr_place", ^(NSDictionary *a, FLMReply reply) {
        FLMModel *m = FLMModelRead();
        NSString *why = nil;
        int track = [a[@"track"] intValue];
        FLMInstrPlace p = m ? FLMInstrumentPlace(m, track, [FLMSettings.shared.all[@"ableton_mode"] boolValue], &why) : FLMInstrRefused;
        NSNumber *color = m ? FLMInstrumentColor(m, track, FLMPlaylistDefaultColor(), YES) : nil;
        reply(@{@"place": p == FLMInstrHere ? @"here" : p == FLMInstrBelow ? @"below" : @"refused", @"why": why ?: NSNull.null,
                @"color": color ?: NSNull.null, @"preset": a[@"name"] ? (presetPath([a[@"name"] description]) ?: NSNull.null) : NSNull.null},
              nil);
    });
    // {track, x, y (screen points, Cocoa's)} -> the menu's state once it closed (modal: the caller closes it from
    // outside FL's main thread).
    FLMDevRegister(@"instr_menu", ^(NSDictionary *a, FLMReply reply) {
        double y = [a[@"y"] doubleValue];  // "cg": the point is top-left based (the window lists'), y down
        if ([a[@"cg"] boolValue]) y = NSMaxY(NSScreen.screens.firstObject.frame) - y;
        FLMInstrumentMenuShow([a[@"track"] intValue], NSMakePoint([a[@"x"] doubleValue], y));
        reply(FLMInstrumentMenuState(), nil);
    });
    // {name, track}: a registered command as its shortcut or FL's track menu runs it (replies at once; a menu it opens
    // is modal).
    FLMDevRegister(@"run_command", ^(NSDictionary *a, FLMReply reply) {
        reply(@{@"ran": @(FLMCommandRun([a[@"name"] description], [a[@"track"] intValue]))}, nil);
    });
    FLMDevRegister(@"header_plus", ^(NSDictionary *a, FLMReply reply) { reply(FLMHeaderPlusState(), nil); });
    // {track, name | path}: FL's creation called as FL's drop on a header calls it (through the hook) -> {result}
    FLMDevRegister(@"instr_drop", ^(NSDictionary *a, FLMReply reply) {
        NSString *path = a[@"path"] ?: presetPath([a[@"name"] description]);
        if (!path) return reply(nil, @"no such preset");
        reply(@{@"result": @(FLMInstrumentDropDev([a[@"track"] intValue], path))}, nil);
    });
    // {items: [[track, name], ...]}: FL's drop of several files, one call each in a row as FL's drop loop makes them
    FLMDevRegister(@"instr_drops", ^(NSDictionary *a, FLMReply reply) {
        NSMutableArray *results = [NSMutableArray array];
        for (NSArray *item in a[@"items"]) {
            NSString *path = presetPath([item[1] description]);
            if (!path) return reply(nil, @"no such preset");
            [results addObject:@(FLMInstrumentDropDev([item[0] intValue], path))];
        }
        reply(@{@"results": results}, nil);
    });
    // {track, pattern, tick, length}: that pattern's clip on the track resized and moved as the ghost's step does it
    FLMDevRegister(@"clip_place", ^(NSDictionary *a, FLMReply reply) {
        reply(@{@"ok": @(FLMInstrumentPlaceClip([a[@"track"] intValue], [a[@"pattern"] intValue], [a[@"tick"] intValue], [a[@"length"] intValue]))}, nil);
    });
    // {track}: FL's "Add audio track" clicked in the instrument menu shown for that track
    FLMDevRegister(@"menu_audio", ^(NSDictionary *a, FLMReply reply) {
        FLMInstrumentMenuAudioDev([a[@"track"] intValue]);
        reply(@{}, nil);
    });
    // {name}: FL's own Add instrument (its + above the Playlist) with that generator: FL's first free track
    FLMDevRegister(@"fl_add_instrument", ^(NSDictionary *a, FLMReply reply) {
        int32_t (*add)(void *, const void *, uint32_t) = FLMAnchor(@"sync_add_instrument");
        NSString *path = presetPath([a[@"name"] description]);
        if (!add || !path) return reply(nil, @"unavailable");
        reply(@{@"result": @(add((void *)FLMPlaylistArrangement(), FLMFpcConstString(path), 0))}, nil);
    });
    // The open picker's items, to check their layout: {count, items: [{i, ints: the item's first 16 dwords, name18: the
    // string at +0x18, its preset file}]}; the picker's FPC TList holds its item array at +8 and its count at +0x10.
    FLMDevRegister(@"picker_items", ^(NSDictionary *a, FLMReply reply) {
        void **form = FLMAnchor(@"sync_plugin_picker_form");
        NSInteger off = FLMAnchorField(@"sync_picker_items");
        uint8_t *list = form && *form && off >= 0 ? *(uint8_t **)((uint8_t *)*form + off) : NULL;
        if (!list) return reply(nil, @"the picker isn't open");
        void **items = *(void ***)(list + 8);
        int count = *(int32_t *)(list + 0x10), from = [a[@"from"] intValue];
        NSMutableArray *out = [NSMutableArray array];
        for (int i = from; items && i < count && i < from + 12; i++) {
            uint8_t *it = items[i];
            NSMutableArray *ints = [NSMutableArray array];
            for (int k = 0; it && k < 16; k++) [ints addObject:@(*(int32_t *)(it + 4 * k))];
            [out addObject:@{@"i": @(i), @"ints": ints, @"name18": it ? FLMFpcString(*(void **)(it + 0x18)) : @""}];
        }
        reply(@{@"count": @(count), @"items": out}, nil);
    });
    // {first, last}: exactly those Playlist tracks selected (0, 0: none), as FL's own selection, no entry.
    FLMDevRegister(@"pl_select", ^(NSDictionary *a, FLMReply reply) {
        reply(@{@"ok": @(FLMPlaylistSelect([a[@"first"] intValue], [a[@"last"] intValue]))}, nil);
    });
    // {track, clips, below}: Duplicate (below 0) or the paste's step -> {error}
    FLMDevRegister(@"dup_track", ^(NSDictionary *a, FLMReply reply) {
        FLMDuplicateTrack([a[@"track"] intValue], [a[@"clips"] boolValue], [a[@"below"] intValue],
                          ^(NSString *e) { reply(@{@"error": e ?: NSNull.null}, nil); });
    });
    FLMDevRegister(@"track_copy", ^(NSDictionary *a, FLMReply reply) {
        FLMTrackCopy([a[@"track"] intValue], [a[@"clips"] boolValue]);
        reply(FLMTrackCopyState(), nil);
    });
    FLMDevRegister(@"track_paste", ^(NSDictionary *a, FLMReply reply) {
        FLMTrackPaste([a[@"track"] intValue], ^(NSString *e) { reply(@{@"error": e ?: NSNull.null}, nil); });
    });
    // ---- sync patterns ----
    FLMDevRegister(@"sync_flags", ^(NSDictionary *a, FLMReply reply) {
        NSMutableArray *on = [NSMutableArray array];
        [FLMSyncPatterns() enumerateIndexesUsingBlock:^(NSUInteger p, BOOL *stop) { [on addObject:@(p)]; }];
        FLMModel *m = FLMModelRead();
        NSMutableArray *legacy = [NSMutableArray array];
        [(m ? FLMSyncLegacyPatterns(m) : [NSIndexSet indexSet]) enumerateIndexesUsingBlock:^(NSUInteger p, BOOL *stop) { [legacy addObject:@(p)]; }];
        // The homes by the rule now and by the rule before sync patterns (a lane of one instrument): a project saved
        // before sync patterns opens with its legacy patterns on (FLMSyncLegacyPatterns), which keeps them equal.
        NSMutableDictionary *now = [NSMutableDictionary dictionary], *old = [NSMutableDictionary dictionary];
        [(m ? FLMChannelHomes(m) : @{}) enumerateKeysAndObjectsUsingBlock:^(NSNumber *c, NSNumber *t, BOOL *stop) { now[c.stringValue] = t; }];
        if (m) {
            m.patternFlags = NO;
            [FLMChannelHomes(m) enumerateKeysAndObjectsUsingBlock:^(NSNumber *c, NSNumber *t, BOOL *stop) { old[c.stringValue] = t; }];
        }
        NSMutableDictionary *r = [@{@"patterns": on, @"legacy": legacy, @"ready": @(FLMPatternSyncReady()), @"homes": now,
                                    @"homes_before": old, @"plain": @(FLMPlaylistDefaultColor())} mutableCopy];
        uint8_t *info = FLMAnchor(@"sync_pattern_info");
        NSInteger stride = FLMAnchorField(@"pattern_stride"), colored = FLMAnchorField(@"sync_pattern_colored");
        int p = [a[@"pattern"] intValue];
        if (info && stride > 0 && colored >= 0 && p >= 1 && p <= 999)  // {pattern}: its color and whether it is its own
            r[@"pattern_color"] = @(*(uint32_t *)(info + p * stride + 8) & 0xFFFFFF), r[@"pattern_colored"] = @(info[p * stride + colored]);
        reply(r, nil);
    });
    FLMDevRegister(@"sync_toggle", ^(NSDictionary *a, FLMReply reply) {  // {pattern} -> {error}: the switch as its command runs it
        FLMSyncPatternToggle([a[@"pattern"] intValue], ^(NSString *e) { reply(@{@"error": e ?: NSNull.null}, nil); });
    });
    FLMDevRegister(@"sync_file_patch", ^(NSDictionary *a, FLMReply reply) {  // {from, to, patterns} -> {error}
        NSMutableIndexSet *set = [NSMutableIndexSet indexSet];
        for (NSNumber *p in a[@"patterns"]) [set addIndex:p.unsignedIntegerValue];
        reply(@{@"error": FLMPatternFilePatchDev(a[@"from"], a[@"to"], set) ?: NSNull.null}, nil);
    });
    FLMDevRegister(@"sync_icon", ^(NSDictionary *a, FLMReply reply) { reply(FLMPatternIconsState(), nil); });
    FLMDevRegister(@"ghost", ^(NSDictionary *a, FLMReply reply) {  // {hold: [x, y] window points y up | wheel: n | release: 1}
        if (a[@"hold"]) FLMPatternGhostDevHold(NSMakePoint([a[@"hold"][0] doubleValue], [a[@"hold"][1] doubleValue]));
        if (a[@"hold_track"]) FLMPatternGhostDevHoldAt([a[@"hold_track"] intValue], [a[@"tick"] doubleValue]);
        if (a[@"wheel"]) FLMPatternGhostDevWheel([a[@"wheel"] intValue]);
        if (a[@"release"]) FLMPatternGhostDevRelease();
        if (a[@"drop"]) FLMPatternGhostDevDrop();
        reply(FLMPatternGhostState(), nil);
    });
    // {pattern, on, default_color}: the byte only, no entry (a check's fixture); default_color: FL's setter given FL's
    // default pattern color, so the pattern has no color of its own
    FLMDevRegister(@"sync_flag", ^(NSDictionary *a, FLMReply reply) {
        int p = [a[@"pattern"] intValue];
        void (*setColor)(uint32_t, uint32_t) = FLMAnchor(@"sync_pattern_set_color");
        uint32_t *plain = FLMAnchor(@"sync_pattern_default_color");
        if ([a[@"default_color"] boolValue] && setColor && plain) setColor((uint32_t)p, *plain & 0xFFFFFF);
        reply(@{@"ok": @(FLMPatternSetSyncRaw(p, [a[@"on"] boolValue])), @"refusals": @(FLMPatternGuardRefusals())}, nil);
    });
    FLMDevRegister(@"sync_icon_click", ^(NSDictionary *a, FLMReply reply) { reply(@{@"ok": @(FLMPatternIconsClickDev())}, nil); });
    FLMDevRegister(@"picker_state", ^(NSDictionary *a, FLMReply reply) { reply(FLMPickerState(), nil); });
    // {kind: 0 generator | 1 effect, name}: that item of the open picker loaded as FL's click loads it -> {error}
    FLMDevRegister(@"picker_pick", ^(NSDictionary *a, FLMReply reply) {
        reply(@{@"error": FLMPickerPickDev([a[@"kind"] intValue], [a[@"name"] description] ?: @"") ?: NSNull.null}, nil);
    });
    FLMDevRegister(@"instr_menu_state", ^(NSDictionary *a, FLMReply reply) { reply(FLMInstrumentMenuState(), nil); });
    FLMDevRegister(@"instr_channels", ^(NSDictionary *a, FLMReply reply) { reply(@{@"channels": FLMInstrumentChannels()}, nil); });
    // What state_dump leaves out and the step writes: every channel's name, color and target; every named or linked
    // pattern's name, color and link (TPatInfo: color at +0x08, link at +0x18).
    FLMDevRegister(@"instr_dump", ^(NSDictionary *a, FLMReply reply) {
        NSMutableArray *channels = [NSMutableArray array], *patterns = [NSMutableArray array];
        for (int c = 0, n = FLMChannelCount(); c < n; c++) {
            NSDictionary *info = FLMNativeChannelInfo(c);
            [channels addObject:@{@"name": info[@"name"] ?: @"?", @"color": @(FLMChannelColor(c)), @"mixer": @(FLMChannelMixer(c))}];
        }
        uint8_t *info = FLMAnchor(@"sync_pattern_info");
        NSInteger stride = FLMAnchorField(@"pattern_stride");
        int *current = FLMAnchor(@"sync_pattern_current");
        for (int p = 1; info && stride > 0 && p <= 999; p++) {
            NSString *name = FLMNativePatternName(p) ?: @"";
            int32_t link = *(int32_t *)(info + p * stride + 0x18);
            uint32_t color = *(uint32_t *)(info + p * stride + 0x08);
            BOOL named = name.length && ![name isEqual:[NSString stringWithFormat:@"Pattern %d", p]];
            if (named || link >= 0) [patterns addObject:@{@"i": @(p), @"name": name, @"color": @(color), @"link": @(link)}];
        }
        reply(@{@"channels": channels, @"patterns": patterns, @"current": @(current ? *current : -1)}, nil);
    });
}
