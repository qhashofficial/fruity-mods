// Makes Fruity Mods' app icon set from the square artwork in assets/icon: the artwork is a rounded square on a black
// background with no alpha. The black outside the rounded square becomes transparent: the square's outline is measured
// from the image (a ray from the centre every quarter degree, to the first pixel brighter than the background), drawn
// a little inside the measured edge, so no background pixel blends into the icon's edge. The square is scaled to
// Apple's icon grid (an 824 px body on a 1024 px canvas) and each smaller size is halved from the one above.
// A second artwork, when given, is used for the 32 and 16 px icons instead: a drawing made for those sizes (fewer,
// larger details) reads where the full drawing, shrunk, turns to mush.
// Usage: make_icon <source.png> <out.iconset> [small-source.png]   (then: iconutil -c icns <out.iconset>)
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <ImageIO/ImageIO.h>
#include <math.h>

static const int kRays = 1440;           // one ray every 0.25 degrees
static const double kBackground = 4;     // luminance above this is the square (the background is 0 or 1)
static const double kInset = 2;          // source pixels between the measured edge and the mask's edge
static const double kCanvas = 1024, kBody = 824;
static const size_t kSmall = 32;          // the largest icon drawn from the small-size artwork

static uint8_t *gPx;
static long gW, gH;

static double lum(double x, double y) {  // bilinear, top-origin pixel coordinates; outside the image is background
    x -= 0.5, y -= 0.5;
    long x0 = (long)floor(x), y0 = (long)floor(y);
    double fx = x - x0, fy = y - y0, v = 0;
    for (int j = 0; j < 2; j++)
        for (int i = 0; i < 2; i++) {
            long xi = x0 + i, yi = y0 + j;
            if (xi < 0 || yi < 0 || xi >= gW || yi >= gH) continue;
            const uint8_t *p = gPx + 4 * (yi * gW + xi);
            v += (i ? fx : 1 - fx) * (j ? fy : 1 - fy) * (0.2126 * p[0] + 0.7152 * p[1] + 0.0722 * p[2]);
        }
    return v;
}

static CGContextRef canvas(size_t side) {
    CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef c = CGBitmapContextCreate(NULL, side, side, 8, 0, cs, kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(cs);
    CGContextSetInterpolationQuality(c, kCGInterpolationHigh);
    return c;
}

static BOOL writePNG(CGImageRef image, NSString *path) {
    CGImageDestinationRef d = CGImageDestinationCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:path],
                                                              CFSTR("public.png"), 1, NULL);
    if (!d) return NO;
    CGImageDestinationAddImage(d, image, NULL);
    BOOL ok = CGImageDestinationFinalize(d);
    CFRelease(d);
    return ok;
}

// Half the size of `image` (to `px` pixels): each step averages 2x2 pixels, so small sizes don't alias.
static CGImageRef halved(CGImageRef image, size_t px) {
    CGContextRef c = canvas(px);
    CGContextDrawImage(c, CGRectMake(0, 0, px, px), image);
    CGImageRelease(image);
    CGImageRef half = CGBitmapContextCreateImage(c);
    CGContextRelease(c);
    return half;
}

// The artwork at `path` on Apple's 1024 px icon grid, transparent outside its rounded square; NULL (with the reason
// printed) when the image can't be read or holds no rounded square.
static CGImageRef gridded(const char *path) {
    @autoreleasepool {
        CGImageSourceRef src = CGImageSourceCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:@(path)], NULL);
        CGImageRef image = src ? CGImageSourceCreateImageAtIndex(src, 0, NULL) : NULL;
        if (!image) {
            fprintf(stderr, "make_icon: can't read %s\n", path);
            return NULL;
        }
        gW = (long)CGImageGetWidth(image), gH = (long)CGImageGetHeight(image);
        CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        gPx = calloc((size_t)(gW * gH), 4);
        CGContextRef read = CGBitmapContextCreate(gPx, gW, gH, 8, gW * 4, cs, kCGImageAlphaPremultipliedLast);
        CGContextDrawImage(read, CGRectMake(0, 0, gW, gH), image);  // memory row 0 is the image's top row

        // The square's bounding box, then its outline along rays from the box's centre.
        long minX = gW, maxX = -1, minY = gH, maxY = -1;
        for (long y = 0; y < gH; y++)
            for (long x = 0; x < gW; x++)
                if (lum(x + 0.5, y + 0.5) > kBackground) {
                    if (x < minX) minX = x;
                    if (x > maxX) maxX = x;
                    if (y < minY) minY = y;
                    if (y > maxY) maxY = y;
                }
        if (maxX < 0 || maxX - minX < gW / 2 || maxY - minY < gH / 2) {
            fprintf(stderr, "make_icon: no rounded square found in %s\n", path);
            return NULL;
        }
        double cx = (minX + maxX + 1) / 2.0, cy = (minY + maxY + 1) / 2.0;
        double side = fmax(maxX + 1 - minX, maxY + 1 - minY), far = hypot(gW, gH);
        double r[kRays], smooth[kRays];
        for (int i = 0; i < kRays; i++) {
            double th = 2 * M_PI * i / kRays, dx = cos(th), dy = sin(th), prev = 0;
            r[i] = 0;
            for (double t = far; t > 0; t -= 0.25) {
                double l = lum(cx + dx * t, cy + dy * t);
                if (l > kBackground) {
                    r[i] = t + 0.25 * (l - kBackground) / fmax(l - prev, 1e-6);  // where it crossed the threshold
                    break;
                }
                prev = l;
            }
            if (r[i] < side / 4) {
                fprintf(stderr, "make_icon: ray %d found no edge\n", i);
                return NULL;
            }
        }
        for (int i = 0; i < kRays; i++) {  // average over +-1 degree: the measured edge is a pixel grid
            double s = 0;
            for (int k = -4; k <= 4; k++) s += r[(i + k + kRays) % kRays];
            smooth[i] = s / 9 - kInset;
        }
        CGMutablePathRef outline = CGPathCreateMutable();  // in the source's CG coordinates (origin bottom left)
        for (int i = 0; i < kRays; i++) {
            double th = 2 * M_PI * i / kRays;
            CGPoint p = CGPointMake(cx + smooth[i] * cos(th), gH - (cy + smooth[i] * sin(th)));
            if (i == 0) CGPathMoveToPoint(outline, NULL, p.x, p.y);
            else CGPathAddLineToPoint(outline, NULL, p.x, p.y);
        }
        CGPathCloseSubpath(outline);

        // 1024 px: the square scaled to the grid's body and centred, clipped to its outline.
        CGContextRef big = canvas((size_t)kCanvas);
        double scale = kBody / side;
        CGContextTranslateCTM(big, kCanvas / 2, kCanvas / 2);
        CGContextScaleCTM(big, scale, scale);
        CGContextTranslateCTM(big, -cx, -(gH - cy));
        CGContextAddPath(big, outline);
        CGContextClip(big);
        CGContextDrawImage(big, CGRectMake(0, 0, gW, gH), image);
        printf("square %.0f px at (%.1f, %.1f) in a %ldx%ld image: %s\n", side, cx, cy, gW, gH, path);
        return CGBitmapContextCreateImage(big);
    }
}

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc != 3 && argc != 4) {
            fprintf(stderr, "usage: make_icon <source.png> <out.iconset> [small-source.png]\n");
            return 64;
        }
        CGImageRef level = gridded(argv[1]), small = argc == 4 ? gridded(argv[3]) : NULL;
        if (!level || (argc == 4 && !small)) return 1;
        for (size_t px = (size_t)kCanvas / 2; small && px > kSmall; px /= 2) small = halved(small, px);

        NSString *out = @(argv[2]);
        [NSFileManager.defaultManager createDirectoryAtPath:out withIntermediateDirectories:YES attributes:nil error:nil];
        // Each pixel size and the iconset names that use it (1024 is 512@2x; 32 is 16@2x and 32; ...).
        NSDictionary<NSNumber *, NSArray<NSString *> *> *names = @{
            @1024: @[@"icon_512x512@2x"], @512: @[@"icon_512x512", @"icon_256x256@2x"],
            @256: @[@"icon_256x256", @"icon_128x128@2x"], @128: @[@"icon_128x128"], @64: @[@"icon_32x32@2x"],
            @32: @[@"icon_32x32", @"icon_16x16@2x"], @16: @[@"icon_16x16"]};
        for (size_t px = (size_t)kCanvas; px >= 16; px /= 2) {
            if (px == kSmall && small) {  // from here down, the drawing made for small sizes
                CGImageRelease(level);
                level = small;
            }
            if (px < (size_t)kCanvas) level = halved(level, px);
            for (NSString *name in names[@(px)])
                if (!writePNG(level, [out stringByAppendingPathComponent:[name stringByAppendingString:@".png"]])) {
                    fprintf(stderr, "make_icon: can't write %s\n", name.UTF8String);
                    return 1;
                }
        }
        printf("-> %s\n", argv[2]);
        return 0;
    }
}
