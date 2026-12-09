// One instrument per sync pattern: a step or a Piano roll note of another channel in a sync pattern is refused before
// FL changes anything, with a notice in FL's hint bar. Whatever still brings a second instrument in (a paste, a MIDI
// file, recording, a script) turns the pattern's sync mode off with a hint (FLMSyncPatternsDemote). Sync mode and the
// setting sync.pattern_guard. Main thread only.
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// The notice in FL's hint bar when a sync pattern refuses another instrument.
extern NSString *const FLMSyncGuardText;
/// Pure: YES when the pattern's flag is on, it has an instrument (>= 0) and the incoming channel is another one that
/// isn't an automation clip's (type 5).
BOOL FLMSyncGuardRefuses(BOOL flagOn, int instrument, int incomingChannel, int incomingType);
/// The two hooks (FL's step setter and its paint tool's add), once FL's engine is loaded. Once, from FLMSyncMain.
void FLMPatternGuardStart(void);
/// Dev: the steps and notes refused since the start.
uint64_t FLMPatternGuardRefusals(void);

NS_ASSUME_NONNULL_END
