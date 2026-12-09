// The Splice mod's dev commands, registered only with FLMODS_DEV=1, for checks that drive a running FL. Each replies
// with a JSON object.
#import <objc/message.h>
#import "splice.h"
#import "au_host.h"
#import "browser_tab.h"
#import "dev.h"
#import "fl_audio.h"
#import "fl_theme.h"
#import "hooks.h"
#import "host_panel.h"
#import "settings.h"
#import "tab_logo.h"

// The plug-in's web view, if its view has one.
static NSView *webView(NSView *view) {
    Class web = NSClassFromString(@"WKWebView");
    if (!view || !web) return nil;
    if ([view isKindOfClass:web]) return view;
    for (NSView *sub in view.subviews) {
        NSView *found = webView(sub);
        if (found) return found;
    }
    return nil;
}

// How many different colors a grid of 32 x 32 points of the image has (1: blank).
static NSUInteger colors(NSBitmapImageRep *rep) {
    NSMutableSet *seen = [NSMutableSet set];
    for (int y = 0; y < 32; y++)
        for (int x = 0; x < 32; x++) {
            NSColor *c = [rep colorAtX:x * rep.pixelsWide / 32 y:y * rep.pixelsHigh / 32];
            if (c) [seen addObject:@[@(lround(c.redComponent * 255)), @(lround(c.greenComponent * 255)), @(lround(c.blueComponent * 255))]];
        }
    return seen.count;
}

// What a file drag out of Splice's view hands its destination (file URLs, the Finder's names and Splice's own type),
// for the drop check: the system drag needs a real mouse.
@interface FLMSPLDragInfo : NSObject <NSDraggingInfo>
@property (strong) NSPasteboard *pasteboard;
@property NSPoint location;
@property (weak) NSWindow *window;
@property (weak) id source;
@end
@implementation FLMSPLDragInfo
@synthesize draggingFormation, animatesToDestination, numberOfValidItemsForDrop;
- (NSWindow *)draggingDestinationWindow { return self.window; }
- (NSDragOperation)draggingSourceOperationMask { return NSDragOperationCopy; }
- (NSPoint)draggingLocation { return self.location; }
- (NSPoint)draggedImageLocation { return self.location; }
- (NSImage *)draggedImage { return nil; }
- (NSPasteboard *)draggingPasteboard { return self.pasteboard; }
- (id)draggingSource { return self.source; }
- (NSInteger)draggingSequenceNumber { return 1; }
- (void)slideDraggedImageTo:(NSPoint)screenPoint {}
- (NSArray<NSString *> *)namesOfPromisedFilesDroppedAtDestination:(NSURL *)dropDestination { return nil; }
- (void)enumerateDraggingItemsWithOptions:(NSDraggingItemEnumerationOptions)options forView:(NSView *)view classes:(NSArray<Class> *)classes
                            searchOptions:(NSDictionary *)search usingBlock:(void (^)(NSDraggingItem *, NSInteger, BOOL *))block {}
- (NSSpringLoadingHighlight)springLoadingHighlight { return NSSpringLoadingHighlightNone; }
- (void)resetSpringLoading {}
@end

void FLMSPLDevStart(void) {
    // {path, x, y}: drops the file on FL's view at that point of FL's main window (points, top left) through the view's
    // own NSDraggingDestination methods, with the container as the source: {view, entered, updated, prepared,
    // performed}.
    FLMDevRegister(@"splice_drop", ^(NSDictionary *a, FLMReply reply) {
        NSView *main = FLMControlView(FLMFormInstance(@"TFruityLoopsMainForm"));
        NSWindow *window = main.window;
        NSString *path = a[@"path"];
        if (!window || ![NSFileManager.defaultManager fileExistsAtPath:path ?: @""]) return reply(nil, @"no window or no file");
        NSPoint p = NSMakePoint([a[@"x"] doubleValue], NSHeight(window.contentView.bounds) - [a[@"y"] doubleValue]);
        NSView *target = [window.contentView.superview hitTest:p];
        while (target && ![target respondsToSelector:@selector(performDragOperation:)]) target = target.superview;
        if (!target) return reply(nil, @"no drop destination there");
        NSPasteboardItem *item = [NSPasteboardItem new];
        [item setString:[NSURL fileURLWithPath:path].absoluteString forType:NSPasteboardTypeFileURL];
        [item setData:[NSMutableData dataWithLength:4] forType:@"com.splice.asset-data"];
        NSPasteboard *pb = [NSPasteboard pasteboardWithUniqueName];
        [pb clearContents];
        [pb writeObjects:@[item]];
        [pb addTypes:@[@"NSFilenamesPboardType"] owner:nil];
        [pb setPropertyList:@[path] forType:@"NSFilenamesPboardType"];
        FLMSPLDragInfo *info = [FLMSPLDragInfo new];
        info.pasteboard = pb;
        info.location = p;
        info.window = window;
        info.source = FLMSPLPanel().container;
        id<NSDraggingDestination> d = (id<NSDraggingDestination>)target;
        NSDragOperation entered = [d draggingEntered:info];
        NSDragOperation updated = [d respondsToSelector:@selector(draggingUpdated:)] ? [d draggingUpdated:info] : entered;
        BOOL prepared = ![d respondsToSelector:@selector(prepareForDragOperation:)] || [d prepareForDragOperation:info];
        BOOL performed = prepared && [d performDragOperation:info];
        if ([d respondsToSelector:@selector(concludeDragOperation:)]) [d concludeDragOperation:info];
        [pb releaseGlobally];
        reply(@{@"view": FLMControlName(target), @"class": NSStringFromClass(target.class), @"entered": @(entered),
                @"updated": @(updated), @"prepared": @(prepared), @"performed": @(performed)}, nil);
    });
    // The tabs (name, type), the current one and the mod's, whether it is shown, the hooks, the content rect, the
    // Browser's width, splice_main's state, and the keys of the settings page.
    FLMDevRegister(@"splice_info", ^(NSDictionary *a, FLMReply reply) {
        NSMutableDictionary *info = [FLMSPLTabInfo() mutableCopy];
        [info addEntriesFromDictionary:FLMSPLMainState()];
        info[@"settings_rows"] = [FLMSettingRows(@"splice") valueForKey:@"key"];
        NSView *page = webView(FLMSPLHost().view);
        info[@"page"] = @[@(NSWidth(page.frame)), @(NSHeight(page.frame))];  // the plug-in's web view, points
        reply(info, nil);
    });
    // {index}: FL's SelectTab to any tab, as a click does.
    FLMDevRegister(@"splice_select", ^(NSDictionary *a, FLMReply reply) {
        reply(@{@"ok": @(FLMSPLTabSelectIndex([a[@"index"] intValue]))}, nil);
    });
    // {glyph}: the tab's icon.
    FLMDevRegister(@"splice_icon", ^(NSDictionary *a, FLMReply reply) {
        FLMSPLTabSetIcon([a[@"glyph"] intValue]);
        reply(@{@"ok": @YES}, nil);
    });
    // {x, y} in the Browser form's points (top left): the view AppKit's hit test gives, FL's name for it, and whether
    // it is inside the mod's container.
    FLMDevRegister(@"splice_hit", ^(NSDictionary *a, FLMReply reply) {
        NSView *form = FLMControlView(FLMSPLBrowserForm());
        if (!form) return reply(nil, @"no Browser form");
        NSPoint p = NSMakePoint([a[@"x"] doubleValue], [a[@"y"] doubleValue]);
        if (!form.isFlipped) p.y = form.bounds.size.height - p.y;
        NSView *hit = [form.window.contentView.superview hitTest:[form convertPoint:p toView:nil]];
        NSView *container = FLMSPLPanel().container;
        reply(@{@"class": hit ? NSStringFromClass(hit.class) : @"", @"name": FLMControlName(hit),
                @"inside": @(container && [hit isDescendantOf:container])}, nil);
    });
    // The previews in FL's mixer: the hook's counters (fl_audio), the transport the plug-in sees, the unit's rate.
    FLMDevRegister(@"splice_audio", ^(NSDictionary *a, FLMReply reply) {
        reply(@{@"audio": FLMSPLAudioStats(), @"transport": FLMSPLTransportNow(), @"unit_rate": @(FLMSPLHost().sampleRate)}, nil);
    });
    // {on}: one note (middle C) on or off to the hosted unit (Apple's DLS synth in the audio check, never Splice's
    // sound).
    FLMDevRegister(@"splice_note", ^(NSDictionary *a, FLMReply reply) {
        AudioUnit unit = FLMSPLHost().unit;
        if (!unit) return reply(nil, @"no unit");
        reply(@{@"status": @(MusicDeviceMIDIEvent(unit, [a[@"on"] boolValue] ? 0x90 : 0x80, 60, 100, 0))}, nil);
    });
    // {minutes}: the dev clock for "Unload when hidden for".
    FLMDevRegister(@"splice_hidden", ^(NSDictionary *a, FLMReply reply) {
        FLMSPLDevSetHidden([a[@"minutes"] doubleValue]);
        reply(@{@"state": FLMSPLMainState()[@"state"]}, nil);
    });
    // {rgb}: FL's theming of a color of its default look (FLMThemeSurface), for matching FL's own surfaces.
    FLMDevRegister(@"splice_theme", ^(NSDictionary *a, FLMReply reply) {
        reply(@{@"rgb": @(FLMThemeSurface([a[@"rgb"] unsignedIntValue]))}, nil);
    });
    // {} or {path}: the mark's state; with path, that file in place of the plug-in's ("" for the plug-in's again).
    FLMDevRegister(@"splice_logo", ^(NSDictionary *a, FLMReply reply) {
        if ([a[@"path"] isKindOfClass:NSString.class]) FLMSPLTabLogoSetPath([a[@"path"] length] ? a[@"path"] : nil);
        reply(FLMSPLTabLogoInfo(), nil);
    });
    // {path}: the plug-in's web view's own snapshot (WebKit's takeSnapshotWithConfiguration:, its pixels without screen
    // capture; nothing is sent to the page) as a PNG, and how many colors it has.
    FLMDevRegister(@"splice_snapshot", ^(NSDictionary *a, FLMReply reply) {
        NSView *web = webView(FLMSPLHost().view);
        SEL take = NSSelectorFromString(@"takeSnapshotWithConfiguration:completionHandler:");
        if (![web respondsToSelector:take]) return reply(nil, @"no web view");
        void (^done)(NSImage *, NSError *) = ^(NSImage *image, NSError *error) {
            NSBitmapImageRep *rep = image ? [NSBitmapImageRep imageRepWithData:image.TIFFRepresentation] : nil;
            if (!rep) return reply(nil, error.localizedDescription ?: @"no image");
            [[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:a[@"path"] atomically:YES];
            reply(@{@"w": @(rep.pixelsWide), @"h": @(rep.pixelsHigh), @"colors": @(colors(rep))}, nil);
        };
        ((void (*)(id, SEL, id, id))objc_msgSend)(web, take, nil, done);
    });
}
