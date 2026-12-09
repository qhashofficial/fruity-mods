// The ring's colors from the three FL gives (editor_color), pure. Colors 0xAARRGGBB.
#ifndef FMRADIAL_PALETTE_H
#define FMRADIAL_PALETTE_H
#include <stdint.h>

/// Per channel a + (b - a) * t, rounded; a's alpha.
uint32_t FMRadialMix(uint32_t a, uint32_t b, float t);

/// The ring's colors: ground, text and border as FL gives them, and the hovered wedge's and the dividers' mixed from
/// them.
typedef struct { uint32_t ground, text, border, hover, divider; } FMRadialPalette;
/// The palette from FL's three colors. The hovered wedge leans toward the text color, the dividers toward FL's panel
/// line: both stay readable on light and dark themes because FL pairs ground and text for contrast.
FMRadialPalette FMRadialPaletteMake(uint32_t ground, uint32_t text, uint32_t border);

#endif
