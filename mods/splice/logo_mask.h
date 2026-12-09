// Splice's mark for FL's tab strip, without FL: an image file's alpha as a coverage mask at a size, the mask tinted
// into premultiplied BGRA (what FL's bitmap blend takes), and where FL's tab draw puts a tab's glyph (a port of the
// layout in TTabs' draw item). Foundation, ImageIO and CoreGraphics only (tests/logo_test.m).
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// FL's TRect: left, top, right, bottom.
typedef struct { int32_t l, t, r, b; } FLMSPLRect;

/// The coverage (0…255, *width x height bytes, top row first) of the image in `file`, scaled to `height` pixels and its
/// own proportions. nil: no data, not an image, no alpha channel, a side over 4096, or a mask under 2 % or over 98 %
/// covered (not a mark).
NSData *_Nullable FLMSPLLogoMask(NSData *_Nullable file, int height, int *width);
/// mask x the colour of `argb` (its alpha ignored) as premultiplied 0xAARRGGBB pixels, `stride` pixels a row.
void FLMSPLLogoTint(const uint8_t *mask, int w, int h, uint32_t argb, uint32_t *pixels, int stride);

/// FL's tab glyph font: Trunc(16 x scale), 1…1000.
int FLMSPLGlyphPixels(float scale);
/// 7/8 of FLMSPLGlyphPixels: the ink height of FL's tallest tab glyphs.
int FLMSPLLogoHeight(float scale);
/// How FL's tab draw shows a tab's icon: not at all, alone, or before the caption.
typedef NS_ENUM(int, FLMSPLTabIcon) { FLMSPLTabIconNone, FLMSPLTabIconAlone, FLMSPLTabIconWithText };
/// The rect FL measures the caption in. `corner`: the metrics record's metrics_corner; `style`: TTabs' style byte.
FLMSPLRect FLMSPLTabInner(FLMSPLRect item, float scale, int corner, int style);
/// How FL shows the tab's icon in `inner` (FLMSPLTabInner). `style`, `mode`: TTabs' style and icon mode bytes.
FLMSPLTabIcon FLMSPLTabIconKind(FLMSPLRect inner, float scale, int style, int mode);
/// The top left of a w x h mark centred on the design centre of FL's glyph. `corner` as for FLMSPLTabInner;
/// `textWidth`: FL's measure of the caption (FLMSPLTabIconWithText only).
void FLMSPLLogoOrigin(FLMSPLRect inner, float scale, int corner, FLMSPLTabIcon kind, int textWidth, int w, int h, int *x, int *y);

NS_ASSUME_NONNULL_END
