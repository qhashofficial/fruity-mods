// The ARA host side, on ARA's C API, independent of FL: one document controller per plug-in instance, the five host
// interfaces, one region sequence per Playlist track the instance plays (one musical context, its tempo map from FL).
#import <Foundation/Foundation.h>
#import "ARA_API/ARAInterface.h"

NS_ASSUME_NONNULL_BEGIN

/// One audio source as the caller describes it: the frames the plug-in reads and how it reads them.
@interface FLMARASourceSpec : NSObject
@property (copy) NSString *key;      ///< persistent id
@property (copy) NSString *name;  ///< as the plug-in shows it
@property double rate;  ///< the source's sample rate
@property int channels;
@property int64_t frames;  ///< its length
@property (nullable) void *origin;  ///< the caller's own: where the frames come from
@property int originIndex;  ///< the caller's own (the mod's: FL's channel index)
/// Where the plug-in's reads go (any thread, no locks): `read(readContext, position, count, channels, buffers, use64)`
/// fills one buffer per channel (ara_sample.m reads FL's own frames in place). A new context for the same key is FL's
/// new frames for that source.
@property (nullable) bool (*read)(void *context, int64_t position, int64_t count, int channels, void *const _Nonnull buffers[_Nonnull], bool use64);
@property (nullable) void *readContext;  ///< `read`'s first argument
@end

/// One playback region as the caller describes it: where in the song a span of a source plays.
@interface FLMARARegionSpec : NSObject
@property (strong) FLMARASourceSpec *source;  ///< what it plays
@property (copy) NSString *name;  ///< as the plug-in shows it
@property double start, duration, sourceStart;  ///< seconds: song time, length, where it starts in the source
/// Seconds of the source it plays (0: = duration; another value with the stretch flag).
@property double contentDuration;
@property uint32_t flags;          ///< ARAPlaybackTransformationFlags
@property int64_t color;           ///< FL's 0x00BBGGRR; -1: none
@property uint32_t clipID;         ///< the caller's own: which clip it is (FL's clip ID)
@property int track;               ///< the caller's own: the Playlist track of its clip (its region sequence's key)
@end

/// The Playlist tracks with an audio clip that plays through mixer track `strip`: `clips` are [track, channel] pairs,
/// `clipStrip` the strip FL plays a clip through (FLMClipStrip: a strip rule's answer, else its channel's target).
NSIndexSet *FLMARATracksOfStrip(NSArray<NSArray<NSNumber *> *> *clips, int strip, int (^clipStrip)(int track, int channel));

/// Overlapping regions as FL plays them, for a plug-in with content-based fades: sorted by start, each region ends
/// where the next starts (FL's later clip cuts the earlier) and the cut gets the plug-in's own fade at both sides (tail
/// of the earlier, head of the later); a stretched region's content shrinks with its playback length. Regions left
/// without length are dropped.
void FLMARATrimOverlaps(NSMutableArray<FLMARARegionSpec *> *regions);

/// Seconds past the song where a muted track's regions and those whose clips left wait (edits in place). An hour:
/// Melodyne's edit cost grows with the distance (offline: 1 h 1 s, a day 2 s, 1e6 s over a minute on the main thread).
#ifndef FLMARAFarOffset
#define FLMARAFarOffset 3600.0
#endif

/// The ARA document of one plug-in instance: its document controller, the audio sources, region sequences and regions
/// it plays. Main thread.
@interface FLMARADocument : NSObject
/// A new document for `factory`, one per plug-in instance (ARA initialized for the factory with its first document,
/// uninitialized with its last). nil with `error` when the plug-in lacks ARA 2.0 or makes no document controller.
+ (nullable instancetype)documentForFactory:(const ARAFactory *)factory error:(NSString *_Nullable *_Nullable)error;
/// Every document not destroyed yet.
+ (NSArray<FLMARADocument *> *)all;
/// ARA API violations the plug-ins reported through the mod's assert function.
+ (int)assertCount;
/// Content updates the plug-ins reported for sources and modifications (Melodyne re-analyses on each).
+ (int)contentChanges;
/// What the plug-ins' playback requests do (main queue): "start", "stop", "locate" (a: seconds), "cycle" (a: start,
/// b: duration), "cycle_on"/"cycle_off". Unset: they're logged only.
+ (void)setTransport:(nullable void (^)(NSString *action, double a, double b))handler;
/// The plug-in's ARA factory.
@property (readonly) const ARAFactory *factory;
/// Runs each edit of the document (its edit cycles, sample access changes) for a plug-in that can't take them while
/// it renders (the ARA SDK's examples count a render during an edit and never uncount it: the next edit waits forever).
@property (copy, nullable) void (^guard)(void (^edit)(void));
/// The document controller the plug-in made.
@property (readonly) ARADocumentControllerRef controller;
/// Binds a VST3 component (after its initialize, before anything ARA forbids) with all three roles; NULL: refused.
- (const ARAPlugInExtensionInstance *_Nullable)bind:(void *)component;

// `track` below is the caller's key of one region sequence (the mod's: the Playlist track, one sequence per track of
// the instance, named `name` when made).

/// Stages track `track`'s model in one edit cycle: its region sequence (once), the audio sources and modifications not
/// there yet (they get sample access), `archive` restored into them when given (once, from a saved ARA chunk), and one
/// new region per FLMARARegionSpec. The track's previous regions are retired, not destroyed: swapTrack moves the
/// renderer over, retireTrack destroys them. NO with `error` when the plug-in refuses an object.
- (BOOL)stageTrack:(int)track name:(NSString *)name regions:(NSArray<FLMARARegionSpec *> *)regions archive:(nullable NSData *)archive
             error:(NSString *_Nullable *_Nullable)error;
/// The instance's playback renderer drops the track's retired regions and takes its current ones; returns how many it
/// renders over all its sequences. The plug-in must not be active (ARA's rule for playback renderers).
- (int)swapTrack:(int)track on:(const ARAPlugInExtensionInstance *)instance;
/// Destroys the track's retired regions (after swapTrack).
- (void)retireTrack:(int)track;
/// The region sequence's name and colour as the Playlist track's (FL's native 0x00BBGGRR); a change is one edit cycle.
- (void)lookTrack:(int)track name:(NSString *)name color:(uint32_t)bgr;
/// Tells the instance's editor view which sequences (and their regions) FL has selected; NO without an editor view.
- (BOOL)selectTracks:(NSArray<NSNumber *> *)tracks on:(const ARAPlugInExtensionInstance *)instance;
/// The instance's renderers drop the track: its regions and, in the editor renderer, its sequence (plug-in inactive).
- (void)unassignTrack:(int)track from:(const ARAPlugInExtensionInstance *)instance;
/// A region sequence with key `track` exists.
- (BOOL)hasTrack:(int)track;
@property (readonly) NSIndexSet *tracks;  ///< the keys of its region sequences
/// Every sequence's regions as `tracks` gives them (a track not given: none), when each region pairs with one already
/// there of the same source (its own clip's first): moved, trimmed, re-offset or onto another of the instance's
/// tracks (a sequence made for a new one, shown in the instance's editor renderer). Their properties change in one
/// edit cycle, the renderer keeps them (no deactivation). NO, nothing changed, when regions would be added or removed.
- (BOOL)moveTracks:(NSDictionary<NSNumber *, NSArray<FLMARARegionSpec *> *> *)tracks on:(const ARAPlugInExtensionInstance *)instance;
/// A sequence without regions leaves the instance's editor renderer and the document (its track left the instance).
- (void)dropTrack:(int)track from:(const ARAPlugInExtensionInstance *)instance;
/// Regions of `track` no longer among `regions` (their clips removed or moved away) move far past the song in one
/// edit cycle, in place: silent at once, also while the plug-in plays. How many.
- (int)silenceTrack:(int)track keeping:(NSArray<FLMARARegionSpec *> *)regions;
/// Sources of `regions` whose reads now go elsewhere (FL freed or replaced their frames) take the new place: sample
/// access off, the plug-in told the content changed (one edit cycle), access on again. How many.
- (int)refreshSources:(NSArray<FLMARARegionSpec *> *)regions;
/// The archive of the audio sources and modifications its sequences' regions play and the document's own data
/// (storeObjectsToArchive with a filter): what a slot's ARA chunk keeps. nil when the plug-in fails to store.
- (nullable NSData *)archive;
/// The musical context's tempo map (ARAContentTempoEntry[], at least 2, the plug-in reads it through the content
/// reader) and bar signature; tells the plug-in when they changed.
- (void)setTempoMap:(NSData *)entries beatsPerBar:(int)beats beatUnit:(int)unit;
/// Asks for note analysis of every source, when the plug-in can analyse notes; how many sources it was asked for.
- (int)requestNotes;
/// Some source's note analysis hasn't finished.
- (BOOL)analysisIncomplete;
/// Lets the plug-in send its pending notifications (notifyModelUpdates).
- (void)idle;
/// Per source: key, count, the first notes.
- (NSArray<NSDictionary *> *)notes;
/// Per source: frames served, lowest and highest frame read, analysis state.
- (NSDictionary *)stats;
/// Dev: as if the plug-in asked (start, stop, locate).
- (void)requestFromPlugIn:(NSString *)action at:(double)seconds;
/// Destroys every object and the controller, and uninitializes ARA for the factory once no document uses it.
- (void)destroy;
@end

NS_ASSUME_NONNULL_END
