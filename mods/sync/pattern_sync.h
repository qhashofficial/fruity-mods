// Sync patterns: a pattern's own Sync switch, one unused byte of FL's pattern record (TPatInfo + sync_pattern_byte), so
// FL's clone, Make unique, moves and undo carry it; saved in the project by pattern_file.h. A sync pattern holds one
// instrument, which plays on the mixer track of the track its clip lies on (FLMChannelHomes). Patterns FL makes its
// own way are off. Main thread only.
#import <Foundation/Foundation.h>
#import "actions.h"

NS_ASSUME_NONNULL_BEGIN

/// Whether the anchors of the pattern records are there.
BOOL FLMPatternSyncReady(void);
/// Whether `pattern` (1…999) is a sync pattern; NO when unavailable or out of range.
BOOL FLMPatternSync(int pattern);
/// Sets the byte only, no history entry; NO when unavailable or out of range.
BOOL FLMPatternSetSyncRaw(int pattern, BOOL on);
/// The patterns with the flag on.
NSIndexSet *FLMSyncPatterns(void);
/// FL's linked channel of `pattern` (TPatInfo + 0x18), -1 for none.
int FLMPatternLink(int pattern);
/// Pure: a pattern's one instrument: the channel of its notes when they are all one channel's (automation clips, type
/// 5, left out), -2 for several, else FL's link (an empty pattern FL made for a channel), -1 none yet.
int FLMPatternInstrumentOf(NSSet<NSNumber *> *noteChannels, NSDictionary<NSNumber *, NSNumber *> *channelType, int link);
/// Pure: why the switch can't be turned on (nil: it can): a pattern with several instruments, or with none (-1).
NSString *_Nullable FLMSyncToggleError(BOOL turnOn, int instrument, NSUInteger instruments);
/// The switch of `pattern` as one undo step "Sync pattern on" / "Sync pattern off"; on, its instrument goes to its
/// track's strip in the same step (FLMChannelHomes). Refusals: hint bar.
void FLMSyncPatternToggle(int pattern, FLMDone _Nullable done);
/// Posted on the main thread (once per run-loop turn) after any pattern's flag changed: what shows flags draws again.
extern NSString *const FLMPatternFlagsChanged;
@class FLMModel;
/// The watcher's pass (Sync mode on, setting "One instrument per sync pattern"): a sync pattern that got a second
/// instrument another way (paste, MIDI file, recording, script: model.mixedSyncPatterns) leaves sync mode, with a hint.
void FLMSyncPatternsDemote(FLMModel *model);
/// The ops that give `track` the looks of a sync pattern's `instrument` arriving on it: its name when the track has
/// none, a color (FLMInstrumentColor) when it has FL's default one (its own mixer track takes it too). None when it has
/// both.
NSArray<NSDictionary *> *FLMSyncLooksFor(FLMModel *model, int track, int instrument);
/// Whether FL's current pattern is a sync pattern (the Mods menu's check mark).
BOOL FLMPatternSyncCurrent(void);
/// Registers the command sync_pattern (FL's current pattern's switch; its Mods menu item "Sync pattern" is added in
/// sync_main.m). Once, from FLMSyncMain.
void FLMPatternSyncStart(void);

NS_ASSUME_NONNULL_END
