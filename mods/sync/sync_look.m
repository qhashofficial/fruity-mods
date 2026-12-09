// Sync mode's two-way look and selection (sync_look.h): snapshots of every track's and strip's name and color, the pass
// that sends a change across, and FL's selection setters hooked.
#import "sync_look.h"
#import "sync_core.h"
#import <QuartzCore/QuartzCore.h>
#import "anchors.h"
#import "derive.h"
#import "dev.h"
#import "fl_mixer.h"
#import "fl_playlist.h"
#import "fl_undo.h"
#import "fpc.h"
#import "hooks.h"
#import "inline_hook.h"
#import "log.h"
#import "settings.h"

// ---- looks ----

// Every Playlist track's and strip's name and color at one moment.
@interface FLMLooks : NSObject {
  @public
    uint32_t plColor[501];  // FL's value per track (BGR), index 0 unused
    uint32_t mxColor[502];  // per strip, FLMNoColor for FL's default
}
@property NSArray<NSString *> *pl, *mx;  // stored names, "" unnamed; pl 0…500, mx 0…last
@property int last;                      // FL's last insert
@end

@implementation FLMLooks
@end

static FLMLooks *gLooks;  // the snapshot the next pass compares with
static FLMLooks *gBase;   // the snapshot at the watcher's baseline (FLMSyncLookTake)

static FLMLooks *readLooks(void) {
    FLMLooks *l = [FLMLooks new];
    const void *names[501];
    int last = MIN(FLMMixerLastInsert(), 500);
    if (last < 0 || !FLMPlaylistLooks(names, l->plColor)) return nil;
    NSMutableArray *pl = [NSMutableArray arrayWithCapacity:501], *mx = [NSMutableArray arrayWithCapacity:(NSUInteger)last + 1];
    for (int i = 0; i <= 500; i++) [pl addObject:FLMFpcString(names[i])];
    for (int s = 0; s <= last; s++) {
        NSString *name = FLMMixerName(s);
        if (!name) return nil;
        [mx addObject:name];
        l->mxColor[s] = FLMMixerColor(s);
    }
    l.pl = pl;
    l.mx = mx;
    l.last = last;
    return l;
}

void FLMSyncLookTake(void) { gLooks = gBase = readLooks(); }

id FLMSyncLooksBaseline(void) { return gBase; }
id FLMSyncLooksNow(void) { return readLooks(); }

void FLMSyncLooksPut(id looks) {
    FLMLooks *l = looks;
    int last = MIN(l.last, FLMMixerLastInsert());
    for (int s = 1; l && s <= last; s++) {
        NSString *name = FLMMixerName(s);
        uint32_t color = FLMMixerColor(s);
        if (!name) return;
        if (![name isEqual:l.mx[s]] || color != l->mxColor[s])
            FLMStripSetLook(s, [name isEqual:l.mx[s]] ? nil : l.mx[s], color == l->mxColor[s] ? nil : @(l->mxColor[s]));
    }
}

int FLMSyncLookAll(FLMModel *pairs, BOOL apply) {
    FLMLooks *now = readLooks();
    uint32_t none = FLMPlaylistDefaultColor();
    int n = 0;
    for (int s = 1; now && s <= now.last; s++) {
        int t = FLMStripTrack(pairs, s);
        // its own strip only (FL keeps an audio track's linked one)
        if (!t || FLMTrackStrip(pairs, t, YES) != s) continue;
        uint32_t color = now->plColor[t] == none ? FLMNoColor : now->plColor[t];
        // the strip shows its track's name: none stored
        BOOL named = now.mx[(NSUInteger)s].length > 0, colored = now->mxColor[s] != color;
        if (!named && !colored) continue;
        n++;
        if (apply) FLMStripSetLook(s, named ? @"" : nil, colored ? @(color) : nil);
    }
    if (apply && n) {
        gLooks = gBase = readLooks();
        FLMLog(@"sync: %d strips take their tracks' names and colors", n);
    }
    return n;
}

NSDictionary<NSNumber *, NSArray *> *FLMSyncLooksChanged(id looks) {
    FLMLooks *was = looks, *now = readLooks();
    if (!was || !now || was.last != now.last) return nil;
    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    for (int s = 1; s <= now.last; s++)
        if (![was.mx[s] isEqual:now.mx[s]] || was->mxColor[s] != now->mxColor[s]) out[@(s)] = @[was.mx[s], @(was->mxColor[s])];
    return out;
}

void FLMSyncLookStrips(FLMModel *after, NSIndexSet *tracks) {
    uint32_t none = FLMPlaylistDefaultColor();
    for (NSUInteger i = tracks.firstIndex; i != NSNotFound; i = [tracks indexGreaterThanIndex:i]) {
        FLMTrack *t = [after track:(int)i];
        int s = FLMOwnStrip(after, (int)i);
        if (!t || s < 1) continue;
        uint32_t color = t.color == none ? FLMNoColor : t.color;
        BOOL named = FLMMixerName(s).length > 0, colored = FLMMixerColor(s) != color;  // a strip stores no name
        if ((named || colored) && FLMStripSetLook(s, named ? @"" : nil, colored ? @(color) : nil))
            FLMLog(@"sync: mixer %d takes Playlist track %lu's look", s, (unsigned long)i);
    }
}

static NSString *plLook(FLMLooks *l, NSUInteger i) { return [NSString stringWithFormat:@"%06x %@", l->plColor[i], l.pl[i]]; }
static NSString *mxLook(FLMLooks *l, NSUInteger s) { return [NSString stringWithFormat:@"%08x %@", l->mxColor[s], l.mx[s]]; }

// Two or more changed places that only swapped looks among themselves: FL moved tracks or strips, nobody renamed them.
static BOOL swapped(NSIndexSet *changed, FLMLooks *was, FLMLooks *now, NSString *(*look)(FLMLooks *, NSUInteger)) {
    if (changed.count < 2) return NO;
    NSMutableArray *a = [NSMutableArray array], *b = [NSMutableArray array];
    [changed enumerateIndexesUsingBlock:^(NSUInteger i, BOOL *stop) {
        [a addObject:look(was, i)];
        [b addObject:look(now, i)];
    }];
    return [[a sortedArrayUsingSelector:@selector(compare:)] isEqual:[b sortedArrayUsingSelector:@selector(compare:)]];
}

// Strip -> the Playlist tracks showing it (Sync's rule).
static NSDictionary<NSNumber *, NSMutableIndexSet *> *tracksByStrip(FLMModel *pairs, int last) {
    NSMutableDictionary<NSNumber *, NSMutableIndexSet *> *out = [NSMutableDictionary dictionary];
    // past it, a track shows no insert
    int lastRow = MAX((int)pairs.tracks.count, FLMStripTrack(pairs, MIN(last, pairs.mixerLast)));
    for (int t = 1; t <= MIN(500, lastRow); t++) {
        int s = FLMTrackStrip(pairs, t, YES);
        if (s < 1) continue;
        if (!out[@(s)]) out[@(s)] = [NSMutableIndexSet indexSet];
        [out[@(s)] addIndex:(NSUInteger)t];
    }
    return out;
}

static NSDictionary *pick(FLMLooks *l, NSIndexSet *tracks, NSIndexSet *strips) {
    NSMutableDictionary *pl = [NSMutableDictionary dictionary], *mx = [NSMutableDictionary dictionary];
    [tracks enumerateIndexesUsingBlock:^(NSUInteger t, BOOL *stop) { pl[@(t)] = @[l.pl[t], @(l->plColor[t])]; }];
    [strips enumerateIndexesUsingBlock:^(NSUInteger s, BOOL *stop) { mx[@(s)] = @[l.mx[s], @(l->mxColor[s])]; }];
    return @{@"pl": pl, @"mx": mx};
}

static void put(NSDictionary *looks) {
    [looks[@"mx"] enumerateKeysAndObjectsUsingBlock:^(NSNumber *s, NSArray *v, BOOL *stop) { FLMStripSetLook(s.intValue, v[0], v[1]); }];
    [looks[@"pl"] enumerateKeysAndObjectsUsingBlock:^(NSNumber *t, NSArray *v, BOOL *stop) { FLMPlaylistSetNameColor(t.intValue, v[0], v[1]); }];
}

// A group track's color changed in this pass (FL recolored it, or its strip whose color crossed to it): its tracks
// whose side (Playlist track, strip) is still in the group's old shade take the new one, in the same entry (Group
// colors), so a track that leaves later drops the group's shade. A side recolored in the same entry keeps the color it
// got.
static void followGroups(FLMModel *pairs, FLMLooks *was, NSMutableIndexSet *tracks, NSMutableIndexSet *strips) {
    NSString *mode = [FLMSettings.shared.all[@"group_colors"] description] ?: @"children";
    FLMLooks *now = [mode isEqual:@"off"] ? nil : readLooks();
    for (FLMTrack *p in now ? pairs.tracks : @[]) {
        NSArray<FLMTrack *> *kids = FLMChildren(pairs, p);
        uint32_t from = was->plColor[p.index], to = now->plColor[p.index];
        if (!kids.count || from == to) continue;
        for (FLMTrack *c in kids) {
            int i = c.index, s = FLMOwnStrip(pairs, i);
            NSNumber *pl = was->plColor[i] == now->plColor[i] ? FLMDeriveRecolor(was->plColor[i], from, to, mode) : nil;
            if (pl && FLMPlaylistSetNameColor(i, nil, pl)) [tracks addIndex:(NSUInteger)i];
            BOOL strip = s >= 1 && s <= MIN(was.last, now.last) && was->mxColor[s] == now->mxColor[s];
            NSNumber *mx = strip ? FLMDeriveRecolor(was->mxColor[s], from, to, mode) : nil;
            if (mx && FLMStripSetLook(s, nil, mx)) [strips addIndex:(NSUInteger)s];
            if (pl || mx) FLMLog(@"sync: track %d follows its group's color", i);
        }
    }
}

static NSString *what(BOOL named, BOOL colored) { return named && colored ? @"name and color" : named ? @"name" : @"color"; }

// FL's entries for a rename or recolor by the user (its dialogs, its Random color): only these let a look cross. Any
// other entry (Split pattern, an instrument track FL made, its linking) names and colors tracks and strips by itself.
static BOOL userLookEntry(NSString *name) {
    return [name isEqual:@"name/color/icon playlist track(s)"] || [name isEqual:@"name/color/icon mixer track(s)"];
}

void FLMSyncLookPass(FLMModel *pairs, BOOL flEntry) {
    FLMLooks *was = gLooks, *now = readLooks();
    gLooks = now;
    if (!was || !now || was.last != now.last) return;  // strips inserted or deleted: their looks went with them
    if (flEntry && !userLookEntry(FLMUndoNewestName() ?: @"")) return;  // FL named or colored something itself
    // Colors cross only with FL's own recolor entry (a dialog, Random color): FL changes colors by itself without one
    // (every track at once, repeatedly, after the Channel rack's group filter changed), and the mod's own reads (its
    // theme colors) must never make a color cross. Names still cross without an entry (a script rename).
    BOOL colorsCross = flEntry;
    NSUInteger recolored = 0;
    NSMutableIndexSet *pl = [NSMutableIndexSet indexSet], *mx = [NSMutableIndexSet indexSet];
    for (int i = 1; i <= 500; i++) {
        BOOL colored = was->plColor[i] != now->plColor[i];
        recolored += colored;
        if ((colorsCross && colored) || ![was.pl[i] isEqual:now.pl[i]]) [pl addIndex:(NSUInteger)i];
    }
    for (int s = 1; s <= now.last; s++) {
        BOOL colored = was->mxColor[s] != now->mxColor[s];
        recolored += colored;
        if ((colorsCross && colored) || ![was.mx[s] isEqual:now.mx[s]]) [mx addIndex:(NSUInteger)s];
    }
    if (recolored && !colorsCross) FLMLogDebug(@"sync: %lu colors changed without FL's recolor entry: left as they are", (unsigned long)recolored);
    if (!pl.count && !mx.count) return;
    if (swapped(pl, was, now, plLook)) [pl removeAllIndexes];
    if (swapped(mx, was, now, mxLook)) [mx removeAllIndexes];
    uint32_t none = FLMPlaylistDefaultColor();  // a track's color that stands for a strip without its own
    NSMutableIndexSet *tracks = [NSMutableIndexSet indexSet], *strips = [NSMutableIndexSet indexSet];
    [pl enumerateIndexesUsingBlock:^(NSUInteger i, BOOL *stop) {
        int s = FLMTrackStrip(pairs, (int)i, YES);
        if (s < 1 || s > now.last || [mx containsIndex:(NSUInteger)s]) return;  // no strip, or both sides changed
        BOOL named = ![was.pl[i] isEqual:now.pl[i]], colored = colorsCross && was->plColor[i] != now->plColor[i];
        NSNumber *color = colored ? @(now->plColor[i] == none ? FLMNoColor : now->plColor[i]) : nil;
        // A track's own strip shows its name (none stored there); an audio track's linked strip takes it as FL does.
        BOOL own = s == FLMOwnStrip(pairs, (int)i);
        NSString *name = !named ? nil : own ? (now.mx[s].length ? @"" : nil) : now.pl[i];
        if (!name && !color) return;
        if (!(own ? FLMStripSetLook(s, name, color) : FLMMixerSetNameColor(s, name, color))) return;
        FLMLog(@"sync: mixer %d takes Playlist track %d's %@", s, (int)i, what(named, colored));
        [tracks addIndex:i];
        [strips addIndex:(NSUInteger)s];
    }];
    NSDictionary<NSNumber *, NSMutableIndexSet *> *showing = mx.count ? tracksByStrip(pairs, now.last) : @{};
    [mx enumerateIndexesUsingBlock:^(NSUInteger s, BOOL *stop) {
        if ([strips containsIndex:s]) return;
        BOOL named = ![was.mx[s] isEqual:now.mx[s]], colored = colorsCross && was->mxColor[s] != now->mxColor[s] && none != FLMNoColor;
        NSNumber *color = colored ? @(now->mxColor[s] == FLMNoColor ? none : now->mxColor[s]) : nil;
        if (!named && !color) return;
        [showing[@(s)] enumerateIndexesUsingBlock:^(NSUInteger t, BOOL *stop2) {
            if ([pl containsIndex:t] || !FLMPlaylistSetNameColor((int)t, named ? now.mx[s] : nil, color)) return;
            // the name is the track's now: none stays stored on its own strip
            if (named && FLMOwnStrip(pairs, (int)t) == (int)s && now.mx[s].length) FLMStripSetLook((int)s, @"", nil);
            FLMLog(@"sync: Playlist track %d takes mixer %d's %@", (int)t, (int)s, what(named, colored));
            [tracks addIndex:t];
            [strips addIndex:s];
        }];
    }];
    if (colorsCross) followGroups(pairs, was, tracks, strips);
    if (!tracks.count && !strips.count) return;
    FLMLooks *after = readLooks();  // with what FL handed on itself (an audio track's mixer track): nothing comes back
    if (!after) return;
    gLooks = after;
    if (!flEntry) return;
    // Both sides, whatever FL's entry restores itself: the undo runs before FL's, the redo after.
    NSDictionary *before = pick(was, tracks, strips), *done = pick(after, tracks, strips);
    FLMUndoPayload(^{ put(before); }, ^{ put(done); });
}

// ---- selection ----

static NSIndexSet *gPlSel, *gMxSel;  // FL's selections at the last pass, nil: none yet
static int gMxCur = -1;

void FLMSyncSelectTake(void) {
    gPlSel = FLMPlaylistSelection();
    gMxSel = FLMMixerSelection();
    gMxCur = FLMMixerCurrent();
}

void FLMSyncForget(void) {
    gLooks = nil;
    gPlSel = gMxSel = nil;
}

static NSString *list(NSIndexSet *set) {  // for the log: "1-3,7"
    NSMutableArray *parts = [NSMutableArray array];
    [set enumerateRangesUsingBlock:^(NSRange r, BOOL *stop) {
        [parts addObject:r.length == 1 ? [NSString stringWithFormat:@"%lu", (unsigned long)r.location]
                                       : [NSString stringWithFormat:@"%lu-%lu", (unsigned long)r.location, (unsigned long)NSMaxRange(r) - 1]];
    }];
    return [NSString stringWithFormat:@"[%@]", [parts componentsJoinedByString:@","]];
}

// The clicked track (the one newly selected, or the only one) becomes FL's current mixer track; the others' strips join
// it.
static void toMixer(FLMModel *pairs, NSIndexSet *pl, NSIndexSet *was) {
    NSMutableIndexSet *added = [pl mutableCopy];
    [added removeIndexes:was];
    int clicked = added.count ? (int)added.firstIndex : pl.count == 1 ? (int)pl.firstIndex : 0;
    int strip = clicked ? FLMTrackStrip(pairs, clicked, YES) : -1;
    if (strip < 1 || !FLMMixerSelectRepaint(strip, NO)) return;
    [pl enumerateIndexesUsingBlock:^(NSUInteger t, BOOL *stop) {
        int s = FLMTrackStrip(pairs, (int)t, YES);
        if (s >= 1 && s != strip) FLMMixerSelectRepaint(s, YES);
    }];
    FLMLogDebug(@"sync: Playlist track %d selected: mixer %d (%lu tracks)", clicked, strip, (unsigned long)pl.count);
}

static void toPlaylist(FLMModel *pairs, NSIndexSet *mx, int current) {
    NSDictionary<NSNumber *, NSMutableIndexSet *> *showing = tracksByStrip(pairs, FLMMixerLastInsert());
    if (current < 1 || ![mx containsIndex:(NSUInteger)current] || !showing[@(current)]) return;  // no track shows it
    NSMutableIndexSet *tracks = [NSMutableIndexSet indexSet];
    [mx enumerateIndexesUsingBlock:^(NSUInteger s, BOOL *stop) {
        if (showing[@(s)]) [tracks addIndexes:showing[@(s)]];
    }];
    if (FLMPlaylistSelectRepaint(tracks)) FLMLogDebug(@"sync: mixer %d selected: %lu Playlist tracks", current, (unsigned long)tracks.count);
}

// FL's own selection setters, hooked: whatever selects (a click, a drag over the headers or strips, a key, FL's own
// code), the pass runs once FL's handler has returned, in the same run-loop turn, several calls coalesced.
typedef void (*PlaylistSelectFn)(const void *arr, int track, int mode);
typedef void (*MixerSelectFn)(void *form, int track, int arg);
static PlaylistSelectFn origPlaylistSelect;
static MixerSelectFn origMixerCurrent, origMixerSelect;
static void (^gOnSelect)(void);
static NSMutableArray<dispatch_block_t> *gOnSetter;
static BOOL gSelectQueued;
static CFTimeInterval gSelectAt;

static void selectionChanged(void) {
    if (!NSThread.isMainThread) return;
    for (dispatch_block_t block in [gOnSetter copy]) block();
    if (gSelectQueued || !gOnSelect) return;
    gSelectQueued = YES;
    gSelectAt = CACurrentMediaTime();
    dispatch_async(dispatch_get_main_queue(), ^{
        gSelectQueued = NO;
        gOnSelect();
        FLMLogDebug(@"sync select: mirrored %.2f ms after FL's setter", (CACurrentMediaTime() - gSelectAt) * 1000);
    });
}

static void playlistSelectHook(const void *arr, int track, int mode) {
    origPlaylistSelect(arr, track, mode);
    selectionChanged();
}

static void mixerCurrentHook(void *form, int track, int flags) {
    origMixerCurrent(form, track, flags);
    selectionChanged();
}

static void mixerSelectHook(void *form, int track, int selected) {
    origMixerSelect(form, track, selected);
    selectionChanged();
}

void FLMSyncSelectOnSetter(dispatch_block_t block) {
    if (!gOnSetter) gOnSetter = [NSMutableArray array];
    [gOnSetter addObject:[block copy]];
}

BOOL FLMSyncSelectHook(void (^onSelect)(void)) {
    gOnSelect = [onSelect copy];
    BOOL pl = FLMInlineHookAnchor(@"playlist_select", (void *)playlistSelectHook, (void **)&origPlaylistSelect);
    BOOL current = FLMInlineHookAnchor(@"mixer_set_current", (void *)mixerCurrentHook, (void **)&origMixerCurrent);
    BOOL mx = FLMInlineHookAnchor(@"mixer_select", (void *)mixerSelectHook, (void **)&origMixerSelect);
    return pl && current && mx;
}

void FLMSyncSelectPass(FLMModel *pairs) {
    NSIndexSet *pl = FLMPlaylistSelection(), *mx = FLMMixerSelection();
    int current = FLMMixerCurrent();
    if (!pl || !mx) return;
    if (gPlSel && gMxSel) {
        BOOL plChanged = ![pl isEqual:gPlSel], mxChanged = current != gMxCur || ![mx isEqual:gMxSel];
        if (plChanged || mxChanged)
            FLMLogDebug(@"sync select: Playlist %@ -> %@, mixer %d %@ -> %d %@: %@", list(gPlSel), list(pl), gMxCur, list(gMxSel), current,
                        list(mx), plChanged ? @"to the mixer" : @"to the Playlist");
        if (plChanged) toMixer(pairs, pl, gPlSel);
        else if (mxChanged) toPlaylist(pairs, mx, current);
    }
    FLMSyncSelectTake();  // after the mod's own change: it never comes back as the user's
}

// ---- dev ----

typedef void (*SaveUndoFn)(void *mgr, const void *name, uint64_t areas, int mode);
typedef void (*SaveUndoMixerFn)(void *mgr, const void *name, int flag);

static void *undoManager(void) {
    void **global = FLMAnchor(@"undo_manager");
    return global ? *global : NULL;
}

void FLMSyncLookDevStart(void) {
    // The user's change as FL makes it: {"side": "playlist" | "mixer", "track", "random": true} runs FL's own Random
    // color of the track menu on that track alone; {"name", "color"} what FL's rename dialog does when it closes (its
    // entry "name/color/icon … track(s)", then FL's setter). Replies before Sync follows (dev `tick`).
    FLMDevRegister(@"sync_look_set", ^(NSDictionary *a, FLMReply reply) {
        BOOL playlist = [a[@"side"] isEqual:@"playlist"];
        int track = [a[@"track"] intValue];
        NSString *name = [a[@"name"] isKindOfClass:NSString.class] ? a[@"name"] : nil;
        NSNumber *color = [a[@"color"] isKindOfClass:NSNumber.class] ? a[@"color"] : nil;
        void *mgr = undoManager();
        BOOL ok = NO;
        if ([a[@"random"] boolValue]) {
            FLMEventHandler click = (FLMEventHandler)FLMResolve(playlist ? @"EEPLTrackRandomColorMenuClick" : @"SetRandomColorMenuClick",
                                                                 playlist ? @"TFruityLoopsMainForm" : @"TFXForm");
            void *form = FLMFormInstance(playlist ? @"TFruityLoopsMainForm" : @"TFXForm");
            ok = click && form && (playlist ? FLMPlaylistSelect(track, track) : FLMMixerSelectOnly(track));
            if (ok) click(form, form);  // neither handler reads its sender
        } else if (playlist) {
            SaveUndoFn save = FLMAnchor(@"undo_save");
            ok = save && mgr;
            // the areas FL's own rename entry saves
            if (ok) save(mgr, FLMFpcConstString(@"name/color/icon playlist track(s)"), 0x100000004ull, 1);
            ok = ok && FLMPlaylistSetNameColor(track, name, color);
        } else {
            SaveUndoMixerFn save = FLMAnchor(@"undo_save_mixer");
            ok = save && mgr;
            if (ok) save(mgr, FLMFpcConstString(@"name/color/icon mixer track(s)"), 0);
            ok = ok && FLMMixerSetNameColor(track, name, color);
        }
        if (ok) reply(@{}, nil);
        else reply(nil, @"sync_look_set: unavailable");
    });
    FLMDevRegister(@"selection", ^(NSDictionary *a, FLMReply reply) {
        NSArray *(^list)(NSIndexSet *) = ^NSArray *(NSIndexSet *set) {
            NSMutableArray *out = [NSMutableArray array];
            [set enumerateIndexesUsingBlock:^(NSUInteger i, BOOL *stop) { [out addObject:@(i)]; }];
            return out;
        };
        NSIndexSet *pl = FLMPlaylistSelection(), *mx = FLMMixerSelection();
        if (!pl || !mx) reply(nil, @"selection: unavailable");
        else reply(@{@"playlist": list(pl), @"mixer": list(mx), @"current": @(FLMMixerCurrent())}, nil);
    });
    // The user's click as FL runs it: {"side": "playlist", "track"} FL's header click (only it selected, FL's channel
    // and mixer follow-ups for a linked track); {"side": "mixer", "track"} FL's exclusive select
    // (mixer.setActiveTrack's flags).
    FLMDevRegister(@"select", ^(NSDictionary *a, FLMReply reply) {
        int track = [a[@"track"] intValue];
        BOOL ok;
        if ([a[@"side"] isEqual:@"playlist"]) {
            void (*select)(const void *, int, int) = FLMAnchor(@"playlist_select");
            const void *arr = FLMPlaylistArrangement();
            ok = select && arr && track >= 1 && track <= 500;
            if (ok) select(arr, track, 1);
        } else {
            void (*setCurrent)(void *, int, int) = FLMAnchor(@"mixer_set_current");
            void *form = FLMFormInstance(@"TFXForm");
            ok = setCurrent && form && track >= 1 && track <= FLMMixerLastInsert();
            if (ok) setCurrent(form, track, 0x11);
        }
        if (ok) reply(@{}, nil);
        else reply(nil, @"select: unavailable");
    });
}
