// The ring's colors (palette.h): FL's three editor colors as given, and the hover and divider colors mixed from them
// per channel, with the ground's alpha.
#import "palette.h"
#import <math.h>

uint32_t FMRadialMix(uint32_t a, uint32_t b, float t) {
    uint32_t out = a & 0xff000000u;
    for (int shift = 0; shift <= 16; shift += 8) {
        float x = (a >> shift & 0xff), y = (b >> shift & 0xff);
        out |= (uint32_t)lroundf(x + (y - x) * t) << shift;
    }
    return out;
}

FMRadialPalette FMRadialPaletteMake(uint32_t ground, uint32_t text, uint32_t border) {
    return (FMRadialPalette){ground, text, border, FMRadialMix(ground, text, 0.18f), FMRadialMix(ground, border, 0.55f)};
}
