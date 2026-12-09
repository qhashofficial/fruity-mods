// The ARA mod's session: arming a mixer slot, the instances bound there, the Playlist tracks each one renders (every
// audio clip FL plays through its mixer track, one region sequence per Playlist track), its regions following the
// Playlist, and the teardown when a plug-in, its project or FL goes. Main thread.
#import <Foundation/Foundation.h>
#import "ara_host.h"
#import "ara_plug.h"

NS_ASSUME_NONNULL_BEGIN

/// One plug-in instance bound through the mod.
@interface FLMARAInstance : NSObject
@property int mixer, slot;  ///< mixer -1: not in a slot yet (FL is still loading it)
/// The Playlist tracks whose clips it plays, one region sequence each (none yet: empty).
@property (copy) NSIndexSet *tracks;
@property int home;   ///< the track of its empty sequence while it has none (0: none known); its editor always has one
@property int strip;  ///< the mixer track it was armed for (-1: a saved slot)
@property int uid;    ///< which binding it is (dev)
/// FL's IDs of its regions' clips (FL keeps them silent): their tracks.
@property (copy, nullable) NSDictionary<NSNumber *, NSNumber *> *clips;
@property void *component;  ///< the plug-in: a VST3 IComponent or an AudioUnit, by `format`
@property FLMARAFormat format;  ///< which of the two `component` is
@property const ARAPlugInExtensionInstance *extension;  ///< its ARA roles, from the bind
@property (strong) FLMARADocument *document;  ///< its own ARA document
@property (copy) NSString *plugin;  ///< "<name> <version> (<format>)", for the log and the notes
/// `signature`: the clips it was built from; `pending`: a change seen at one tick, acted on when it still holds at
/// the next; `look`: the tracks' names and colours its sequences were given.
@property (copy, nullable) NSString *signature, *pending, *look;
@property (copy, nullable) NSIndexSet *selected;  ///< its tracks FL has selected, as its editor view was told
@property (strong, nullable) NSData *restore;              ///< a saved archive, restored with the first build
@property CFAbsoluteTime born;  ///< when it was bound
@property int silenced;  ///< regions silenced in place while FL plays (their clips left), until the change is applied
/// All its clips seen elsewhere at once, its mixer track not moved with them yet (Sync mode).
@property CFAbsoluteTime movedAt;
@property int64_t lastSong;  ///< the song position at the last tick (-1: none yet): moving = FL plays
@property BOOL timed, deferred;  ///< the time signature read in its slot; a region change waits for FL to stop
/// An Audio Unit that left its slot: its binding waits for FL to dispose it (the mod calls nothing in it).
@property BOOL leaving;
@end

/// Bound plug-ins follow FL's clip edits at once: FL's own functions that move, resize, delete and add clips and its
/// Playlist undo and redo are hooked (the core's FLMClipRenderOnEdit). Main thread, once.
void FLMARAFollowFLChanges(void);
/// Follows FL's clip edit in the current turn of the main run loop, once FL's handler for the event has returned.
void FLMARAFollowNow(void);

/// FL makes the plug-in in mixer track `mixer` slot `slot` again (FL's delete and insert, joined to FL's newest
/// history entry), with `archive` restored at its bind. nil, or why not. (ara_main.m)
NSString *_Nullable FLMARAReinsert(int mixer, int slot, NSString *name, NSData *_Nullable archive);

/// Every bound instance.
NSArray<FLMARAInstance *> *FLMARAInstances(void);
/// The bound instance that takes the audio clips of mixer track `mixer`: the first slot's (a later ARA plug-in on the
/// strip stays a plain plug-in). nil when none.
FLMARAInstance *_Nullable FLMARAStripOwner(int mixer);
/// The next ARA plug-in FL creates binds and gets `archive` restored. `mixer`/`slot`: the slot it is meant for (the
/// picker's): it plays the clips of that mixer track; -1 when FL is loading a saved slot: it plays `tracks` (its
/// chunk's) until it is in its slot. `tracks` with a mixer: the track asked for (its empty sequence until clips play
/// through it). Returns YES; without FL's VST3 loader hooked only an Audio Unit can bind (logged).
BOOL FLMARAArm(int mixer, int slot, NSIndexSet *_Nullable tracks, NSData *_Nullable archive, NSString *_Nullable *_Nullable error);
/// Ends the arming; `why` goes to the log.
void FLMARADisarm(NSString *why);
/// Hooks FL's load of a plug-in into a mixer slot (engine loaded): every new plug-in on a mixer slot is armed for, so
/// an ARA one binds with the track its strip plays.
void FLMARAWatchInserts(void);
/// Dev: inserts while on stay plain plug-ins.
void FLMARADevInsertUnbound(BOOL on);
/// The arming as the dev channel reports it: mixer, slot, tracks, whether a binder is pending, the timer.
NSDictionary *FLMARAArming(void);
/// Drops instances whose plug-in left its slot (and documents nobody uses), builds and follows the tracks' regions.
/// Runs every 0.5 s while anything is armed or bound.
void FLMARATick(void);
/// The archive to save for the instance hosted by `wrapper` and its tracks; nil when it hosts none.
NSData *_Nullable FLMARAArchiveForWrapper(void *wrapper, NSIndexSet *_Nullable *_Nonnull tracks);
/// "track 3", "tracks 3 and 5", "tracks 3, 5 and 7"
NSString *FLMARATracksText(NSIndexSet *tracks);

NS_ASSUME_NONNULL_END
