// FL's side of Splice's audio: a hook on FL's mixer-track pass renders the hosted unit for every chunk FL mixes, with
// FL's transport for that chunk, into the strip of FL's Browser preview channel ("Preview mixer track"). After FL's
// pass the master's output of the chunk goes to the Listener's input while one is hosted (Search with Sound). Main
// thread, except what the hook does on FL's audio thread.
#import "au_host.h"

NS_ASSUME_NONNULL_BEGIN

/// Hooks FL's mixer when FLEngine loads (inside FL's engine lock when it is already running). `host` must live as long
/// as the process. Until it is Ready the hook only calls FL's function. Once, from fm_mod_main; a failure is logged.
void FLMSPLAudioInstall(FLMSPLAUHost *host);
/// Whether the hook on FL's mixer is in.
BOOL FLMSPLAudioHooked(void);
/// The hosted unit's gain, 0…1 (clamped), applied before the add.
void FLMSPLAudioSetGain(double gain);
/// Search with Sound: `listener` (an effect; lives as long as the process) gets FL's master output of every chunk on
/// its input while it is Ready; its own output goes nowhere. Before FLMSPLAudioInstall.
void FLMSPLAudioSetListener(FLMSPLAUHost *listener);
/// YES: the hosted unit is still rendered, its audio isn't added to FL's mixer.
void FLMSPLAudioMutePreviews(BOOL mute);
/// How often FL started playing, counted in the hook (any thread).
int64_t FLMSPLAudioStarts(void);
/// The current (or last) run's beats played forward, and the run's before it (any thread).
FLMSPLRunLength FLMSPLAudioRun(void);
/// FL's mixer rate now (0 before the engine loaded).
double FLMSPLAudioRate(void);
/// FL's transport at the last chunk mixed (any thread).
FLMSPLTransport FLMSPLAudioTransport(void);
/// Dev: chunks FL mixed, renders, frames, the strip added to (-1: none yet), the largest sample added since the last
/// call, the longest hook run in microseconds since the last call, chunks skipped at another rate, frames given to the
/// Listener, the largest sample given since the last call, previews muted.
NSDictionary *FLMSPLAudioStats(void);

NS_ASSUME_NONNULL_END
