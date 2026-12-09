// The ⇄ of sync patterns: in the Channel rack's caption bar, centred over the mixer-number column, showing FL's current
// pattern's switch (dim: off; a click toggles it, one undo step), and at the right end of the title of every clip of a
// sync pattern. Drawn inside FL's own paint with FL's fill: the rack's caption through its own OnPaint slot, a clip
// right after FL's own clip caption routine. Sync mode and the setting sync.pattern_icons. Main thread only.
#import <Foundation/Foundation.h>
#import "fl_paint.h"

NS_ASSUME_NONNULL_BEGIN

/// Pure: the ⇄ in a square box as filled rectangles (two shafts, each with a stepped head: the upper one pointing
/// right, the lower one left), written to `out`; their number, 0 when the box is under 7 pixels.
int FLMSyncIconRects(FLMPaintRect box, FLMPaintRect out[_Nonnull 14]);
/// The rack's click hook (at once) and the clip caption hook (once FL's engine is loaded). Once, from FLMSyncMain.
void FLMPatternIconsStart(void);
/// Dev: {rack: [l, t, r, b] in the caption's pixels or [], on, pattern, paints, clips, caption_color, caption_limit}.
NSDictionary *FLMPatternIconsState(void);
/// Dev: a left press at the rack icon's centre handed to FL's TopPanelMouseDown handler as FL's mouse dispatch hands
/// it. NO when the icon isn't shown.
BOOL FLMPatternIconsClickDev(void);

NS_ASSUME_NONNULL_END
