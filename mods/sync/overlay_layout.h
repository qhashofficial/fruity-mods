// The track header rows' layout, knob and meter math and the overlays' view-state rule. Pure: no FL access. Rectangles
// are in the overlay's coordinates (points, y up).
#import <Foundation/Foundation.h>
#import "ableton.h"

NS_ASSUME_NONNULL_BEGIN

/// A header control (FLMHeaderHit): the volume, pan and stereo knobs, the automation (A) button, its chooser, the
/// meter.
typedef NS_ENUM(int, FLMHeaderPart) { FLMPartNone, FLMPartVolume, FLMPartPan, FLMPartStereo, FLMPartAuto, FLMPartChooser, FLMPartMeter };
/// The controls of one header (`a` is the automation button); NSZeroRect = not drawn.
typedef struct { NSRect volume, pan, stereo, a, chooser, meter; } FLMHeaderRects;

/// header: a track's header (y up); strip: FL's selection strip at its right edge. automation: the A button exists;
/// autoOn: this track shows automation; meters: the meter exists.
/// Nothing is drawn unless the header is 80 pt wide without the strip and 18 pt high. Controls are 14 pt squares in
/// the header's top band (y = maxY - 16), from `maxX - strip - 4` leftwards: meter (6 wide), 2 pt, A, 4 pt, stereo,
/// 2, pan, 2, volume; an absent control takes its width and the gap it needed with it (the meter then sits 4 pt from
/// stereo). With autoOn the chooser gets a second band (y = maxY - 34, from volume's left edge to the right-most
/// control's right edge) in a header at least 36 pt high; a lower one gives it the three knobs' place, knobs not
/// drawn.
FLMHeaderRects FLMHeaderLayout(NSRect header, CGFloat strip, BOOL automation, BOOL autoOn, BOOL meters);
/// The controls on a header's lower line (the name line stays FL's): `line` is the free span of that line between
/// FL's own drawing (its "…" on the left, its icons and mute switch on the right), as high as the controls may be.
/// Right-aligned in it: the meter (6 wide, 2 pt gap), stereo, pan, volume with 2 pt gaps; knobs are 14 pt, smaller to
/// fit (in half points), as high as the line at most, centred in it. The meter goes first (under three 9 pt knobs),
/// then the knobs shrink to FLMKnobMin, then the stereo knob goes (volume and pan down to FLMKnobMin); nothing below
/// that. a and chooser stay zero.
FLMHeaderRects FLMHeaderLineLayout(NSRect line, BOOL meters);
/// The smallest knob drawn: its 1.25 pt value ring still leaves a 3 pt cap (FLMKnobDraw), the value readable.
static const CGFloat FLMKnobMin = 7;
/// The control at `p`, FLMPartNone outside every drawn one.
FLMHeaderPart FLMHeaderHit(FLMHeaderRects rects, NSPoint p);
/// A knob's value after a drag of `dy` points up from `start`: 200 pt = the whole range, 2000 pt with fine; clamped
/// 0…1.
double FLMKnobDrag(double start, CGFloat dy, BOOL fine);
/// A knob's default value: volume 0.8, pan 0.5, stereo 0.5.
double FLMKnobDefault(FLMHeaderPart part);
/// Linear peak → bar height as FL draws its level: peak × 0.85, `full` from +1.4 dB.
CGFloat FLMMeterHeight(float peak, CGFloat full);
/// View state taken under `base` may stay: same resets, same arrangement (undo travel only means: read again).
BOOL FLMOverlayStateValid(FLMWatchMark base, FLMWatchMark now);

NS_ASSUME_NONNULL_END
