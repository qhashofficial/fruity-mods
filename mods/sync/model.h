// The mod's plain model of FL's Playlist and mixer, and the rules Sync mode derives from it: what each track is and
// plays, which strip it owns, where each channel plays. model.m is pure (no FL access, no anchors); model_read.m reads
// the model from FL.
#import <Foundation/Foundation.h>
#import "strip_rule.h"

NS_ASSUME_NONNULL_BEGIN

/// How the mod sees a track: unmanaged (`why` says why), managed (it plays on one insert, `mixer`), or a channel
/// group's track (`mixer` is the group's strip).
typedef NS_ENUM(int, FLMKind) { FLMKindUnmanaged, FLMKindManaged, FLMKindBus };

/// One Playlist track: the fields read from FL, then the ones FLMModelDerive sets.
@interface FLMTrack : NSObject
// read from FL
@property int index;                                  ///< 1-based Playlist track
@property (copy) NSString *name;                      ///< "" = unnamed
@property uint32_t color;                             ///< FL's value (BGR)
/// FL's track mode: 0 free, 1 audio (linkMixer), 3 instrument (linkChannel); an unused link is -1.
@property int mode, linkMixer, linkChannel;
@property uint32_t channelColor;                      ///< an instrument track's channel's color (BGR), else 0xFFFFFFFF
/// grouped: FL's "grouped with above"; busHint: a channel group's track (FLMMarkBuses).
@property BOOL grouped, selected, busHint;
@property BOOL ownStrip;                              ///< a channel group's track: its own strip is the group's
@property BOOL expanded;                              ///< FL's byte: a group parent's children shown
/// Sync mode: no strip of its own (FLMUnsyncMark on a free track).
@property BOOL unsync;
@property (copy) NSArray<NSNumber *> *laneChannels;   ///< every Channel rack channel its clips use, sorted
@property (copy) NSArray<NSNumber *> *lanePatterns;   ///< every pattern its pattern clips use, sorted
@property (copy) NSArray<NSNumber *> *clipChannels;   ///< the channels of its audio and automation clips, sorted
/// The instruments of its sync patterns (pattern_sync.h), sorted.
@property (copy) NSArray<NSNumber *> *syncInstruments;
// set by FLMModelDerive
@property FLMKind kind;                               ///< what the mod makes of it
/// Managed: its mixer channel (>= 1); bus: the bus channel; else -1.
@property int mixer;
/// The one instrument it plays: an instrument track's channel, else the single instrument (no layer) of a track that is
/// no audio track; -1 for none.
@property int instrument;
/// Whether it is its instrument's owning track: the topmost track that isn't unsync playing that instrument. In Sync
/// mode the instrument plays on this track's own strip.
@property BOOL owner;
@property int parent;                                 ///< index of its group parent, -1 when not grouped
@property (copy) NSArray<NSNumber *> *instruments;    ///< laneChannels without automation clips
/// Unmanaged: "empty" | "automation" | "multi" | "master"; else "".
@property (copy) NSString *why;
@end

/// The current arrangement and FL's mixer as the planners see them (FLMModelRead), derived by FLMModelDerive.
@interface FLMModel : NSObject
@property (copy) NSArray<FLMTrack *> *tracks;                              ///< track 1 … last used track
@property (copy) NSDictionary<NSNumber *, NSNumber *> *channelType;        ///< midi.CT_*: 3 layer, 5 automation clip
@property (copy) NSDictionary<NSNumber *, NSNumber *> *channelMixer;       ///< channel -> target mixer track
/// Channel -> the track it was placed on last.
@property (copy, nullable) NSDictionary<NSNumber *, NSNumber *> *homeOverrides;
@property (copy) NSDictionary<NSNumber *, NSString *> *mixerNames;         ///< custom names only
@property (copy) NSDictionary<NSNumber *, NSNumber *> *mixerColors;        ///< custom colors only (BGR)
/// Inserts docked left or right (FL's Dock to).
@property (copy) NSSet<NSNumber *> *mixerDocked;
/// Inserts with FL's separator (a gap before the strip).
@property (copy) NSIndexSet *mixerSeparators;
@property int mixerLast;                                                   ///< last insert track
/// Sync patterns (pattern_sync.h) are readable. With them, FLMChannelHomes places the instruments of sync patterns and
/// instrument tracks' links only; without (the flag's anchors missing), a track whose clips play one instrument places
/// it.
@property BOOL patternFlags;
@property (copy) NSIndexSet *syncPatterns;                                 ///< patterns with the flag on
/// A track's pattern -> its one instrument (>= 0).
@property (copy) NSDictionary<NSNumber *, NSNumber *> *patternInstrument;
/// Flagged patterns holding several instruments: ignored here, FLMSyncPatternsDemote turns them off.
@property (copy) NSIndexSet *mixedSyncPatterns;
/// Track `index` (1-based); nil outside 1 … tracks.count.
- (nullable FLMTrack *)track:(int)index;
@end

/// Sets the derived properties of every track. A mixer channel counts only when it is an insert track (1 … mixerLast).
/// Audio tracks keep the mixer track FL links them to: they own no number.
void FLMModelDerive(FLMModel *model);
/// The instruments' owning tracks (FLMTrack.owner), top-down: in Sync mode each one's instrument plays on its own
/// strip.
NSArray<FLMTrack *> *FLMNumbered(FLMModel *model);
/// Sync mode's channel groups: the group tracks. Every Playlist group whose track has its own strip is a channel group;
/// its strip is its track's own strip, at its number (docked left, right or in order, setting bus_dock). Sync mode off:
/// none, FL's groups are FL's own.
NSArray<FLMTrack *> *FLMBuses(FLMModel *model);
/// The tracks grouped under `parent`, top-down.
NSArray<FLMTrack *> *FLMChildren(FLMModel *model, FLMTrack *parent);
/// Sync mode's routing rule, channel -> the track whose strip it plays on. An instrument track places its channel, and
/// a track the one instrument of each sync pattern on it; without patternFlags, a track whose clips play exactly one
/// instrument places it, and a track playing several leaves them alone. A channel on several tracks: the track it was
/// placed on last (homeOverrides, while that track still plays it), else the first. Audio and unsync tracks place
/// nothing; a layer gets no home (it plays through its children).
NSDictionary<NSNumber *, NSNumber *> *FLMChannelHomes(FLMModel *model);
/// Per-clip render on: audio clip channels get no home (FLMPlanSetAudioClipsPerClip).
void FLMChannelHomesSkipAudioClips(BOOL on);
/// Whether Sync mode's rule holds: every channel FLMChannelHomes places plays on its home track's own strip.
BOOL FLMInSync(FLMModel *model);
/// The patterns switched on when a project saved without sync flags opens, so it keeps its routing: the patterns whose
/// one instrument is the one instrument of the free sync track they lie on (what Sync routed before sync patterns
/// existed).
NSIndexSet *FLMSyncLegacyPatterns(FLMModel *model);
/// The mixer strip a Playlist track shows and plays on: a bus track's bus channel (in Sync mode its own strip), an
/// audio track's linked insert, and in Sync mode every other track's own strip (when that insert exists); outside Sync
/// mode a managed track's channel. -1: none.
int FLMTrackStrip(FLMModel *model, int index, BOOL sync);

// Sync mode's pairs: the tracks that aren't unsync take strips 1, 2, 3 … in Playlist order, so an unsync track moves no
// strip and every track below it keeps its own. Tracks past the model's are sync tracks.

/// The strip number `track` would have (inserts or not); -1 for an unsync track or one outside 1…500.
int FLMSyncRank(FLMModel *model, int track);
/// The own strip of `track`: its rank when that insert exists, else -1.
int FLMOwnStrip(FLMModel *model, int track);
/// The track whose own strip is `strip`, 0 for none.
int FLMStripTrack(FLMModel *model, int strip);
/// Sync tracks among rows first…last (rows past the model's count as sync).
int FLMSyncCount(FLMModel *model, int first, int last);

/// The current arrangement (tracks 1 … the last track with a name, clips, a mode, a group, an unsync mark or the
/// selection) and the mixer as the planners see them, derived. nil when FL can't be read (model_read.m).
FLMModel *_Nullable FLMModelRead(void);
/// The same, shared by the periodic readers (Sync's follow, the header and chain panels, track-strip rules): a read at
/// most 100 ms old while FL made no new history entry, undo, redo or arrangement change and no mod step closed (its
/// ops write FL's records after its last entry); none while a step is open. Actions read fresh models.
/// FLMODS_MODEL_CACHE=0: always fresh. Main thread.
FLMModel *_Nullable FLMModelReadRecent(void);
/// Dev: {"reads", "ms"}, the reads and the milliseconds spent reading since the start.
NSDictionary *FLMModelPerf(void);

NS_ASSUME_NONNULL_END
