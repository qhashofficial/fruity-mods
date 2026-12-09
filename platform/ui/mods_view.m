// FLMModsView (mods_view.h): flat parts drawn in FL's dark look, built again on every showMods:.
#import "mods_view.h"
#import "widgets.h"

static const CGFloat kWidth = 660, kList = 190, kTitle = 24, kModRow = 36, kSwitch = 24, kFoot = 26, kPad = 14,
                     kHead = 76, kLabel = 206, kLine = 20, kHelp = 14, kGap = 7;

// FL's UI font is condensed: the system font's condensed width is the closest match AppKit has.
static NSFont *font(CGFloat size, NSFontWeight weight) {
    return [NSFont systemFontOfSize:size weight:weight width:NSFontWidthCondensed];
}

// The colors in this file are fixed values taken from FL 26.2's dark look (0xRRGGBB); only the LEDs (widgets.h) take
// FL's theme.
static NSColor *rgb(uint32_t hex) {
    return [NSColor colorWithSRGBRed:(hex >> 16 & 0xFF) / 255.0 green:(hex >> 8 & 0xFF) / 255.0 blue:(hex & 0xFF) / 255.0 alpha:1];
}

static NSColor *stateInk(NSString *state) {
    if ([state isEqual:@"on"]) return rgb(0xB0E263);
    if ([state isEqual:@"off"]) return rgb(0x7D868A);
    return [state hasPrefix:@"refused"] ? rgb(0xE5735C) : rgb(0xE8B04A);  // needs restart
}

static NSColor *colorOf(id hex) {
    unsigned value = 0x808080;
    if ([hex isKindOfClass:NSString.class] && [hex length] == 7 && [hex hasPrefix:@"#"])
        [[NSScanner scannerWithString:[hex substringFromIndex:1]] scanHexInt:&value];
    return rgb(value);
}

static NSString *hexOf(NSColor *color) {
    NSColor *c = [color colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    return [NSString stringWithFormat:@"#%02X%02X%02X", (int)lround(c.redComponent * 255), (int)lround(c.greenComponent * 255),
                                      (int)lround(c.blueComponent * 255)];
}

// What a row shows: its setting's value when that has the type of the row's default, else the default.
static id shown(NSDictionary *row, NSDictionary *values) {
    id value = values[row[@"key"]], fallback = row[@"default"];
    if (!value || !fallback) return value ?: fallback;
    for (Class c in @[NSString.class, NSNumber.class])
        if ([fallback isKindOfClass:c]) return [value isKindOfClass:c] ? value : fallback;
    return value;
}

static CGFloat rowHeight(NSDictionary *row) {
    CGFloat help = [row[@"help"] length] ? kHelp : 0;
    return [row[@"kind"] isEqual:@"section"] ? 12 + kLine + help + 4 : kLine + (help ? help + kGap : 2);
}

static void drawText(NSString *text, NSRect box, NSFont *font, NSColor *ink, NSTextAlignment align) {
    if (!text.length) return;
    NSMutableParagraphStyle *style = [NSMutableParagraphStyle new];
    style.alignment = align;
    style.lineBreakMode = NSLineBreakByTruncatingTail;
    NSDictionary *attrs = @{NSFontAttributeName: font, NSForegroundColorAttributeName: ink, NSParagraphStyleAttributeName: style};
    CGFloat height = ceil([text sizeWithAttributes:attrs].height);
    [text drawWithRect:NSMakeRect(box.origin.x, round(NSMidY(box) - height / 2), box.size.width, height)
               options:NSStringDrawingUsesLineFragmentOrigin | NSStringDrawingTruncatesLastVisibleLine attributes:attrs];
}

// One flat piece of the window: a fill, text (and a second line), a switch box or a choice's option; clickable with an
// action.
@interface FLMModsPart : NSView
@property (copy) NSString *text, *detail;
@property NSColor *fill, *ink, *detailInk;
@property NSFont *font;
@property NSTextAlignment align;
@property CGFloat indent;     // where the text starts
@property BOOL box, option;   // box: FL's round LED at the left, lit while on; option: FL's green while on
@property BOOL on;
@property id value;           // an option's value
@property (copy) dispatch_block_t action;
@end

@implementation FLMModsPart

- (BOOL)isFlipped {
    return YES;
}

- (BOOL)acceptsFirstMouse:(NSEvent *)event {
    return YES;
}

- (void)mouseDown:(NSEvent *)event {
    dispatch_block_t action = self.action;
    if (action) action();
    else [super mouseDown:event];  // the title bar: the view drags the window
}

- (BOOL)isAccessibilityElement {
    return YES;
}

- (NSAccessibilityRole)accessibilityRole {
    return !self.action ? NSAccessibilityStaticTextRole : self.box ? NSAccessibilityCheckBoxRole : NSAccessibilityButtonRole;
}

- (NSString *)accessibilityLabel {
    return self.text;
}

- (id)accessibilityValue {
    return self.box || self.option ? @(self.on) : self.detail;
}

- (BOOL)accessibilityPerformPress {
    dispatch_block_t action = self.action;
    if (action) action();
    return action != nil;
}

- (void)drawRect:(NSRect)dirty {
    NSRect r = self.bounds;
    NSColor *fill = self.option && self.on ? rgb(0x5D8324) : self.fill;
    if (fill) {
        [fill setFill];
        NSRectFill(r);
    }
    CGFloat x = self.indent ?: 4;
    if (self.box) {
        FLMLedDraw(NSMakeRect(5, round(NSMidY(r) - 6), 12, 12), self.on);  // FL's round LED, as in FL's slot lists
        x = 23;
    }
    NSRect text = NSMakeRect(x, 0, NSWidth(r) - x - 4, NSHeight(r));
    NSColor *ink = self.option && self.on ? rgb(0xE0FF8F) : self.ink;
    if (!self.detail) {
        drawText(self.text, text, self.font, ink, self.align);
        return;
    }
    NSRect top, bottom;
    NSDivideRect(NSInsetRect(text, 0, 2), &top, &bottom, round((NSHeight(r) - 4) / 2), NSMinYEdge);
    drawText(self.text, top, self.font, ink, self.align);
    drawText(self.detail, bottom, font(10.5, NSFontWeightRegular), self.detailInk ?: ink, self.align);
}

@end

// A color well drawn as a flat swatch; a click still opens the color panel.
@interface FLMModsColorWell : NSColorWell
@end

@implementation FLMModsColorWell
- (void)drawRect:(NSRect)dirty {
    [self.color setFill];
    NSRectFill(self.bounds);
}
@end

@implementation FLMModsView {
    NSArray<void (^)(NSDictionary *)> *_updates;  // one per control: shows its row's value
    NSArray<NSView *> *_retired;  // the parts of the last build: a part whose click rebuilt the view still runs
}

+ (NSSize)sizeForMods:(NSArray<NSDictionary *> *)mods pages:(NSArray<NSArray<NSDictionary *> *> *)pages {
    CGFloat height = kTitle + 1 + mods.count * (kModRow + 1) + kFoot;
    for (NSArray<NSDictionary *> *rows in pages) {
        CGFloat page = kTitle + kHead + (rows.count ? 0 : kLine) + kPad;
        for (NSDictionary *row in rows) page += rowHeight(row);
        height = MAX(height, page);
    }
    return NSMakeSize(kWidth, ceil(MAX(height, 260)));
}

- (BOOL)isFlipped {
    return YES;
}

- (void)mouseDown:(NSEvent *)event {
    if ([self convertPoint:event.locationInWindow fromView:nil].y < kTitle) [self.window performWindowDragWithEvent:event];
}

- (void)drawRect:(NSRect)dirty {
    [rgb(0x1B1F21) setFill];  // shows as the lines between the list's rows and beside the page
    NSRectFill(self.bounds);  // not `dirty`: an offscreen render doesn't clip it to the view
    [rgb(0x24292C) setFill];
    NSRectFill(NSMakeRect(kList + 1, kTitle, NSWidth(self.bounds) - kList - 1, NSHeight(self.bounds) - kTitle));
}

- (FLMModsPart *)part:(NSString *)identifier frame:(NSRect)frame text:(NSString *)text {
    FLMModsPart *part = [[FLMModsPart alloc] initWithFrame:frame];
    part.identifier = identifier;
    part.text = text;
    part.font = font(11.5, NSFontWeightRegular);
    part.ink = rgb(0xC3C7C7);
    [self addSubview:part];
    return part;
}

- (FLMModsPart *)dim:(NSString *)identifier frame:(NSRect)frame text:(NSString *)text {
    FLMModsPart *part = [self part:identifier frame:frame text:text];
    part.font = font(10.5, NSFontWeightRegular);
    part.ink = rgb(0x7D868A);
    part.toolTip = text;
    return part;
}

- (void)showMods:(NSArray<NSDictionary *> *)mods selected:(NSString *)selected rows:(NSArray<NSDictionary *> *)rows
          values:(NSDictionary *)values {
    [self.window makeFirstResponder:nil];  // a field being edited saves its text
    _retired = self.subviews;
    for (NSView *view in _retired) {
        if ([view isKindOfClass:NSColorWell.class]) [(NSColorWell *)view deactivate];
        [view removeFromSuperview];
    }
    __weak FLMModsView *weakSelf = self;
    CGFloat w = NSWidth(self.bounds), h = NSHeight(self.bounds);

    FLMModsPart *title = [self part:@"title" frame:NSMakeRect(0, 0, w, kTitle) text:@"Mods"];
    title.font = font(12, NSFontWeightSemibold);
    title.ink = rgb(0xDCE7E3);
    title.fill = rgb(0x2E3234);
    title.indent = 8;
    FLMModsPart *close = [self part:@"close" frame:NSMakeRect(w - kTitle, 0, kTitle, kTitle) text:@"✕"];
    close.align = NSTextAlignmentCenter;
    close.fill = rgb(0x2E3234);
    close.toolTip = @"Close";
    close.action = ^{
        if (weakSelf.onClose) weakSelf.onClose();
    };

    // The list: a row per mod (name and version, its state below), the loader's mods with their switch.
    CGFloat y = kTitle + 1;
    NSDictionary *page = mods.firstObject;
    for (NSDictionary *mod in mods) {
        NSString *mid = mod[@"id"];
        BOOL here = [mid isEqual:selected];
        if (here) page = mod;
        FLMModsPart *row = [self part:[@"mod." stringByAppendingString:mid] frame:NSMakeRect(0, y, kList, kModRow)
                                 text:[NSString stringWithFormat:@"%@ %@", mod[@"name"], mod[@"version"]]];
        row.font = font(12, NSFontWeightSemibold);
        row.ink = here ? rgb(0xDCE7E3) : rgb(0xC3C7C7);
        row.fill = here ? rgb(0x3B4245) : rgb(0x24292C);
        row.indent = kSwitch;
        row.detail = mod[@"state"];
        row.detailInk = stateInk(mod[@"state"]);
        row.toolTip = [mod[@"description"] length] ? mod[@"description"] : nil;
        row.action = ^{
            if (weakSelf.onSelect) weakSelf.onSelect(mid);
        };
        if (mod[@"on"]) {
            FLMModsPart *box = [self part:[@"switch." stringByAppendingString:mid] frame:NSMakeRect(0, y, kSwitch - 2, kModRow) text:nil];
            box.box = YES;
            box.on = [mod[@"on"] boolValue];
            box.toolTip = @"On or off: applies when FL starts again";
            box.action = ^{
                if (weakSelf.onSwitch) weakSelf.onSwitch(mid);
            };
        }
        y += kModRow + 1;
    }
    [self dim:@"foot" frame:NSMakeRect(4, h - kFoot, kList - 8, kFoot) text:@"Switches apply when FL starts again."];

    // The page: name and version, state, description, then the rows.
    CGFloat x = kList + 1 + kPad, right = w - kPad;
    y = kTitle + 10;
    NSFont *big = font(15, NSFontWeightSemibold);
    CGFloat nameWidth = ceil([page[@"name"] sizeWithAttributes:@{NSFontAttributeName: big}].width) + 8;
    FLMModsPart *name = [self part:@"page.title" frame:NSMakeRect(x - 4, y, nameWidth + 4, 22) text:page[@"name"]];
    name.font = big;
    name.ink = rgb(0xDCE7E3);
    [self dim:@"page.version" frame:NSMakeRect(x + nameWidth - 4, y + 3, right - x - nameWidth, 18) text:page[@"version"]].font =
        font(11.5, NSFontWeightRegular);
    y += 24;
    FLMModsPart *state = [self part:@"page.state" frame:NSMakeRect(x - 4, y, right - x + 4, 16) text:page[@"state"]];
    state.ink = stateInk(page[@"state"]);
    state.toolTip = page[@"state"];
    y += 16;
    [self dim:@"page.description" frame:NSMakeRect(x - 4, y, right - x + 4, 16) text:page[@"description"]].font = font(11.5, NSFontWeightRegular);
    y = kTitle + kHead;
    if (!rows.count)
        [self dim:@"page.message" frame:NSMakeRect(x - 4, y, right - x + 4, kLine)
             text:[page[@"running"] boolValue] ? @"This mod has no settings." : @"Its settings show while it runs."];
    NSMutableArray<void (^)(NSDictionary *)> *updates = [NSMutableArray array];
    for (NSDictionary *row in rows) {
        [self row:row x:x y:y right:right updates:updates];
        y += rowHeight(row);
    }
    _updates = updates;
    [self setValues:values];
}

// One row at y: its label, its control at the label column's end, its help line below.
- (void)row:(NSDictionary *)row x:(CGFloat)x y:(CGFloat)y right:(CGFloat)right updates:(NSMutableArray *)updates {
    NSString *key = row[@"key"], *help = row[@"help"];
    id kind = row[@"kind"];
    __weak FLMModsView *weakSelf = self;
    void (^change)(id) = ^(id value) {
        if (weakSelf.onChange) weakSelf.onChange(key, value);
    };
    if ([kind isEqual:@"section"]) {
        [self part:nil frame:NSMakeRect(x - 4, y + 6, right - x + 4, 1) text:nil].fill = rgb(0x1B1F21);
        FLMModsPart *heading = [self part:nil frame:NSMakeRect(x - 4, y + 12, right - x + 4, kLine) text:row[@"label"]];
        heading.font = font(12.5, NSFontWeightSemibold);
        heading.ink = rgb(0xDCE7E3);
        if (help.length) [self dim:nil frame:NSMakeRect(x - 4, y + 12 + kLine, right - x + 4, kHelp) text:help];
        return;
    }
    [self part:[@"label." stringByAppendingString:key] frame:NSMakeRect(x - 4, y, kLabel - 8, kLine) text:row[@"label"]];
    if (help.length) [self dim:[@"help." stringByAppendingString:key] frame:NSMakeRect(x - 4, y + kLine - 2, right - x + 4, kHelp) text:help];
    CGFloat cx = x + kLabel - 4;
    NSRect slot = NSMakeRect(cx, y + 1, right - cx, kLine - 2);

    if ([kind isEqual:@"bool"]) {
        FLMModsPart *box = [self part:key frame:NSMakeRect(cx, y + 1, 64, kLine - 2) text:nil];
        box.box = YES;
        __weak FLMModsPart *weakBox = box;
        box.action = ^{ change([NSNumber numberWithBool:!weakBox.on]); };  // JSON true/false, not 1/0
        [updates addObject:^(NSDictionary *values) {
            box.on = [shown(row, values) boolValue];
            box.text = box.on ? @"On" : @"Off";
            box.needsDisplay = YES;
        }];
    } else if ([kind isEqual:@"button"]) {  // an action: {"title": text, "run": block} as the row's default
        NSDictionary *button = [row[@"default"] isKindOfClass:NSDictionary.class] ? row[@"default"] : @{};
        NSString *title = [button[@"title"] description] ?: @"Run";
        CGFloat bw = ceil([title sizeWithAttributes:@{NSFontAttributeName: font(11.5, NSFontWeightRegular)}].width) + 24;
        FLMModsPart *b = [self part:key frame:NSMakeRect(cx, y + 1, bw, kLine - 2) text:title];
        b.option = YES;
        b.align = NSTextAlignmentCenter;
        b.fill = rgb(0x3A3F42);
        b.ink = rgb(0xDCE7E3);
        void (^run)(void) = button[@"run"];
        b.action = ^{ if (run) run(); };
    } else if ([kind isKindOfClass:NSArray.class]) {  // a choice: its options side by side, the current one green; no
                                                       // popup, so options past the page's right edge are cut off
        NSMutableArray<FLMModsPart *> *options = [NSMutableArray array];
        CGFloat ox = cx;
        for (NSArray *pair in kind) {
            if (![pair isKindOfClass:NSArray.class] || pair.count < 2) continue;
            NSFont *f = font(11.5, NSFontWeightRegular);
            CGFloat ow = ceil([[pair[1] description] sizeWithAttributes:@{NSFontAttributeName: f}].width) + 18;
            FLMModsPart *option = [self part:[NSString stringWithFormat:@"%@=%@", key, pair[0]] frame:NSMakeRect(ox, y + 1, ow, kLine - 2)
                                        text:[pair[1] description]];
            option.option = YES;
            option.value = pair[0];
            option.align = NSTextAlignmentCenter;
            option.fill = rgb(0x3A3F42);
            option.ink = rgb(0x9AA3A6);
            option.action = ^{ change(pair[0]); };
            [options addObject:option];
            ox += ow + 2;
        }
        [updates addObject:^(NSDictionary *values) {
            id value = shown(row, values);
            for (FLMModsPart *option in options) {
                option.on = [option.value isEqual:value];
                option.needsDisplay = YES;
            }
        }];
    } else if ([kind isEqual:@"text"] || [kind isEqual:@"color"]) {
        BOOL text = [kind isEqual:@"text"];
        NSRect frame = NSMakeRect(cx, y + 1, text ? MIN(190, NSWidth(slot)) : 46, kLine - 2);
        [self part:nil frame:frame text:nil].fill = rgb(0x464D51);  // its 1 pt border
        [self part:nil frame:NSInsetRect(frame, 1, 1) text:nil].fill = rgb(0x1B1F21);
        NSControl *control;
        if (text) {
            NSTextField *field = [NSTextField textFieldWithString:@""];
            field.bezeled = NO;
            field.bordered = NO;
            field.drawsBackground = NO;
            field.textColor = rgb(0xDCE7E3);
            field.font = font(11.5, NSFontWeightRegular);
            field.focusRingType = NSFocusRingTypeNone;
            field.cell.sendsActionOnEndEditing = YES;
            field.cell.usesSingleLineMode = YES;
            field.cell.scrollable = YES;
            control = field;
            [updates addObject:^(NSDictionary *values) {
                if (!field.currentEditor) field.stringValue = [NSString stringWithFormat:@"%@", shown(row, values) ?: @""];
            }];
        } else {
            NSColorWell *well = [FLMModsColorWell new];
            well.continuous = NO;  // one change when the color is picked, not one per drag step
            control = well;
            [updates addObject:^(NSDictionary *values) { well.color = colorOf(shown(row, values)); }];
        }
        // A text field sits a little inside its box, which centres its text.
        control.frame = text ? NSMakeRect(NSMinX(frame) + 3, NSMinY(frame) + 2, NSWidth(frame) - 5, NSHeight(frame) - 3)
                             : NSInsetRect(frame, 1, 1);
        control.identifier = key;
        control.target = self;
        control.action = @selector(controlChanged:);
        [self addSubview:control];
    } else {  // a kind this view doesn't know: the value, read only
        FLMModsPart *value = [self dim:key frame:slot text:nil];
        [updates addObject:^(NSDictionary *values) {
            value.text = [NSString stringWithFormat:@"%@", shown(row, values) ?: @""];
            value.needsDisplay = YES;
        }];
    }
}

- (void)controlChanged:(NSControl *)sender {
    if (!self.onChange) return;
    if ([sender isKindOfClass:NSColorWell.class]) self.onChange(sender.identifier, hexOf(((NSColorWell *)sender).color));
    else self.onChange(sender.identifier, [sender.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet]);
}

- (void)setValues:(NSDictionary *)values {
    for (void (^update)(NSDictionary *) in _updates) update(values);
}

@end
