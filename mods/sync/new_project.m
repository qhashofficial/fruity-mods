// Setting "Mixer tracks in a new project" (default 50, 0 = FL's own): a project FL makes new (its start-up project,
// File > New, New from template) gets that many inserts when it has fewer, through FL's own mixer count setter (it sets
// the new strips up and refreshes the mixer; no history entry, so FL's history stays at its reset). A project opened
// from a file keeps its own.
#import <Foundation/Foundation.h>
#import "actions.h"
#import "anchors.h"
#import "fl_mixer.h"
#import "fl_undo.h"
#import "hooks.h"
#import "log.h"
#import "project.h"
#import "settings.h"

typedef void (*HandlerFn)(void *self, void *sender);
static HandlerFn origNew, origTemplate;

static void grow(void) {
    int want = [FLMSettings.shared.all[@"new_project_mixer_tracks"] intValue], last = FLMMixerLastInsert();
    void (*setCount)(int) = FLMAnchor(@"mixer_set_count");
    if (want <= last || want > 500 || last < 0 || !setCount) return;
    setCount(want + 2);  // Master + the inserts + FL's "Current"
    FLMLog(@"new project: %d mixer inserts (it had %d)", FLMMixerLastInsert(), last);
}

// FL's handler made a new project when FL reset its history inside it (the user may cancel FL's save question).
static void around(HandlerFn fl, void *self, void *sender) {
    uint64_t resets = FLMUndoResetCount();
    fl(self, sender);
    if (FLMUndoResetCount() != resets) grow();
}

static void newHook(void *self, void *sender) { around(origNew, self, sender); }
static void templateHook(void *self, void *sender) { around(origTemplate, self, sender); }

void FLMNewProjectDev(void) { newHook(NULL, NULL); }  // dev: File > New as FL's shortcut runs it

void FLMNewProjectStart(void) {
    FLMHookMethod(@"FileNewActionExecute", @"TShortcutsModule", (void *)newHook, (void **)&origNew);
    FLMHookMethod(@"TemplatesMenuClick", @"TFruityLoopsMainForm", (void *)templateHook, (void **)&origTemplate);
    // FL's start-up project is FL's first project, made before a project FL was asked to open is read (that one then
    // replaces it with its own mixer).
    __block id observer = [NSNotificationCenter.defaultCenter addObserverForName:FLMProjectOpened object:nil queue:nil
                                                                      usingBlock:^(NSNotification *n) {
        [NSNotificationCenter.defaultCenter removeObserver:observer];
        grow();
    }];
}
