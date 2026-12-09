// FL's sample frames read in place by ARA's audio readers, no copy: each read goes through FL's own range reader on the
// reading thread, as FL's mixer threads read a sample; FL freeing or replacing a sample's frames (its FreeData, hooked)
// first waits for the reads in flight, and later reads of that sample give silence until the source is given FL's new
// frames. Independent of FL's anchors: the layout comes from the caller (ara_fl.m, or a test).
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// FL's TWAVSample as a read needs it: FL's range reader and the offsets of the sample's fields (from the anchors).
typedef struct {
    void (*_Nullable init)(void *range);  ///< `range`: 4 words of the caller's
    /// Frames first..last of `sample`, interleaved; NULL: the read gives silence.
    const uint8_t *_Nullable (*_Nullable pointer)(void *range, void *sample, int64_t first, int64_t last);
    void (*_Nullable done)(void *range);  ///< the range's end
    const uint8_t *_Nullable formatBytes;  ///< bytes per sample by format index
    NSInteger channels, format, frames;  ///< offsets of TWAVSample's fields: channels u8, format index u8, frames s64
} FLMARASampleLayout;

/// One FL sample an ARA source reads (opaque).
typedef struct FLMARASample FLMARASample;

/// Sets FL's layout: once, before the first read.
void FLMARASampleSetLayout(const FLMARASampleLayout *layout);
/// The entry for FL's sample object as it is now (a new one once FL freed the frames of the last). Main thread.
FLMARASample *FLMARASampleServe(void *sample);
/// The FL sample object the entry reads.
void *FLMARASampleObject(FLMARASample *entry);
/// FL freed or replaced the entry's frames: its reads give silence.
BOOL FLMARASampleGone(FLMARASample *entry);
/// Reads `count` frames from `position` into one buffer per channel (32- or 64-bit floats); frames FL doesn't have
/// (past its ends, or freed) are silence, so it always returns true. Any thread; no locks, no allocation.
bool FLMARASampleRead(void *entry, int64_t position, int64_t count, int channels, void *_Nonnull const buffers[_Nonnull], bool use64);
/// FL is about to free or replace `sample`'s frames (any thread): reads in flight end first, later ones give silence.
/// YES when the sample was being read by ARA.
BOOL FLMARASampleFreeing(void *sample);

NS_ASSUME_NONNULL_END
