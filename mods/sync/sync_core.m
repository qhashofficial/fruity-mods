// The native Sync core (sync_core.h): FL's mixer permutation and Playlist swaps called directly, with the refreshes
// FL's own moves do after them, and strip names written into FL's mixer records.
#import "sync_core.h"
#import <QuartzCore/QuartzCore.h>
#import "anchors.h"
#import "fl_mixer.h"
#import "fpc.h"
#import "hooks.h"
#import "log.h"


void FLMRotationMap(int from, int count, int to, int32_t map[_Nonnull 502]) {
    for (int t = 0; t < 502; t++) map[t] = t;
    int lo = MIN(from, to), hi = MAX(from, to) + count - 1, k = 0;
    int32_t order[502];  // the old rows in their new order, lo..hi
    if (to < from) {
        for (int i = 0; i < count; i++) order[k++] = from + i;
        for (int r = to; r < from; r++) order[k++] = r;
    } else {
        for (int r = from + count; r < to + count; r++) order[k++] = r;
        for (int i = 0; i < count; i++) order[k++] = from + i;
    }
    for (int t = lo; t <= hi && t < 502; t++) map[t] = order[t - lo];
}

BOOL FLMMixerPermute(const int32_t map[_Nonnull 502]) {
    void (*bracket)(int) = FLMAnchor(@"mixer_ui_bracket"), (*permute)(int32_t *, int) = FLMAnchor(@"mixer_permute");
    void (*caches)(void *) = FLMAnchor(@"playlist_caches"), *(*arrangement)(void) = FLMAnchor(@"playlist_current_arrangement");
    void (*layout)(void *, int) = FLMAnchor(@"mixer_layout"), (*refresh)(void *, int) = FLMAnchor(@"mixer_strip_refresh");
    void (*after)(void) = FLMAnchor(@"mixer_after_move"), (*after2)(void) = FLMAnchor(@"mixer_after_move2");
    void (*changed)(int, int) = FLMAnchor(@"mixer_changed");
    int *current = FLMAnchor(@"mixer_current_track");
    if (!bracket || !permute || !caches || !arrangement || !layout || !refresh || !after || !after2 || !changed || !current) return NO;
    static int32_t m[502];
    int32_t dst[502];
    for (int t = 0; t < 502; t++) dst[m[t] = map[t]] = t;
    void *form = FLMFormInstance(@"TFXForm");
    bracket(1);  // as FL's MoveSelected: its UI bracket around the permutation, then its views follow
    int cur = *current >= 0 && *current < 502 ? dst[*current] : *current;
    permute(m, 0);
    *current = cur;
    caches(arrangement());
    if (form) {
        layout(form, 0xc);
        refresh(form, cur);
    }
    after();
    changed(7, 0);
    after2();
    bracket(0);
    return YES;
}

BOOL FLMPlaylistRotate(int from, int count, int to) {
    void *(*arrangement)(void) = FLMAnchor(@"playlist_current_arrangement");
    void (*swap)(void *, int, int) = FLMAnchor(@"playlist_swap");
    if (!arrangement || !swap || from < 1 || count < 1 || to < 1 || to + count - 1 > 500 || from + count - 1 > 500) return NO;
    void *arr = arrangement();
    if (to < from)  // each row above the block goes below it
        for (int r = from - 1; r >= to; r--)
            for (int x = r; x < r + count; x++) swap(arr, x, x + 1);
    else
        for (int r = from + count; r < to + count; r++)  // each row below goes above it
            for (int x = r; x > r - count; x--) swap(arr, x - 1, x);
    // The swap moves each record whole, its cached layout (top +0x90, height +0x94, header rects) included, so the
    // rows keep their old places: FL draws and hit-tests them there until a layout. FL's Move up/down lays out right
    // after its swaps: Refresh, then Update (the layout, the header column's and the grid's repaint, the scroll
    // extent).
    FLMPlaylistRelayout();
    return YES;
}

void FLMPlaylistRelayout(void) {
    void (*refresh)(void *) = FLMAnchor(@"playlist_refresh"), (*update)(void *) = FLMAnchor(@"playlist_update");
    void **form = FLMAnchor(@"playlist_form");
    if (refresh && update && form && *form) {
        refresh(*form);
        update(*form);
    }
}

BOOL FLMStripSetLook(int strip, NSString *name, NSNumber *color) {
    uint8_t *records = FLMAnchor(@"mixer_tracks");
    void (*repaint)(void *, int) = FLMAnchor(@"mixer_strip_repaint");
    NSInteger stride = FLMAnchorField(@"mixer_track_stride"), off = FLMAnchorField(@"mixer_track_name");
    void (*release)(void **) = FLMAnchor(@"fpc_unicodestr_release");
    void (*changed)(int, int) = FLMAnchor(@"mixer_changed");
    if (!repaint || !records || stride <= 0 || off < 0 || !release || !changed || strip < 1 || strip > FLMMixerLastInsert()) return NO;
    if (color && !FLMMixerSetNameColor(strip, nil, color)) return NO;
    if (!name) return YES;
    uint8_t *rec = records + strip * stride;
    void **field = (void **)(rec + off);
    release(field);  // FL's own decrement; a constant (refcount -1) is never freed, so FL may release ours later
    *field = name.length ? (void *)FLMFpcConstString(name) : NULL;
    repaint(rec, 0);
    changed(0x18, 0);
    return YES;
}
