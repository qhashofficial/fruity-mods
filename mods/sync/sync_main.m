// Sync Workflow's start (sync.h): its entry point, fm_mod_main, and everything it registers and starts in FL. The
// loader has added its settings (mods/sync/mod.json) before.
#import <QuartzCore/QuartzCore.h>
#import "sync.h"
#import "fruitymods.h"
#import "ableton.h"
#import "actions.h"
#import "chain_panel.h"
#import "commands.h"
#import "fl_undo.h"
#import "clip_render.h"
#import "dev.h"
#import "fl_mixer.h"
#import "fl_native.h"
#import "fl_geometry.h"
#import "fl_playlist.h"
#import "header_panel.h"
#import "header_plus.h"
#import "instr_hooks.h"
#import "track_dup.h"
#import "pattern_file.h"
#import "pattern_ghost.h"
#import "pattern_guard.h"
#import "pattern_icons.h"
#import "pattern_sync.h"
#import "instr_menu.h"
#import "instrument.h"
#import "hooks.h"
#import "loader.h"
#import "log.h"
#import "menu.h"
#import "model.h"
#import "paths.h"
#import "settings.h"
#import "sync_mixer.h"
#import "track_menu.h"
#import "unsync.h"
void FLMTrackDragStart(void);

void FLMSyncMain(void) {
    const char *devEnv = getenv("FLMODS_DEV");
    BOOL dev = devEnv && strcmp(devEnv, "1") == 0;
    // The platform's services Sync uses: a hook is in FL only when a loaded mod asked for its service.
    FLMTrackMenuStart();
    FLMHooksOnEngineLoaded(^{
        FLMUndoStart();  // Sync's follow-ups ride on FL's entries
        FLMClipRenderStart();  // per-clip rendering on Sync's strips
    });
    // An earlier default ("BUS {n}") saved in the settings file was never the user's choice: it follows the current
    // one.
    if ([FLMSettings.shared.all[@"bus_name_template"] isEqual:@"BUS {n}"]) [FLMSettings.shared setSetting:@"Group {n}" forKey:@"bus_name_template"];
    FLMHooksOnEngineLoaded(^{
        FLMUnsyncStart();  // before the mixer's names: they pair strips with tracks through it
        FLMSyncMixerStart();
    });
    FLMHooksOnEngineLoaded(^{ FLMNativeStart(); });  // FL's own mixer notifications for the panels
    // Sync's strips follow FL's own inserts and deletes only
    FLMHooksOnEngineLoaded(^{ FLMPlaylistStructureStart(); });
    for (NSString *command in @[@"create_bus", @"remove_bus", @"convert_to_instrument_tracks", @"ableton_mode", @"chain_panel",
                                @"sync_mixer", @"header_knobs"])
        FLMCommandRegister(command, FLMSyncCommandHint(command), ^(int track) { FLMSyncCommand(command, track); });
    FLMCommandRegister(@"clear_separators", @"Clear mixer separators", ^(int track) { FLMClearSeparators(nil); });
    // No Convert item: FL's own Track mode converts a track.
    for (NSArray<NSString *> *item in @[@[@"create_bus", @"Create channel &group"], @[@"remove_bus", @"Ungroup c&hannels"]]) {
        NSString *command = item[0];
        FLMTrackMenuAdd(command, item[1],
                        [command isEqual:@"create_bus"] ? nil : ^BOOL(int track) { return FLMSyncCommandEnabled(command, track); },
                        ^(int track) { FLMCommandRun(command, track); });
    }
    FLMBusHooksStart();  // FL's Ungroup and Delete keep buses whole; hooks before FL creates its forms
    // FL's paint handlers of the Playlist's headers and ruler, also before FL creates its forms
    FLMPlaylistGeometryStart();
    FLMAbletonStart();
    FLMChainPanelStart();
    FLMHeaderPanelStart();
    FLMHeaderPlusStart();  // the + on every header: an instrument onto that track
    FLMTrackDragStart();  // a track moved by dragging its header
    FLMInstrumentStart();  // an instrument onto a track: FL's instrument track on the track's own strip
    FLMInstrumentMenuStart();  // FL's Add instrument menu for a track: Last used, Copy with preset, the pick
    FLMInstrumentHooksStart();  // FL's own drops, + and Track mode into the step
    FLMPickerHooksStart();  // F8 on a track: a generator onto it, an effect into its mixer track
    FLMTrackDupStart();  // Duplicate, copy and paste a track with its mixer track
    FLMPatternSyncStart();  // a pattern's own sync switch: its command and Mods menu item
    FLMPatternFileStart();  // sync patterns saved in the project and read when it opens
    FLMPatternIconsStart();  // the ⇄ in the Channel rack's bar and on sync patterns' clips
    FLMPatternGuardStart();  // one instrument per sync pattern
    FLMPatternGhostStart();  // Control + Option: a ghost block, then an instrument or a new sync pattern there
    BOOL (^setting)(NSString *) = ^BOOL(NSString *key) { return [FLMSettings.shared.all[key] boolValue]; };
    // Sync follows the Playlist live and syncs on switch-on and on a project's open: no "sync now" item.
    for (NSArray *item in @[@[@"Create channel group", @"create_bus"], @[@"Ungroup channels", @"remove_bus"], @[@"-", @""],
                            @[@"Sync mode", @"ableton_mode"], @[@"Sync pattern", @"sync_pattern"], @[@"Show chain panel", @"chain_panel"],
                            @[@"Show track knobs", @"header_knobs"]]) {
        NSString *command = item[1];
        BOOL checkable = [@[@"ableton_mode", @"chain_panel", @"header_knobs"] containsObject:command];
        BOOL (^checked)(void) = [command isEqual:@"sync_pattern"] ? ^BOOL { return FLMPatternSyncCurrent(); }
                                : checkable ? ^BOOL { return setting(command); } : nil;
        FLMMenuAddCommand([@"Sync Workflow/" stringByAppendingString:item[0]], command, checked);
    }
    if (dev) {
        FLMMenuAdd(@"Sync Workflow/Dev: Insert above 3", @"", ^{ FLMPlaylistInsertAbove(3); });
        FLMMenuAdd(@"Sync Workflow/Dev: Insert mixer after 4", @"", ^{ FLMMixerInsertAfter(4); });
        FLMMenuAdd(@"Sync Workflow/Dev: Undo test action", @"", ^{ [FLMDev run:@{@"cmd": @"undo_test"} reply:^(NSDictionary *r, NSString *e) {}]; });
        FLMMenuAdd(@"Sync Workflow/Dev: Dump Playlist", @"", ^{
            CFTimeInterval t0 = CACurrentMediaTime();
            NSArray *tracks = FLMPlaylistTracks(45);
            NSArray *lanes = FLMLaneChannels(45);
            FLMLog(@"dump: %.1f ms", (CACurrentMediaTime() - t0) * 1000);
            for (NSDictionary *t in tracks) {
                NSArray *ch = [[lanes[[t[@"index"] intValue]] allObjects] sortedArrayUsingSelector:@selector(compare:)];
                FLMLog(@"dump: %@ \"%@\" mode=%@ parent=%@ channels=%@", t[@"index"], t[@"name"], t[@"mode"],
                       t[@"group_parent"], [ch componentsJoinedByString:@","]);
            }
        });
    }
    if (dev) {
        FLMSyncDevStart();
        FLMInstrDevStart();
    }
}

int fm_mod_main(const FMHost *host) {
    FLMSyncMain();
    return 0;
}
