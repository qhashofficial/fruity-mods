// FL's current theme colors (Options > Theme: Highlight, Mute, Option, Selected and the meter colors, as its .flstheme
// files name them), read from FL each tick, so the mod's knobs, LEDs and meters take the colors FL's own controls take.
// Main thread only.
#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

/// Posted on the main thread when FL's theme colors changed.
extern NSString *const FLMThemeChanged;

/// Reads FL's theme colors; when they changed since the last call, sets the controls' palette (FLMPaletteSet) and posts
/// FLMThemeChanged. Cheap: call it from the tick.
void FLMThemeRefresh(void);
/// Dev: FL's theme values as FL stores them (0x00BBGGRR; Selected is 0x00RRGGBB), as hex text ({"highlight", "option",
/// "mute", "selected", "meters"}); empty when unavailable.
NSDictionary *FLMThemeRaw(void);

/// FL's theming of a base color of its default look (0xRRGGBB in and out), as FL paints its surfaces: FL's own
/// ThemeColor with every step (hue, saturation, lightness, contrast); a port of its lightness and contrast steps when
/// that function isn't there.
uint32_t FLMThemeSurface(uint32_t rgb);
/// The same for FL's dark border lines, which FL draws darker than its surfaces: ThemeColor without its contrast step,
/// then FL's contrast step once at the theme's amount (fitted to FL's lines: within one level on the Dark theme). The
/// color as it is while theming is off.
uint32_t FLMThemeLine(uint32_t rgb);
/// The theme's TextColor, 0xRRGGBB; 0xC9CFD3 when unavailable.
uint32_t FLMThemeText(void);
/// The theme's Selected, 0xRRGGBB; 0xA8E44A when unavailable.
uint32_t FLMThemeSelectedColor(void);

NS_ASSUME_NONNULL_END
