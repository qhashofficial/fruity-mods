// Sync Workflow: track N is strip N, channel groups, header knobs and meters, the chain panel, track moves (the user's
// side: docs/guide/sync-workflow.md). A mod on the internal API: the loader calls its fm_mod_main (sync_main.m), which
// runs FLMSyncMain.
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Everything Sync registers and starts in FL: its commands, menu items, track-menu items, hooks and watchers. Once,
/// from fm_mod_main, before FLEngine loads.
void FLMSyncMain(void);
/// Sync's dev commands (sync_dev.m); FLMSyncMain calls it in dev runs (FLMODS_DEV=1).
void FLMSyncDevStart(void);
/// The dev commands of instruments on tracks and track duplicates (instr_dev.m).
void FLMInstrDevStart(void);

NS_ASSUME_NONNULL_END
