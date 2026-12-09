// Splice's mark without FL (logo_mask.h).
#import "logo_mask.h"
#import <CoreGraphics/CoreGraphics.h>
#import <ImageIO/ImageIO.h>

NSData *FLMSPLLogoMask(NSData *file, int height, int *width) {
    if (!file.length || height < 1 || height > 4096) return nil;
    CGImageSourceRef source = CGImageSourceCreateWithData((__bridge CFDataRef)file, NULL);
    CGImageRef image = source ? CGImageSourceCreateImageAtIndex(source, 0, NULL) : NULL;
    if (source) CFRelease(source);
    if (!image) return nil;
    size_t iw = CGImageGetWidth(image), ih = CGImageGetHeight(image);
    CGImageAlphaInfo info = CGImageGetAlphaInfo(image);
    BOOL alpha = info != kCGImageAlphaNone && info != kCGImageAlphaNoneSkipFirst && info != kCGImageAlphaNoneSkipLast;
    size_t w = iw && ih && iw <= 4096 && ih <= 4096 ? MAX((size_t)1, ((size_t)height * iw + ih / 2) / ih) : 0;
    NSMutableData *mask = alpha && w >= 1 && w <= 4096 ? [NSMutableData dataWithLength:w * (size_t)height] : nil;
    CGContextRef context = mask ? CGBitmapContextCreate(mask.mutableBytes, w, (size_t)height, 8, w, NULL, (CGBitmapInfo)kCGImageAlphaOnly) : NULL;
    if (context) {
        CGContextSetInterpolationQuality(context, kCGInterpolationHigh);
        CGContextDrawImage(context, CGRectMake(0, 0, w, height), image);  // the bitmap's first row is the image's top
        CGContextRelease(context);
    }
    CGImageRelease(image);
    if (!context) return nil;
    NSUInteger sum = 0, full = mask.length * 255;
    const uint8_t *p = mask.bytes;
    for (NSUInteger i = 0; i < mask.length; i++) sum += p[i];
    if (sum * 50 < full || sum * 50 > full * 49) return nil;  // a blank or a solid picture is not a mark
    *width = (int)w;
    return mask;
}

void FLMSPLLogoTint(const uint8_t *mask, int w, int h, uint32_t argb, uint32_t *pixels, int stride) {
    uint32_t r = argb >> 16 & 0xff, g = argb >> 8 & 0xff, b = argb & 0xff;
    for (int y = 0; y < h; y++)
        for (int x = 0; x < w; x++) {
            uint32_t a = mask[y * w + x];
            pixels[y * stride + x] = (a << 24) | (((r * a + 127) / 255) << 16) | (((g * a + 127) / 255) << 8) | ((b * a + 127) / 255);
        }
}

// FL's Trunc as its tab draw computes it: the product in single precision, then frintx of the double less 0.49999996.
static int T(float k, float scale) { return (int)rint((double)(k * scale) - 0.4999999601976776); }

int FLMSPLGlyphPixels(float scale) { return MIN(MAX(abs(T(16, scale)), 1), 1000); }
int FLMSPLLogoHeight(float scale) { return MAX(FLMSPLGlyphPixels(scale) * 7 / 8, 1); }

FLMSPLRect FLMSPLTabInner(FLMSPLRect r, float s, int corner, int style) {
    int dx = style == 0 ? T(4, s) : style == 1 ? T(2, s) : 0, dy = style <= 1 ? T(2, s) : 0;
    return (FLMSPLRect){r.l + dx, r.t + dy + corner, r.r - dx, r.b - dy + corner};
}

FLMSPLTabIcon FLMSPLTabIconKind(FLMSPLRect inner, float s, int style, int mode) {
    if (style == 1) return FLMSPLTabIconNone;
    if (mode == 1) return FLMSPLTabIconAlone;
    if (mode != 0) return FLMSPLTabIconNone;
    int width = inner.r - inner.l;
    return width > T(76, s) ? FLMSPLTabIconWithText : width > T(50, s) ? FLMSPLTabIconNone : FLMSPLTabIconAlone;
}

void FLMSPLLogoOrigin(FLMSPLRect inner, float s, int corner, FLMSPLTabIcon kind, int textWidth, int w, int h, int *x, int *y) {
    int left = inner.l, top = inner.t - corner;  // FL's glyph rect: {left, top, inner.r, inner.b}
    if (kind == FLMSPLTabIconWithText) {
        left += MAX(T(4, s), (inner.r - inner.l - textWidth - T(24, s)) / 2);
        *x = left + (FLMSPLGlyphPixels(s) * 15 / 16 - w) / 2;  // FL's glyphs advance 15/16 em (1920 of 2048)
    } else {
        *x = left + (inner.r - left - w) / 2;
    }
    *y = top + (inner.b - top - h) / 2;
}
