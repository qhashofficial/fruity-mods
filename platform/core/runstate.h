// The run-state file: a running modded FL describes itself in <support>/state/run/<pid>.json for the manager app
// (running with mods, which mods loaded and why not); the file goes when FL quits, so one left behind records where a
// start died. Written atomically after each step. Main thread or the constructor.
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Writes the file with phase "starting" and puts the MODS badge on FL's Dock icon; the file goes whichever way FL
/// quits. Until it runs (a test, a tool) the other calls write nothing.
void FLMRunStateStart(NSString *flBuild);
/// Records the phase: "starting", "loading:<id>" while a mod starts, "running" after the last one.
void FLMRunStatePhase(NSString *phase);
/// Records the loader's {id, name, version, state, reason} for every mod (FLMModsLoad).
void FLMRunStateMods(NSArray<NSDictionary *> *status);
/// Records why hooks or anchors are off; nil for the ones that work.
void FLMRunStateProblems(NSString *_Nullable hooks, NSString *_Nullable anchors);
/// FL quits: removes the file, and nothing writes it again.
void FLMRunStateEnd(void);

NS_ASSUME_NONNULL_END
