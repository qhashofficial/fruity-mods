// The ARA mod's FL access (anchors "ara_*"): FL's VST3 loader, a mixer slot down to its VST3 component or AudioUnit,
// the plug-in's lock, a Playlist track's audio clips and their samples, the tempo and time signature. Main thread.
#import <Foundation/Foundation.h>
#import "ara_host.h"
#import "ara_plug.h"

NS_ASSUME_NONNULL_BEGIN

/// A mixer slot's chain as FLMARASlotAt reads it.
typedef struct {
    /// FL's TPluginRack (the slot), TEffectWrapper (its plug-in) and the TVST3Plugin or TGenericPlugin it hosts.
    uint8_t *_Nullable rack, *_Nullable plug, *_Nullable hosted;
    void *_Nullable component;  ///< a VST3 IComponent, or the AudioUnit FL opened (`format`)
    FLMARAFormat format;  ///< which of the two `component` is
} FLMARASlot;

/// Hooks FL's VST3 loader (CreateVST3Instance's export stub) once: every ARA-capable module's factory gets the proxy,
/// which acts while a binding is pending (ara_vst3.h). NO with `error` when the loader isn't loaded, isn't the
/// expected export stub or can't be patched.
BOOL FLMARAHookLoader(NSString *_Nullable *_Nullable error);
/// FL's VST3 loader is hooked.
BOOL FLMARALoaderHooked(void);
/// Patches FL's VST3 loader when its library loads (call from the entry point, before FL loads it); late patching
/// can crash FL's threads running in that code page.
void FLMARAHookLoaderAtLoad(void);

/// The slot's chain down to the VST3 component or the AudioUnit, every step checked by class name (FL's classes and
/// auwrapper's C++ RTTI). NO with `why` at the first step that isn't as expected (an empty slot: "the slot holds no
/// plug-in", `out->rack` set).
BOOL FLMARASlotAt(int mixer, int slot, FLMARASlot *out, NSString *_Nullable *_Nullable why);
/// Where `component` is now (mixer track and slot), or NO.
BOOL FLMARAFindComponent(void *component, int *mixer, int *slot);
/// The first slot of `mixer` without a plug-in, -1 when all are taken.
int FLMARAFirstFreeSlot(int mixer);
/// Where the slot object `rack` is (mixer track and slot), or NO.
BOOL FLMARAFindRack(void *rack, int *mixer, int *slot);
/// Hooks FL's own load of a plug-in into a mixer slot (TPluginRack's method every insert, replace and delete goes
/// through): `loading(mixer, slot)` runs before and `loaded(mixer, slot)` after each one that isn't FL re-making a
/// plug-in in its undo or redo. Once FL's mixer exists: NO before, or when FL's method tables aren't as expected.
BOOL FLMARAHookRackLoad(void (^loading)(int mixer, int slot), void (^loaded)(int mixer, int slot));

/// Runs `body` with the plug-in inactive, inside its lock (FL's audio thread waits); FL's state bytes end as they were.
void FLMARAWithInactive(uint8_t *hosted, void (^body)(void));
/// The plug-in's sample rate, song position in samples (projectTimeSamples), active and processing bytes.
NSDictionary *FLMARAHostedState(uint8_t *hosted);

/// Playlist track `track`'s audio clips as regions, each `shiftBars` bars after its clip (none: empty), their sources
/// reading FL's frames in place; nil with `why` when they can't be read.
NSArray<FLMARARegionSpec *> *_Nullable FLMARATrackRegions(int track, int shiftBars, NSString *_Nullable *_Nullable why);
/// What an ARA plug-in on mixer track `strip` plays: the Playlist tracks with an audio clip FL plays through it
/// (FLMClipStrip: Sync's rule, track N on strip N, else the clip's channel's target).
NSIndexSet *FLMARAStripTracks(int strip);
/// The clips of those tracks that play through `strip`, as regions, each with its track; clips FL pitches, stretches
/// or overlaps on their track stay with FL. nil with `why`.
NSArray<FLMARARegionSpec *> *_Nullable FLMARAStripRegions(int strip, NSString *_Nullable *_Nullable why);
/// FL's IDs of the current arrangement's audio clips: their tracks.
NSDictionary<NSNumber *, NSNumber *> *FLMARAClipTracks(void);
/// Sources read FL's frames in place (ara_sample.m); FL's FreeData hooked so `freed` runs (main thread) once FL freed
/// or replaced frames a source read. NO when the anchors are missing or FreeData can't be hooked.
BOOL FLMARAWatchSamples(void (^freed)(void));
/// What the regions of strip `strip` depend on (which clips play through it, their tracks, positions, lengths,
/// offsets, channels, samples, the tracks' mute): the session acts when it changes.
NSString *FLMARAStripSignature(int strip);
/// Dev: the track's audio clip records as hex.
NSArray<NSString *> *FLMARAClipBytes(int track);
/// The mixer track the track's audio clips play through (their channels' target); -1 with `why` when there are none
/// or they play through several.
int FLMARATrackStrip(int track, NSString *_Nullable *_Nullable why);
/// What FL does to a channel's audio that the ARA model can't carry (its pitch, a stretch away from the sample's own
/// length, a file rate the plug-ins don't convert, more than two channels), nil when FL plays the sample as it is.
/// Such clips stay with FL: no regions, no routing.
NSString *_Nullable FLMARAChannelProcessing(int channelIndex);
/// Channels with a clip that overlaps another audio clip on the track (FL plays only one there): left to FL. None when
/// the plug-ins' content-based fades model the overlaps (FLMARATrimOverlaps).
NSSet<NSNumber *> *FLMARAOverlapChannels(int track);
/// The Playlist track is muted (FL's mute switch).
BOOL FLMARATrackMuted(int track);
/// A mixer insert nothing plays through yet and with no plug-ins (for a track without audio clips); -1 when none.
int FLMARAFreeStrip(void);
/// Every audio clip channel of the current arrangement with the Playlist tracks its clips are on.
NSDictionary<NSNumber *, NSSet<NSNumber *> *> *FLMARAChannelTracks(void);
/// Runs (main queue) when FL loads a module whose factory exposes ARA's main factory class, once per module.
void FLMARAOnARAModule(void (^seen)(NSString *module));
/// FL's song tempo in BPM (120 when it can't be read).
double FLMARATempo(void);
/// The plug-in transformations every bound plug-in declares and the settings allow (ARAPlaybackTransformationFlags):
/// content-based fades at both ends model overlapping clips, time stretch takes FL's stretched clips.
uint32_t FLMARATransformations(void);
/// Every bound plug-in converts source rates (NO with the ARA SDK's test plug-in).
BOOL FLMARARatesConverted(void);
/// Set by the session from its bound plug-ins.
void FLMARASetRatesConverted(BOOL converted);
/// Set by the session from its bound plug-ins and the settings.
void FLMARASetTransformations(uint32_t flags);
/// FL's stretch of the channel's sample (1: none).
double FLMARAStretchRatio(int channelIndex);
/// The rate FL runs the plug-ins at (the session sets it from a bound plug-in); region times are whole samples of it.
double FLMARAPlaybackRate(void);
/// Sets it; a rate outside 8 to 384 kHz is ignored.
void FLMARASetPlaybackRate(double rate);
/// Where the track's last audio clip ends, in FL's ticks.
double FLMARATrackEndTicks(int track);
/// The time signature FL gives the plug-in (`hosted`: its TVST3Plugin); NO when it isn't one FL can set.
BOOL FLMARABarSignature(uint8_t *hosted, int *beats, int *unit);

/// FL runs a nested loop (a modal window, a menu being tracked): FL's frames below may hold its locks, so the mod's
/// main-queue work waits for the default run loop mode (an insert run from inside a modal picker blocks on FL's lock).
BOOL FLMARAFLBusy(void);
/// FL's hint bar and a note near the mouse (the core's FLMBubble, when the core has it).
void FLMARATell(NSString *text);
/// The project's name from FL's main window title ("<name> - FL Studio", a '/' made '-'), "untitled" without one.
NSString *FLMARAProjectName(void);

NS_ASSUME_NONNULL_END
