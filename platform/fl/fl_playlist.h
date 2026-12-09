// Drives FL's own Playlist operations from the mod (main thread only).
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Inserts an empty track above `track` (1-based) exactly like the track menu's "Insert one".
BOOL FLMPlaylistInsertAbove(int track);

/// Groups tracks first..last under the track above them (`first - 1`), like selecting them and
/// choosing "Group with above track". Leaves exactly those tracks selected.
BOOL FLMPlaylistGroupUnder(int first, int last);

/// Deletes a free or audio track without FL's question: FL's own entry "delete playlist track(s)",
/// FL's inner delete and its two refreshes. NO for an instrument track (FL asks about its channel).
BOOL FLMPlaylistDelete(int track);

/// FL's Move up (direction -1) / Move down (+1) for `track` alone.
BOOL FLMPlaylistMove(int track, int direction);

/// Audio track mode through FL's own path: FL's Track mode > Audio track item for `mixer` (FL's edition check
/// included); NO when FL would refuse or ask (mixer not an insert, linked to another audio track, controlled by a
/// channel; an instrument track).
BOOL FLMPlaylistSetModeAudio(int track, int mixer);
/// Instrument track mode: FL's "use existing channel as instrument track" without its reroute question; NO when FL
/// would show an error.
BOOL FLMPlaylistSetModeInstrument(int track, int channel);
/// Free track mode: FL's "unassign track(s) mode"; an instrument track through FL's own steps, without its "Unlink
/// channel and mixer track?" question.
BOOL FLMPlaylistSetModeFree(int track);

/// FL's Split by channel for `pattern` (1…999), as its Patterns menu does it after asking: one FL entry "Split
/// pattern". The first channel keeps the pattern and its track; each other channel gets a new pattern (inserted after
/// it) whose clips go on the following tracks, FL inserting a track where the next one holds any clip. `options` are
/// the question's boxes: bit 0 "Create an instrument track for each pattern" (each such track becomes an instrument
/// track of its channel), bit 1 "Group new tracks below first pattern". NO when unavailable or when FL split nothing.
BOOL FLMPatternSplitByChannel(int pattern, uint32_t options);

/// FL's own track-menu Group with above track and Ungroup (EEPLTrackLinkMenuClick, Tag 0 and 1) and Delete
/// (EEPLTrackDelMenuClick): `around(kind, fl)` runs instead, kind @"group", @"ungroup" or @"delete", and calls fl() for
/// FL's own handler (it acts on the selected tracks). Registers published-method hooks: call once from the constructor.
void FLMPlaylistHookMenu(void (^around)(NSString *kind, dispatch_block_t fl));

/// Dev: selects exactly first..last and runs the track menu's Group with above track ("group"), Ungroup or Delete as
/// FL's menu does (through the hooks above). NO when unavailable.
BOOL FLMPlaylistMenuItem(NSString *kind, int first, int last);

/// FL's Playlist track selection (UI state, not undone by FL): the selected tracks of the current
/// arrangement, nil when unavailable.
NSIndexSet *_Nullable FLMPlaylistSelection(void);
/// The tracks FL's mute switch has off (track_enabled 0); nil when unavailable.
NSIndexSet *_Nullable FLMPlaylistMuted(void);
/// Selects exactly first..last (0, 0: none), written into FL's records (no repaint), with the track menu's target set
/// to `first`. NO when unavailable.
BOOL FLMPlaylistSelect(int first, int last);
/// Exactly these tracks selected, written into FL's records (no repaint). NO when unavailable.
BOOL FLMPlaylistSetSelection(NSIndexSet *tracks);

/// Exactly `tracks` selected through FL's own selection function (FL repaints the headers; no channel or mixer
/// follow-ups, no history entry). NO when unavailable.
BOOL FLMPlaylistSelectRepaint(NSIndexSet *tracks);

/// The looks of tracks 1…500 of the current arrangement, into arrays of 501: names[i] FL's stored name (an FPC string:
/// compare by identity, a rename makes a new one; FLMFpcString reads it), colors[i] FL's color (BGR). Index 0 unused.
/// NO when unavailable.
BOOL FLMPlaylistLooks(const void *_Nullable *_Nonnull names, uint32_t *colors);
/// FL's own name-and-color setter (what playlist.setTrackName/setTrackColor run): no history entry; FL repaints and
/// hands the look on to an audio track's mixer track itself. name nil = unchanged, "" = unnamed; color nil = unchanged
/// (FL's value, BGR). NO when unavailable.
BOOL FLMPlaylistSetNameColor(int track, NSString *_Nullable name, NSNumber *_Nullable color);
/// FL's color of a track never colored (BGR); FLMNoColor when unavailable.
uint32_t FLMPlaylistDefaultColor(void);

/// A group's children shown or hidden, as FL's Collapse and its header arrow do it (the parent's byte; with FL's option
/// "Hide collapsed tracks" also what FL resets then), then FL's Playlist update. No history entry. NO when `parent`
/// isn't a group's parent or FL can't be read.
BOOL FLMPlaylistSetExpanded(int parent, BOOL expanded);

/// Tracks 1..count of the current arrangement: @{index, name, mode (0 free, 1 audio, 3 instrument),
/// b8, bc (raw link fields), color, group_parent (-1 when not grouped), selected, expanded (FL's byte: a group
/// parent's children shown)}. nil when unavailable.
NSArray<NSDictionary *> *_Nullable FLMPlaylistTracks(int count);

/// For Playlist tracks (lanes) 1..count: the Channel rack channels their clips play (pattern clips: channels with
/// notes in the pattern; channel clips: their channel). Index 0 unused. nil when unavailable or when
/// FL's lists don't look as the anchors say.
NSArray<NSSet<NSNumber *> *> *_Nullable FLMLaneChannels(int count);

/// For the state dump: per track 0..count (0 unused) its clips @[position, length, source] sorted by
/// position (source as FL stores it: a channel, or 0x5000 + pattern). nil like FLMLaneChannels.
NSArray<NSArray<NSArray<NSNumber *> *> *> *_Nullable FLMLaneClips(int count);

/// For the state dump: patterns 1..999 that hold notes, @{i, notes (count), channels (sorted)}; nil when unavailable or
/// a note list doesn't look as the anchors say.
NSArray<NSDictionary *> *_Nullable FLMPatternList(void);

/// One pass over the current arrangement's clips; each array has 501 entries (track 0 unused): per track the channels
/// it plays, the patterns its pattern clips use and its clips @[position, length, source]; clipChannels (optional): the
/// channels of its audio and automation clips. NO when anything is odd: a list header, a pattern index outside 1…999, a
/// track outside 1…500.
BOOL FLMPlaylistReadLanes(NSArray<NSMutableSet<NSNumber *> *> *channels, NSArray<NSMutableSet<NSNumber *> *> *patterns,
                          NSArray<NSMutableArray *> *clips, NSArray<NSMutableSet<NSNumber *> *> *_Nullable clipChannels);

/// FL's current arrangement, as an identity only (never read through); NULL when unavailable.
const void *_Nullable FLMPlaylistArrangement(void);

/// Hooks FL's own Playlist track insert and delete; call once FL's engine is loaded. NO when a hook failed.
BOOL FLMPlaylistStructureStart(void);
/// YES when both hooks are in.
BOOL FLMPlaylistStructureHooked(void);
/// FL's own Playlist track inserts and deletes since the last clear, in FL's order: @[@"+" or @"-", track] in the
/// numbering of that moment (Insert one, Split by channel, Clone, Delete, ...; not moves, which swap tracks). `clear`
/// empties the record.
NSArray<NSArray *> *FLMPlaylistStructure(BOOL clear);
/// FL's Playlist scrolled vertically by dy of its scrollbar (FL clamps it at the ends); the position after, INT_MIN:
/// unavailable.
int FLMPlaylistScrollBy(double dy);
/// Audio tracks' links to their mixer tracks (b8) in the current arrangement: track -> mixer track, to put back as they
/// were with FLMPlaylistSetAudioLinks. FL's mixer insert moves them along but its undo of the insert doesn't move them
/// back.
NSDictionary<NSNumber *, NSNumber *> *FLMPlaylistAudioLinks(void);
/// Writes links FLMPlaylistAudioLinks read back, for the tracks still in audio mode: no repaint, no entry.
void FLMPlaylistSetAudioLinks(NSDictionary<NSNumber *, NSNumber *> *links);
/// FL's grouped-with-above byte of a track (current arrangement), read as it is: 0 when unavailable.
int FLMPlaylistGrouped(int track);
/// The grouped-with-above byte written as it is: no repaint, no entry. NO when unavailable.
BOOL FLMPlaylistSetGrouped(int track, BOOL grouped);
/// FL's linked-mixer field (b8) of a free track (mode 0) in the current arrangement, written as it is: no repaint, no
/// entry. FL saves and loads it for every track and acts on it only in Audio track mode; -1 is FL's "no link". NO for a
/// track in another mode (FL's own link) or when unavailable.
BOOL FLMPlaylistSetFreeLink(int track, int mixer);
NS_ASSUME_NONNULL_END
