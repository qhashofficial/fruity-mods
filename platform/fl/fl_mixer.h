// FL's own mixer operations and readers, driven from the mod (main thread only).
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// FLMMixerColor's value for a track that shows FL's default color; FLMMixerSetNameColor resets to it.
#define FLMNoColor 0xFFFFFFFFu

/// The last insert track (FL's mixer.trackCount() - 2: Master, the inserts, "Current"); -1 when unavailable.
int FLMMixerLastInsert(void);
/// A strip's last peak levels, linear (FL's own meter values, what mixer.getTrackPeaks reads). NO when unavailable.
BOOL FLMMixerPeaks(int track, float *left, float *right);
/// A strip's peak-hold levels (FL's own, its meters' marks), linear. NO when unavailable.
BOOL FLMMixerPeakHolds(int track, float *left, float *right);

/// Selects only mixer track `track` and makes it the current one, written into FL's records: no repaint, no history
/// entry. NO when unavailable.
BOOL FLMMixerSelectOnly(int track);

/// FL's current mixer track (what FL's plugin picker and the mixer's slots act on), -1 when unavailable.
int FLMMixerCurrent(void);
/// FL's selected mixer tracks, nil when unavailable.
NSIndexSet *_Nullable FLMMixerSelection(void);
/// Insert `track` selected through FL's own functions, so FL repaints and scrolls to it: as a click on a linked
/// Playlist track does it (only it selected and current), or `add` (also selected, the current track stays). No history
/// entry.
BOOL FLMMixerSelectRepaint(int track, BOOL add);

/// Moves insert track `from` to `to` with FL's Move left/right one step at a time, its save-undo flag
/// off (no history entry); routing and effects move with it. The user's selection and current track
/// stay on the same channels. NO when FL didn't take every step (the steps it took are walked back).
BOOL FLMMixerMoveQuiet(int from, int to);

/// Inserts an empty mixer track right after `track` (FL's InsertAfter, one history entry; the selection stays). Returns
/// the new track's number, or -1 (also when FL's mixer didn't grow by one).
int FLMMixerInsertAfter(int track);

/// FL's delete of insert track `track` by its index (FL's Delete of a strip list, with its compound entry: plug-in
/// states included), no question and no selection change. NO when unavailable, while FL records, or when a Playlist
/// track links it (FL would ask).
BOOL FLMMixerDeleteAt(int track);

/// YES when a Playlist track (any arrangement) links to insert track `track`: audio mode on it, or
/// instrument mode whose channel targets it. FL then asks a second question when it is deleted. YES also
/// when that can't be read.
BOOL FLMMixerLinked(int track);

/// Dev: FL's own delete flow for insert track `track`; the mod answers its "Delete tracks|" question with
/// Yes (once, and only within 2 s: FL raising inside must not leave a later delete of the user's answered),
/// every other question still reaches the user. NO (nothing deleted) when the track is linked or unavailable.
BOOL FLMMixerDelete(int track);

/// Nothing to start: FLMMixerDelete hooks FL's message box itself the first time. Returns YES.
BOOL FLMMixerStart(void);

/// FL's own name of mixer track `track`, as FL shows it without mods; nil when unavailable. Main thread.
NSString *_Nullable FLMMixerStripName(int track);

/// The custom name, "" for FL's default; nil when unavailable.
NSString *_Nullable FLMMixerName(int track);
/// The custom color (BGR), FLMNoColor for FL's default or when unavailable.
uint32_t FLMMixerColor(int track);
/// Sets a mixer track's name and color: synchronous, no history entry. name nil = unchanged, "" = FL's default; color
/// nil = unchanged, FLMNoColor = FL's default. NO when unavailable.
BOOL FLMMixerSetNameColor(int track, NSString *_Nullable name, NSNumber *_Nullable color);

/// FL's mixer "Dock to" for insert `track`: side "left", "middle" (FL's default) or "right", with the steps of FL's own
/// handler (TFXForm.DockToLMenuClick) for that one track, without a menu item: one FL entry "dock mixer track(s)" that
/// FL undoes itself. NO when unavailable or FL didn't dock it.
BOOL FLMMixerDock(int track, NSString *side);
/// The side insert `track` is docked to: "left", "middle", "right"; nil when unknown.
NSString *_Nullable FLMMixerDockSide(int track);

// ---- FL's slot list (the right side of FL's mixer) for any strip: its own menus and handlers ----
// They act on FL's current mixer track, so each makes `track` current first (FL's own function, as a click on the
// strip). Points are screen points (Cocoa's); the menus are FL's, modal: the calls return once they're closed.

/// Effect slots FL shows for the strip (10 by default, up to 25); -1 when unavailable.
int FLMMixerSlotCount(int track);
/// One of FL's popup menus at a screen point with `component` as the control it pops for, as FL's buttons pop theirs.
/// NO when unavailable.
BOOL FLMMenuPopup(void *menu, void *component, NSPoint at);
/// Makes `track` FL's current mixer track (what its slot list acts on), as a click makes it. NO when FL didn't.
BOOL FLMMixerMakeCurrent(int track);
/// FL's slot object (TPluginRack) of an effect slot, 0…24; NULL when unavailable.
void *_Nullable FLMMixerSlotObject(int track, int slot);
/// The control a field of one of FL's forms holds: the field anchor `anchor` of form class `cls`; NULL when
/// unavailable.
void *_Nullable FLMMixerFormField(NSString *cls, NSString *anchor);
/// FL's "+" under its slot list, through its own handler: button 0 = left (FL's slot menu for the next slot: what is
/// picked there goes into a new slot), Shift + left = one empty slot more ("add effect slot"), 1 = right (the plugin
/// picker for the next slot), 2 = middle (FL's menu).
BOOL FLMMixerAddSlotClick(int track, int button, BOOL shift, NSPoint at);
/// FL's latency menu of the clock at the top of its slot list (input latency), for that strip.
BOOL FLMMixerLatencyMenu(int track, NSPoint at);

/// Dev: a plug-in from FL's plug-in database (by name, or a preset file by its full path) into slot `slot` of `track`
/// with FL's entry "insert effect plugin"; nil when done, else why not.
NSString *_Nullable FLMMixerInsertEffect(int track, int slot, NSString *name);

/// Channel rack channels (global indices 0…count-1), -1 when unavailable.
int FLMChannelCount(void);
/// The target mixer track of a channel (global index), -1 when unknown.
int FLMChannelMixer(int channel);
/// Sets a channel's target mixer track without FL's history entry: through FL's event function as
/// channels.setTargetFxTrack does, or for an instrument track's channel FL's own write under its engine lock (FL's
/// event would move the track's mixer track). NO when unavailable or FL didn't take it.
BOOL FLMChannelSetMixer(int channel, int mixer);
/// The channel's midi.CT_* type, -1 when unknown.
int FLMChannelType(int channel);
/// The channel's color (BGR), FLMNoColor when unknown.
uint32_t FLMChannelColor(int channel);
/// YES when the channel is automated or controlled (FL's own test); YES when unknown.
BOOL FLMChannelControlled(int channel);


/// Hooks FL's own strip inserts and deletes inside the inserts (its mixer menu's Insert and Delete, Trim unused, …);
/// call once FL's engine is loaded. Changes made while a mod's undo group is open or FL's undo or redo runs are not
/// recorded. NO when a hook failed.
BOOL FLMMixerStructureStart(void);
/// The recorded inserts and deletes since the last clear, in FL's order: @[@"+", at] or @[@"-", strip] in the numbering
/// of that moment, one per strip. `clear` empties the record.
NSArray<NSArray *> *FLMMixerStructure(BOOL clear);
/// A mod's say over FL's own strip deletes (the deletes recorded above): a reason refuses the delete before FL makes
/// its entry (nothing deleted; the mod tells the user why), nil lets it go. One veto; the last one set wins.
void FLMMixerStructureVeto(NSString *_Nullable (^_Nullable veto)(NSIndexSet *strips));

/// FL's mixer Separator of an insert (a gap before its strip): 1, 0, or -1 when unknown.
int FLMMixerSeparator(int track);
/// Sets the Separator without a history entry; FL lays its mixer out again, as its menu item does. NO when unavailable.
BOOL FLMMixerSetSeparator(int track, BOOL on);
NS_ASSUME_NONNULL_END
