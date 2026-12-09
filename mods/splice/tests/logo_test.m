// Pure tests of Splice's mark on the tab (logo_mask): the mask from images made in memory, the tint, the port of FL's
// tab layout. No FL, no file. Built with logo_mask.m alone and run from the repo root by tests/native/run.sh. Prints
// PASS/FAIL lines; exit status = number of failures.
#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>
#import <ImageIO/ImageIO.h>
#import "logo_mask.h"

static int failures;

static void check(BOOL ok, NSString *what) {
    printf("%s %s\n", ok ? "PASS" : "FAIL", what.UTF8String);
    if (!ok) failures++;
}

// A w x h PNG in memory. `draw` paints it in CoreGraphics' coordinates (origin bottom left); `opaque`: no alpha
// channel.
static NSData *png(int w, int h, BOOL opaque, void (^draw)(CGContextRef c)) {
    CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
    CGContextRef c = CGBitmapContextCreate(NULL, w, h, 8, 0, rgb,
                                           opaque ? (CGBitmapInfo)kCGImageAlphaNoneSkipLast : (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    draw(c);
    CGImageRef image = CGBitmapContextCreateImage(c);
    NSMutableData *data = [NSMutableData data];
    CGImageDestinationRef dest = CGImageDestinationCreateWithData((__bridge CFMutableDataRef)data, CFSTR("public.png"), 1, NULL);
    CGImageDestinationAddImage(dest, image, NULL);
    CGImageDestinationFinalize(dest);
    CFRelease(dest);
    CGImageRelease(image);
    CGContextRelease(c);
    CGColorSpaceRelease(rgb);
    return data;
}

static BOOL rectIs(FLMSPLRect r, int l, int t, int rr, int b) { return r.l == l && r.t == t && r.r == rr && r.b == b; }

static void test_sizes(void) {
    float scales[] = {1, 1.25, 1.5, 2, 2.5, 3, 4};
    int glyph[] = {16, 20, 24, 32, 40, 48, 64}, logo[] = {14, 17, 21, 28, 35, 42, 56};
    BOOL g = YES, l = YES;
    for (int i = 0; i < 7; i++) {
        g = g && FLMSPLGlyphPixels(scales[i]) == glyph[i];
        l = l && FLMSPLLogoHeight(scales[i]) == logo[i];
    }
    check(g, @"logo: FL's tab glyph size Trunc(16 x scale) at 1, 1.25, 1.5, 2, 2.5, 3, 4");
    check(l, @"logo: the mark's height 7/8 of it");
}

static void test_layout(void) {
    FLMSPLRect item = {104, 0, 208, 66};
    check(rectIs(FLMSPLTabInner(item, 2, 2, 0), 112, 6, 200, 64), @"logo: FL's inner rect of a Browser tab at scale 2");
    check(rectIs(FLMSPLTabInner(item, 2, 2, 1), 108, 6, 204, 64), @"logo: FL's inner rect of a notification-panel tab");
    FLMSPLRect any = {0, 0, 100, 60};
    check(FLMSPLTabIconKind(any, 2, 0, 1) == FLMSPLTabIconAlone && FLMSPLTabIconKind(any, 2, 0, 2) == FLMSPLTabIconNone &&
          FLMSPLTabIconKind(any, 2, 1, 1) == FLMSPLTabIconNone, @"logo: icons mode, text mode, the notification panel");
    int w2[] = {100, 101, 152, 153}, w125[] = {62, 63, 95, 96};
    FLMSPLTabIcon want[] = {FLMSPLTabIconAlone, FLMSPLTabIconNone, FLMSPLTabIconNone, FLMSPLTabIconWithText};
    BOOL two = YES, quarter = YES;
    for (int i = 0; i < 4; i++) {
        two = two && FLMSPLTabIconKind((FLMSPLRect){0, 0, w2[i], 60}, 2, 0, 0) == want[i];
        quarter = quarter && FLMSPLTabIconKind((FLMSPLRect){0, 0, w125[i], 60}, 1.25, 0, 0) == want[i];
    }
    check(two, @"logo: by room at scale 2: icon to 100 px, text to 152, both above");
    check(quarter, @"logo: by room at scale 1.25: icon to 62 px, text to 95, both above");
    int x, y;
    FLMSPLLogoOrigin((FLMSPLRect){112, 6, 200, 64}, 2, 2, FLMSPLTabIconAlone, 0, 20, 28, &x, &y);
    check(x == 146 && y == 20, [NSString stringWithFormat:@"logo: icon alone centred on FL's glyph box (146, 20): %d, %d", x, y]);
    FLMSPLLogoOrigin((FLMSPLRect){8, 6, 292, 64}, 2, 2, FLMSPLTabIconWithText, 100, 20, 28, &x, &y);
    check(x == 81 && y == 20, [NSString stringWithFormat:@"logo: with text, centred on the glyph's advance (81, 20): %d, %d", x, y]);
    FLMSPLLogoOrigin((FLMSPLRect){8, 6, 292, 64}, 2, 2, FLMSPLTabIconWithText, 260, 20, 28, &x, &y);
    check(x == 21, [NSString stringWithFormat:@"logo: with a long caption, FL's 4 pt minimum (21): %d", x]);
}

static void test_tint(void) {
    uint8_t mask[] = {0, 128, 255};
    uint32_t px[3];
    FLMSPLLogoTint(mask, 3, 1, 0xffda833a, px, 3);
    check(px[0] == 0 && px[1] == 0x806d421d && px[2] == 0xffda833a,
          [NSString stringWithFormat:@"logo: premultiplied tint: %08X %08X %08X", px[0], px[1], px[2]]);
    uint8_t square[] = {255, 255, 255, 255};
    uint32_t grid[10];
    for (int i = 0; i < 10; i++) grid[i] = 0x12345678;
    FLMSPLLogoTint(square, 2, 2, 0xff000000 | 0x102030, grid, 5);
    check(grid[0] == 0xff102030 && grid[1] == 0xff102030 && grid[5] == 0xff102030 && grid[6] == 0xff102030 &&
          grid[2] == 0x12345678 && grid[4] == 0x12345678 && grid[7] == 0x12345678, @"logo: tint rows land at the stride");
}

static void test_mask(void) {
    NSData *disc = png(71, 100, NO, ^(CGContextRef c) {
        CGContextSetRGBFillColor(c, 1, 1, 1, 1);
        CGContextFillEllipseInRect(c, CGRectMake(10, 25, 51, 51));
    });
    int w = 0;
    NSData *m = FLMSPLLogoMask(disc, 28, &w);
    const uint8_t *p = m.bytes;
    check(m && w == 20 && m.length == 560 && p[14 * 20 + 10] >= 250 && p[0] == 0,
          [NSString stringWithFormat:@"logo: a 71 x 100 disc at height 28: %d x 28, centre %d, corner %d", w, p ? p[290] : -1, p ? p[0] : -1]);
    NSData *top = png(71, 100, NO, ^(CGContextRef c) {  // CoreGraphics' y up: the top half of the picture
        CGContextSetRGBFillColor(c, 1, 1, 1, 1);
        CGContextFillRect(c, CGRectMake(0, 50, 71, 50));
    });
    m = FLMSPLLogoMask(top, 20, &w);
    p = m.bytes;
    check(m && p[2 * w + w / 2] > 200 && p[17 * w + w / 2] == 0, @"logo: the mask's first row is the picture's top");
    NSData *opaque = png(71, 100, YES, ^(CGContextRef c) {
        CGContextSetRGBFillColor(c, 1, 1, 1, 1);
        CGContextFillRect(c, CGRectMake(0, 0, 71, 100));
    });
    check(!FLMSPLLogoMask(opaque, 28, &w), @"logo: a picture without alpha is no mark");
    NSData *clear = png(71, 100, NO, ^(CGContextRef c) {});
    NSData *solid = png(71, 100, NO, ^(CGContextRef c) {
        CGContextSetRGBFillColor(c, 1, 1, 1, 1);
        CGContextFillRect(c, CGRectMake(0, 0, 71, 100));
    });
    check(!FLMSPLLogoMask(clear, 28, &w) && !FLMSPLLogoMask(solid, 28, &w), @"logo: a blank or a solid picture is no mark");
    uint8_t noise[64];
    for (int i = 0; i < 64; i++) noise[i] = (uint8_t)(i * 37 + 11);
    check(!FLMSPLLogoMask(nil, 28, &w) && !FLMSPLLogoMask([NSData data], 28, &w) &&
          !FLMSPLLogoMask([NSData dataWithBytes:noise length:64], 28, &w), @"logo: no data, empty data, not an image: no mask");
    check(!FLMSPLLogoMask(disc, 0, &w) && !FLMSPLLogoMask(disc, 5000, &w), @"logo: heights 0 and 5000: no mask");
}

int main(void) {
    @autoreleasepool {
        test_sizes();
        test_layout();
        test_tint();
        test_mask();
    }
    return failures;
}
