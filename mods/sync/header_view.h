// The track header rows' content: volume, pan and stereo separation knobs on each row's lower line and FL's level meter
// in FL's strip at the header's right edge, laid out by FLMHeaderLineLayout (FLMHeaderLayout with the A button). Drawn
// natively inside FL's paint of the header column (fl_paint.h): FL's own knob stamped, FL's own meter routine, under
// FL's clip. Layout and hit test in the header column's points (y up, its bottom left); the paint converts to FL's
// pixels. No FL access but through fl_paint. Main thread only.
#import <Foundation/Foundation.h>
#import "overlay_layout.h"

NS_ASSUME_NONNULL_BEGIN

/// One track header's row: where it is, the mixer track it drives and what it shows.
@interface FLMHeaderRow : NSObject
@property int track, mixer;                       ///< the Playlist track; the mixer track its knobs and meter drive
@property NSRect header;                          ///< in the column's points
/// The free span of its lower line (FLMHeaderLineLayout); zero: no controls.
@property NSRect line;
@property CGFloat strip;                          ///< the width of FL's strip at the header's right edge
@property BOOL selected;                          ///< FL's selection (its outline stays FL's, kept over the meter)
@property BOOL muted;                             ///< FL's mute switch off
@property uint32_t tint;                          ///< the track's header body color as FL themes it (0xFFRRGGBB)
@property double volume, pan, stereo;             ///< 0…1
/// Shows automation / has an automated parameter (a dot on the A button).
@property BOOL autoOn, automated;
@property BOOL ownMeter;                          ///< FL meters this header itself (its own setting): no meter of ours
@property BOOL unsync;                            ///< unsync (Sync mode): no controls, a small ring in its strip
@property (copy, nullable) NSString *chooser;     ///< "Mixer channel › Volume"; nil draws "Pick a parameter"
@end

/// The header rows' layout, hit test and paint.
@interface FLMHeaderView : NSObject
@property (nonatomic, copy) NSArray<FLMHeaderRow *> *rows;  ///< the rows of the visible headers
@property BOOL automation, meters;                ///< whether the A button / the meters exist
/// The knobs drawn (Track knobs; on from the start); FL's meter in the strip at the header's right edge (Track meters).
@property BOOL knobs, stripMeters;
/// The row's parts: FLMHeaderLineLayout on its lower line without the A button, FLMHeaderLayout with it. The meter is
/// the strip's (FL places its meter there itself).
- (FLMHeaderRects)rectsOf:(FLMHeaderRow *)row;
/// The row whose header holds p and its part there (FLMPartNone between controls); nil where a row draws nothing.
- (nullable FLMHeaderRow *)rowAt:(NSPoint)p part:(nullable FLMHeaderPart *)part;
/// Inside FL's paint of the header column `panel` (pixels per point `k`, the column `height` points high): every row's
/// knobs, then FL's meters; `metersOnly`: FL paints only its strip column (its meter tick), the knobs are left alone.
- (void)paintPanel:(void *)panel dib:(void *)dib pixels:(CGFloat)k height:(CGFloat)height metersOnly:(BOOL)metersOnly;
@end

NS_ASSUME_NONNULL_END
