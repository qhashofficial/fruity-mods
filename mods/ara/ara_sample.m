// FL's sample frames read in place (ara_sample.h): one entry per FL sample object a source reads, a count of the reads
// in flight, silence once FL frees the frames.
#import "ara_sample.h"

#import <sched.h>
#import <stdatomic.h>

struct FLMARASample {
    void *sample;
    _Atomic int readers;
    _Atomic bool gone;
    FLMARASample *next;
};

static FLMARASampleLayout gLayout;
static _Atomic(FLMARASample *) gEntries;  // pushed on the main thread only, never freed (32 bytes per sample ever read)

void FLMARASampleSetLayout(const FLMARASampleLayout *layout) { gLayout = *layout; }

FLMARASample *FLMARASampleServe(void *sample) {
    for (FLMARASample *e = atomic_load(&gEntries); e; e = e->next)
        if (e->sample == sample && !atomic_load(&e->gone)) return e;
    FLMARASample *e = calloc(1, sizeof *e);
    e->sample = sample;
    e->next = atomic_load(&gEntries);
    atomic_store(&gEntries, e);
    return e;
}

void *FLMARASampleObject(FLMARASample *entry) { return entry->sample; }
BOOL FLMARASampleGone(FLMARASample *entry) { return atomic_load(&entry->gone); }

static bool readFrames(uint8_t *sample, int64_t position, int64_t count, int channels, void *const buffers[], bool use64) {
    int sourceChannels = sample[gLayout.channels], format = sample[gLayout.format];
    int64_t frames = *(int64_t *)(sample + gLayout.frames);
    int bps = format < 6 ? gLayout.formatBytes[format] : 0;
    int64_t first = MAX(position, 0), last = MIN(position + count, frames) - 1;
    if (!bps || sourceChannels < channels) return false;
    if (last < first) return true;  // all of it past FL's frames: silence
    uint64_t range[4] = {0};
    gLayout.init(range);
    const uint8_t *p = gLayout.pointer(range, sample, first, last);
    if (p)
        for (int64_t i = first; i <= last; i++) {
            const uint8_t *frame = p + (size_t)(i - first) * (size_t)(sourceChannels * bps);
            for (int c = 0; c < channels; c++) {
                const uint8_t *q = frame + c * bps;
                double v;
                switch (format) {  // TWAVSample's format index
                    case 1: v = *(const float *)q; break;
                    case 2: v = *(const double *)q; break;
                    case 3: v = (int8_t)q[0] / 128.0; break;
                    case 5: v = (int32_t)((uint32_t)q[0] << 8 | (uint32_t)q[1] << 16 | (uint32_t)q[2] << 24) / 2147483648.0; break;
                    default: v = *(const int16_t *)q / 32768.0; break;  // 0 and 4: 16-bit
                }
                if (use64) ((double *)buffers[c])[i - position] = v;
                else ((float *)buffers[c])[i - position] = (float)v;
            }
        }
    gLayout.done(range);
    return p != NULL;
}

bool FLMARASampleRead(void *entry, int64_t position, int64_t count, int channels, void *const buffers[], bool use64) {
    FLMARASample *e = entry;
    for (int c = 0; c < channels; c++) memset(buffers[c], 0, (size_t)count * (use64 ? sizeof(double) : sizeof(float)));
    atomic_fetch_add(&e->readers, 1);  // then `gone`: FLMARASampleFreeing sets `gone`, then waits for readers (both seq_cst)
    bool ok = !atomic_load(&e->gone) && readFrames(e->sample, position, count, channels, buffers, use64);
    atomic_fetch_sub(&e->readers, 1);
    if (!ok)
        for (int c = 0; c < channels; c++) memset(buffers[c], 0, (size_t)count * (use64 ? sizeof(double) : sizeof(float)));
    return true;  // silence for what FL no longer has: the plug-in keeps going, the source is refreshed on the main thread
}

BOOL FLMARASampleFreeing(void *sample) {
    BOOL served = NO;
    for (FLMARASample *e = atomic_load(&gEntries); e; e = e->next) {
        if (e->sample != sample || atomic_load(&e->gone)) continue;
        atomic_store(&e->gone, true);
        while (atomic_load(&e->readers) > 0) sched_yield();  // a read is one range of frames: microseconds
        served = YES;
    }
    return served;
}
