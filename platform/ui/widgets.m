// FL's controls drawn as FL draws them (widgets.h): used by the mods window, the theme reader and any mod.
#import "widgets.h"
#import "fl_theme.h"

static NSColor *rgb(uint32_t hex) {
    return [NSColor colorWithSRGBRed:(hex >> 16 & 0xFF) / 255.0 green:(hex >> 8 & 0xFF) / 255.0 blue:(hex & 0xFF) / 255.0 alpha:1];
}

static FLMPalette gPalette = {.knob = 0xFB9244, .led = 0x78D008, .selected = 0xA8E44A,  // FL's "Dark"
                              .meter = {0xB8DC4E, 0xA0DC40, 0xFDBB40, 0xEEC54E, 0xFD7830, 0xFD7830}};
void FLMPaletteSet(FLMPalette palette) { gPalette = palette; }

FLMPalette FLMPaletteGet(void) { return gPalette; }

CGFloat FLMKnobAngle(double value) { return (225 - 270 * value) * M_PI / 180; }

static NSRect square(NSRect rect, CGFloat inset) {  // the largest centred square, inset
    CGFloat size = fmin(NSWidth(rect), NSHeight(rect));
    return NSInsetRect(NSMakeRect(NSMidX(rect) - size / 2, NSMidY(rect) - size / 2, size, size), inset, inset);
}

uint32_t FLMMixRGB(uint32_t a, uint32_t b, double t) {
    uint32_t out = 0;
    for (int s = 0; s <= 16; s += 8) {
        double x = (a >> s & 0xFF), y = (b >> s & 0xFF);
        out |= (uint32_t)lround(x + (y - x) * t) << s;
    }
    return out;
}

uint32_t FLMShadeRGB(uint32_t c, int n) {
    uint32_t out = 0;
    for (int s = 0; s <= 16; s += 8) out |= (uint32_t)MAX(0, MIN(255, (int)(c >> s & 0xFF) + n)) << s;
    return out;
}

void FLMLedDraw(NSRect rect, BOOL on) {
    NSRect box = square(rect, 0);
    CGFloat size = NSWidth(box);
    if (size <= 0) return;
    BOOL flipped = NSGraphicsContext.currentContext.isFlipped;
    CGFloat bezel = fmax(0.75, size * 0.09);
    [rgb(0x6B6F74) setFill];
    [[NSBezierPath bezierPathWithOvalInRect:box] fill];
    NSRect inner = NSInsetRect(box, bezel, bezel);
    [(on ? rgb(0x0E1F06) : rgb(0x14181A)) setFill];
    [[NSBezierPath bezierPathWithOvalInRect:inner] fill];
    NSRect lamp = NSInsetRect(inner, bezel * 0.8, bezel * 0.8);
    NSColor *base = rgb(gPalette.led), *white = NSColor.whiteColor, *black = NSColor.blackColor;
    NSGradient *light = on ? [[NSGradient alloc] initWithColors:@[[base blendedColorWithFraction:0.6 ofColor:white], base,
                                                                  [base blendedColorWithFraction:0.25 ofColor:black]]]
                           : [[NSGradient alloc] initWithColors:@[[base blendedColorWithFraction:0.72 ofColor:black],
                                                                  [base blendedColorWithFraction:0.8 ofColor:black],
                                                                  [base blendedColorWithFraction:0.85 ofColor:black]]];
    NSPoint top = NSMakePoint(0, flipped ? -0.35 : 0.35);  // the light's centre, towards the top on the screen
    [light drawInBezierPath:[NSBezierPath bezierPathWithOvalInRect:lamp] relativeCenterPosition:top];
}

