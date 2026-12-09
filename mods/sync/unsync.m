// Unsync marks (unsync.h): read and written in FL's track records, and FL's default-track test hooked so its saver
// keeps an empty marked track.
#import "unsync.h"
#import "anchors.h"
#import "fl_playlist.h"
#import "inline_hook.h"
#import "log.h"

static NSInteger gBase = -1, gStride, gMode, gLink;  // FL's track record: first record, stride, mode and +0xb8 offsets
static void *(*gArrangement)(void);

static BOOL fields(void) {
    if (gBase >= 0) return YES;
    NSDictionary<NSString *, NSNumber *> *f = FLMAnchorFields(@[@"track_record_base", @"playlist_track_stride", @"playlist_track_mode",
                                                                @"track_link_b8"]);
    gArrangement = FLMAnchor(@"playlist_current_arrangement");
    if (!f || !gArrangement) return NO;
    gStride = f[@"playlist_track_stride"].integerValue;
    gMode = f[@"playlist_track_mode"].integerValue;
    gLink = f[@"track_link_b8"].integerValue;
    gBase = f[@"track_record_base"].integerValue;
    return YES;
}

static BOOL marked(const uint8_t *arr, int track) {
    const uint8_t *rec = arr + gBase + track * gStride;
    return *(const int32_t *)(rec + gMode) == 0 && *(const int32_t *)(rec + gLink) == 0;
}

BOOL FLMUnsyncMarked(NSDictionary *row) { return [row[@"mode"] intValue] == 0 && [row[@"b8"] intValue] == 0; }

BOOL FLMUnsyncSet(int track, BOOL on) { return FLMPlaylistSetFreeLink(track, on ? 0 : -1); }

typedef uint64_t (*IsDefaultFn)(uint8_t *arr, uint32_t track);
static IsDefaultFn origIsDefault;

// FL's default-track test, asked by its project saver only: a marked track is never "default", so its record is saved.
static uint64_t isDefaultHook(uint8_t *arr, uint32_t track) {
    uint64_t r = origIsDefault(arr, track);
    return (r & 0xff) && arr && track >= 1 && track <= 500 && marked(arr, (int)track) ? 0 : r;
}

BOOL FLMUnsyncStart(void) {
    static BOOL started, ok;
    if (started) return ok;
    started = YES;
    ok = fields() && FLMInlineHookAnchor(@"playlist_track_is_default", (void *)isDefaultHook, (void **)&origIsDefault);
    if (!ok) FLMLog(@"unsync: FL's saver test not hooked: an empty unsync track would lose its mark when saved");
    return ok;
}

// Any thread: FLMUnsyncStart (main thread) set the fields; before that, no pairs (-1, 0).
int FLMUnsyncLiveRank(int track) {
    const uint8_t *arr = gBase >= 0 && track >= 1 && track <= 500 ? gArrangement() : NULL;
    if (!arr || marked(arr, track)) return -1;
    int unsync = 0;
    for (int t = 1; t < track; t++) unsync += marked(arr, t);
    return track - unsync;
}

int FLMUnsyncLiveTrack(int strip) {
    const uint8_t *arr = gBase >= 0 && strip >= 1 ? gArrangement() : NULL;
    for (int t = 1, k = 0; arr && t <= 500; t++)
        if (!marked(arr, t) && ++k == strip) return t;
    return 0;
}
