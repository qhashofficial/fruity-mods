// The chain panel's layout: the effect slots of one mixer channel as FL's mixer draws its slot list (its right side),
// above a compact Master section (its loaded slots and one add row), as parts that say what they are. Pure but for the
// palette (FLMChainPaletteUpdate reads FL's theme): no FL access, no blocks; chain_view.m paints the parts and takes
// the mouse by their kind. Points, y down from the panel's top. Main thread only.
#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

/// A glyph drawn as FL draws it: the slot arrow (right or down), FL's "+", FL's latency clock.
typedef NS_ENUM(int, FLMGlyph) { FLMGlyphNone, FLMGlyphArrow, FLMGlyphArrowDown, FLMGlyphPlus, FLMGlyphClock };
/// What a part is: chain_view.m paints it and routes the mouse by its kind.
typedef NS_ENUM(int, FLMChainKind) {
    FLMChainFill, FLMChainBox, FLMChainTitle, FLMChainClock, FLMChainSync, FLMChainCollapse, FLMChainRow, FLMChainArrow,
    FLMChainKnob, FLMChainLed, FLMChainPlus, FLMChainText, FLMChainMessage, FLMChainDropLine, FLMChainScrollMark
};

/// One piece of the panel: a filled rectangle with an optional edge (FL's slot border: top, bottom, left), border (a
/// list box), glyph, LED (nil none, else on or off), mix knob (nil none, else its value 0…1) and text.
@interface FLMChainPart : NSObject
@property (copy) NSString *identifier;         ///< its name (FLMChainLayout lists them)
@property (copy, nullable) NSString *text, *hint;  ///< its label; what FL's hint bar shows for it
@property NSRect frame;                        ///< the panel's points, y down
@property uint32_t fill, ink, edge, border;    ///< 0xRRGGBB with 0xFF000000 when set; 0: none
@property CGFloat inset, trail;                ///< text insets from the left and right (4 pt by default)
@property NSTextAlignment align;
@property BOOL wrap;                           ///< a message: words onto as many lines as it takes
@property FLMGlyph glyph;
@property (copy, nullable) NSNumber *led, *knob;  ///< LED: nil none, else on or off; mix knob: nil none, else 0…1
@property FLMChainKind kind;
@property int mixer, slot;                     ///< a slot's parts and a list's "+" (slot -1): which strip and slot
@property BOOL loaded, locked;                 ///< a slot's: a plug-in in it; kept out of solo (FL's other LED glyph)
@property BOOL enabled;                        ///< takes the mouse (a dim clock without a strip doesn't)
@end

/// What a layout depends on besides FL's data: the panel's size and buttons, its scroll, and what is held or dropped.
typedef struct {
    NSSize size;
    BOOL collapsed, abletonOn, keepMaster;  ///< the header only; Sync mode on; Master in sight while collapsed
    int first;                        ///< the strip's first row in sight (whole rows)
    int dragMixer, dragFrom, dragTo;  ///< a row held (dragFrom -1: none) and the slot before which it lands (-1: none)
    int dropMixer, dropSlot;          ///< a file over the panel (dropMixer -1: none; dropSlot -1: the strip's "+")
} FLMChainState;
/// Nothing held, nothing over it, the first row first.
FLMChainState FLMChainStateNone(NSSize size);

/// What a layout measured, for scrolling and FL's layout of the Playlist.
typedef struct {
    int rows, shown, maxFirst;        ///< the strip's rows, how many show, how far `first` goes
    /// Everything whole (FL lays the Playlist out for it, at most 60 % of the column).
    CGFloat preferredHeight;
} FLMChainInfo;

/// The parts for `track` and `master` (`mixer_track` results: {"i", "name", "db", "slots": [{"name", "on", "locked"} |
/// null, …], and per slot, read for empty slots too: "mix": [0…1 | null, …], "on": [bool, …], "locked": [bool, …]}); a
/// message replaces the strip's rows, Master stays. Identifiers: header, title, clock, ableton_mode, chain_panel,
/// slot<k>, menu<k>, mix<k>, dot<k> (k the real slot), box, plus, message, scroll_mark, drop_line, master, master_db,
/// master_box, master_plus and Master's slot parts with "master_".
NSArray<FLMChainPart *> *FLMChainLayout(NSDictionary *_Nullable track, NSDictionary *_Nullable master, NSString *_Nullable message,
                                        FLMChainState state, FLMChainInfo *_Nullable info);
/// The slot before which a row dropped at y (points) lands in `mixer`'s list as laid out: the row under y from its
/// upper half, the next shown row's slot from its lower half, the last shown slot + 1 below the last row; -1 outside
/// the list.
int FLMChainInsertAt(NSArray<FLMChainPart *> *parts, int mixer, CGFloat y);
/// The slot of the row shown after `row` in its list (Master's compact list skips slots), its own + 1 for the last row:
/// a row dropped before its own slot or before this one stays where it is.
int FLMChainNextShown(NSArray<FLMChainPart *> *parts, FLMChainPart *row);
/// The slots of the rows shown in `row`'s list, in order (Master's compact list: its loaded slots).
NSArray<NSNumber *> *FLMChainShownSlots(NSArray<FLMChainPart *> *parts, FLMChainPart *row);
/// FL's theme changed: the colours computed again (FL's own drop line colour too).
void FLMChainPaletteUpdate(void);
/// The column's frame (the panel's ground), as FL's 0xAARRGGBB.
uint32_t FLMChainFrameColor(void);

NS_ASSUME_NONNULL_END
