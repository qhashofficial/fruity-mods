// FL-style controls drawn as FL 2026 draws its own (vectors in its theme's colors: FL ships no artwork for them), into
// the current context, flipped or not. FL's knob is stamped by fl_paint.h (FLMPaintKnob), not drawn here. Main thread.
#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

/// The colors the controls take (0xRRGGBB): FL's theme's once fl_theme.m has read them, FL's default theme ("Dark")
/// until then.
typedef struct {
    /// knob: the arc of a knob from the centre (pan, stereo; FL's Highlight); led: a switch's LED (FL's Mute);
    /// selected: the selection outline and the arc of a knob from the left (volume; FL's Selected green).
    uint32_t knob, led, selected;
    uint32_t meter[6];  ///< a meter from low to high (FL's Meter0-5)
} FLMPalette;
/// Sets the palette; main thread. Views redraw on FLMThemeChanged.
void FLMPaletteSet(FLMPalette palette);
/// The palette in effect.
FLMPalette FLMPaletteGet(void);

/// a + (b - a) t per channel (0xRRGGBB), rounded.
uint32_t FLMMixRGB(uint32_t a, uint32_t b, double t);
/// c + n per channel (0xRRGGBB), clamped to 0-255.
uint32_t FLMShadeRGB(uint32_t c, int n);
/// FL's round LED (a slot's or a strip's switch): green with a highlight when on, dark when off, in a gray bezel. Round
/// in the middle of rect, as wide as its shorter side.
void FLMLedDraw(NSRect rect, BOOL on);

/// A knob's sweep, as FL's: 0 at the lower left, clockwise over the top, 1 at the lower right. In radians,
/// counter-clockwise from +x: 0 → 225°, 1 → -45°.
CGFloat FLMKnobAngle(double value);

NS_ASSUME_NONNULL_END
