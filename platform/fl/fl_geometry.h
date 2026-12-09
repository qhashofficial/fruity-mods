// FL's Playlist on screen, read from FL's own layout: the track header column, the clip grid, each track's row and
// the time scale. FL's panels are drawn into the Playlist form's one view; their positions come from FL's control
// fields, each track's top and height from the record FL lays it out in. Main thread only.
// Rectangles are in the Playlist window's coordinates (points, y up).
#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

/// The view of FL's Playlist form (cached while the form's handle stays the same); nil when FL has none.
NSView *_Nullable FLMPlaylistFormView(void);

/// The Playlist's layout as FLMPlaylistGeometryRead found it: a snapshot that doesn't follow FL's later scrolls, zooms
/// or resizes.
@interface FLMPlaylistGeometry : NSObject
@property (readonly) NSWindow *window;                        ///< the Playlist's window
@property (readonly) NSRect headers, grid;                    ///< the track header column; the clip area
@property (readonly) NSRect ruler;                            ///< FL's time ruler above the grid
@property (readonly) CGFloat strip;                           ///< FL's selection strip's width (headers' right edge)
@property (readonly) double pointsPerTick;                    ///< points per song tick: the horizontal zoom
@property (readonly) CGFloat scale;                           ///< points per FL pixel
@property (readonly) int ppq, songEnd;                        ///< ticks per quarter note; the song's end in ticks
- (NSRect)headerOfTrack:(int)track;                           ///< NSZeroRect: height 0 or outside the column
- (NSRect)rowOfTrack:(int)track;                              ///< the same span across the grid
- (NSRect)muteOfTrack:(int)track;                             ///< FL's mute switch there; NSZeroRect when FL drew none
/// The free span of the header's lower line, as high as a 14 pt control centred on FL's mute switch: from right of FL's
/// "…" to left of its icon and buttons (with `icons` NO the icon's place counts as free: the span a hover may use).
/// NSZeroRect when FL draws the header on one line (its mute switch not below the middle) or drew no mute switch.
- (NSRect)lineOfTrack:(int)track icons:(BOOL)icons;
- (int)trackAtY:(CGFloat)y;                                   ///< the track whose header spans window y; 0: none
- (CGFloat)xOfTick:(double)tick;                              ///< the window x of a song tick
- (double)tickAtX:(CGFloat)x;                                 ///< the song tick at window x
- (NSArray<NSNumber *> *)visibleTracks;                       ///< top down
@end

/// The Playlist's layout now; nil when the Playlist is hidden or an anchor is missing. Reads only.
FLMPlaylistGeometry *_Nullable FLMPlaylistGeometryRead(void);
/// YES when `point` (window coordinates, y up) of `window` lands on FL's Playlist form or a view inside it, as AppKit's
/// own hit test finds it: no other FL window covers it there.
BOOL FLMPlaylistHitPoint(NSWindow *_Nullable window, NSPoint point);
/// FLMPlaylistHitPoint for a mouse event's window and point.
BOOL FLMPlaylistHit(NSEvent *event);
/// Hooks FL's paint of the header column; call once from the constructor (a second call does nothing).
void FLMPlaylistGeometryStart(void);
/// Adds an observer run inside FL's paint of the Playlist's header column, right after FL painted it, with that column
/// (FL's control: draw through fl_paint.h on FLMPaintDIB(panel), in its pixels; no window ordering, no model read
/// there); any number of observers.
void FLMPlaylistOnRepaint(void (^block)(void *panel));
/// FL paints that part of the Playlist (window coordinates) again, as its own invalidation.
void FLMPlaylistRepaint(NSRect rect);
/// FL pixels (origin top left of the form) -> window points; `scale` = points per FL pixel. Pure.
NSRect FLMGeometryToWindow(NSRect flRect, CGFloat scale, NSRect formInWindow);

NS_ASSUME_NONNULL_END
