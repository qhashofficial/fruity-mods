// FL's file drags (from its Browser, its plug-in picker, Finder) over a zone of FL's Playlist form that a mod draws in
// (an FL paint box): while the mouse is over a zone FL's Playlist shows no drop place of its own and the zone gets the
// drag; a drop there goes to the zone and FL's Playlist gets nothing of it. Through FL's own handlers: the main form's
// DropFileTargetDragOver / Leave (published) and the Playlist form's drop of files (a TEventEditForm virtual method,
// hooked inline). Main thread only.
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// What a zone's `event` block is told: Over while a drag moves inside the zone, Leave once it went out or ended, Done
/// when files were dropped on it.
typedef NS_ENUM(int, FLMDropPhase) { FLMDropOver, FLMDropLeave, FLMDropDone };

/// Adds a drop zone; zones are asked in the order they were added and the first one hit gets the drag. `hit`: is this
/// screen point (Cocoa's) in the zone now. `event`: Over while a drag is inside, with the dragged files' paths (read
/// once the drag came onto the zone; YES: the zone would take them there, NO: FL shows its no-drop cursor), Leave once
/// it went out or ended, Done with the dropped files' paths (its answer: the zone took them). Done runs inside FL's
/// drop: a zone answers at once and does its work on a later turn of the main queue, as FL queues its own loads.
void FLMDropZoneAdd(BOOL (^hit)(NSPoint screen), BOOL (^event)(FLMDropPhase phase, NSPoint screen, NSArray<NSString *> *_Nullable files));
/// Hooks FL's drag handlers. Call it while the platform starts (from its constructor, or from a mod's fm_mod_main,
/// which runs inside it): FL binds the main form's handlers when it makes the form. The Playlist's drop is hooked once
/// FL's engine is loaded. A second call does nothing.
void FLMDropStart(void);

NS_ASSUME_NONNULL_END
