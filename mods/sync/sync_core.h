// The native Sync core: a reorder of Playlist rows and their strips as permutations, FL's own data functions called
// once per view; strip looks written into the records. FL's functions and fields come from the platform's anchors.
// Main thread only.
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Rows [from, from+count) to start at `to` (the others shift): the rotation as new[t] = old[map[t]], t = 0…501.
void FLMRotationMap(int from, int count, int to, int32_t map[_Nonnull 502]);
/// FL's mixer permutation (strips with their sends, slots and links; no history entry) inside the UI bracket and with
/// the refresh FL's own MoveSelected does around it. NO: an anchor is missing.
BOOL FLMMixerPermute(const int32_t map[_Nonnull 502]);
/// The same rotation of Playlist rows through FL's track swap (adjacent swaps; no history entry, no group jump), then
/// FL's layout. NO: an anchor is missing or a row is out of 1…500.
BOOL FLMPlaylistRotate(int from, int count, int to);
/// FL's Playlist Refresh and Update (layout, header and grid repaint, scroll extent), as FL's Move up/down and Group
/// end.
void FLMPlaylistRelayout(void);

/// A strip's stored name and color: name nil = unchanged, "" = none (FL's mixer then shows its track's name, so Sync
/// stores no strip names); color nil = unchanged, FLMNoColor = FL's default. The name is written into the strip's
/// record, never through FL's SetName, which hands it on to the channels and audio tracks linked to the strip. No
/// history entry. NO: an anchor is missing or `strip` is no insert.
BOOL FLMStripSetLook(int strip, NSString *_Nullable name, NSNumber *_Nullable color);

NS_ASSUME_NONNULL_END
