// The Mods menu with its version line, and the platform's hint, alert and bubble (menu.h).
#import <Cocoa/Cocoa.h>
#import "log.h"
#import "menu.h"
#import "hooks.h"
#import "commands.h"
#import "fl_native.h"
#import "keys.h"
#import "settings.h"

// Fires items and keeps the command items' shortcuts and check marks in step with the settings.
@interface FLMMenuTarget : NSObject <NSMenuDelegate>
@end

static NSMutableDictionary<NSString *, BOOL (^)(void)> *gChecked;  // an item's identifier (a command, a path) -> its check mark

#import <dlfcn.h>
#ifndef FLM_COMMIT
#define FLM_COMMIT "dev"
#endif

// Whether the dylib on disk was replaced after FL loaded this one: an install waits for a restart.
// The first call, at FL's start, takes the loaded file's date.
static BOOL installedIsNewer(void) {
    static NSString *path;
    static NSDate *loaded;
    if (!path) {
        Dl_info info;
        path = dladdr((void *)installedIsNewer, &info) && info.dli_fname ? @(info.dli_fname) : @"";
        loaded = [[NSFileManager.defaultManager attributesOfItemAtPath:path error:nil] fileModificationDate];
    }
    NSDate *now = [[NSFileManager.defaultManager attributesOfItemAtPath:path error:nil] fileModificationDate];
    return loaded && now && [now compare:loaded] == NSOrderedDescending;
}

// The Mods menu's last line: the build FL runs, or that a newer one waits for a restart.
static void versionItem(NSMenu *menu) {
    const NSInteger tag = 0x464C4D;
    NSMenuItem *item = [menu itemWithTag:tag];
    if (!item) {
        [menu addItem:NSMenuItem.separatorItem];
        item = [menu addItemWithTitle:@"" action:nil keyEquivalent:@""];
        item.tag = tag;
        item.enabled = NO;
    }
    item.title = installedIsNewer() ? @"New version installed: restart FL"
                                    : [NSString stringWithFormat:@"Fruity Mods %s (%s)", FLM_VERSION, FLM_COMMIT];
}

@implementation FLMMenuTarget
- (void)fire:(NSMenuItem *)item {
    ((void (^)(void))item.representedObject)();
}

- (void)menuNeedsUpdate:(NSMenu *)menu {
    if ([menu.title isEqual:@"Mods"]) versionItem(menu);
    NSDictionary *shortcuts = FLMSettings.shared.all[@"shortcuts"];
    for (NSMenuItem *item in menu.itemArray) {
        NSString *command = item.identifier;
        if (!command.length) continue;
        NSDictionary *key = FLMShortcutParse(shortcuts[command]);
        item.keyEquivalent = key[@"key"] ?: @"";
        item.keyEquivalentModifierMask = [key[@"mods"] unsignedIntegerValue];
        BOOL (^checked)(void) = gChecked[command];
        item.state = checked && checked() ? NSControlStateValueOn : NSControlStateValueOff;
    }
}

- (void)menu:(NSMenu *)menu willHighlightItem:(NSMenuItem *)item {
    NSString *hint = item.identifier.length ? FLMCommandHint(item.identifier) : @"";
    if (hint.length) FLMHint(hint);
}
@end

// Shortcuts shown in the Mods menu are display only: the key monitor (keys.m) runs them, and a key it
// passes on (a text view has focus, a modal window is up) must reach FL, not fire an item. A delegate
// answering NO to menuHasKeyEquivalent:forEvent:target:action: doesn't stop it on macOS 27.
@interface FLMModsMenu : NSMenu
@end

@implementation FLMModsMenu
- (BOOL)performKeyEquivalent:(NSEvent *)event {
    return NO;
}
@end

static NSMenuItem *modsItem;  // "Mods" in the menu bar; its submenu holds the items
static FLMMenuTarget *target;

// FL sets up (and may replace) its main menu after the platform loads: check every 2 s.
static void attach(void) {
    if (FLMQuitting()) return;
    NSMenu *bar = NSApp.mainMenu;
    if (bar && modsItem.menu != bar) {
        [modsItem.menu removeItem:modsItem];
        [bar addItem:modsItem];
        installedIsNewer();  // takes the loaded file's date
        FLMLog(@"Mods menu added");
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ attach(); });
}

static NSMenu *modsMenu(void) {
    if (!modsItem) {
        target = [FLMMenuTarget new];
        gChecked = [NSMutableDictionary dictionary];
        modsItem = [[NSMenuItem alloc] initWithTitle:@"Mods" action:nil keyEquivalent:@""];
        modsItem.submenu = [[FLMModsMenu alloc] initWithTitle:@"Mods"];
        modsItem.submenu.delegate = target;
        [NSNotificationCenter.defaultCenter addObserverForName:FLMSettingsChanged object:nil queue:nil
                                                    usingBlock:^(NSNotification *n) { [target menuNeedsUpdate:modsItem.submenu]; }];
        attach();
    }
    return modsItem.submenu;
}

// The Mods menu's layout: one section per mod in order of first use (a disabled header with its name, then its items),
// then the platform's items, then the version line. Laid out again whenever an item is added. Main thread.
static NSMutableArray<NSString *> *gSections;
static NSMutableDictionary<NSString *, NSMutableArray<NSMenuItem *> *> *gSectionItems;
static NSMutableArray<NSMenuItem *> *gPlatformItems;

static void layout(NSMenu *menu) {
    [menu removeAllItems];
    for (NSString *section in gSections) {
        [menu addItemWithTitle:section action:nil keyEquivalent:@""].enabled = NO;
        for (NSMenuItem *item in gSectionItems[section]) [menu addItem:item];
    }
    if (gPlatformItems.count && gSections.count) [menu addItem:NSMenuItem.separatorItem];
    for (NSMenuItem *item in gPlatformItems) [menu addItem:item];
    [target menuNeedsUpdate:menu];  // the version line, shortcuts and check marks
}

// `path` is "Section/Title" (a mod's item; Title "-": a separator in the section) or "Title" (the platform's).
static void addItem(NSString *path, NSMenuItem *item) {
    NSMenu *menu = modsMenu();
    if (!gSections) {
        gSections = [NSMutableArray array];
        gSectionItems = [NSMutableDictionary dictionary];
        gPlatformItems = [NSMutableArray array];
    }
    NSRange slash = [path rangeOfString:@"/"];
    NSString *section = slash.location == NSNotFound ? nil : [path substringToIndex:slash.location];
    NSString *title = section ? [path substringFromIndex:NSMaxRange(slash)] : path;
    if ([title isEqual:@"-"]) item = NSMenuItem.separatorItem;
    else item.title = title;
    if (section && !gSectionItems[section]) {
        [gSections addObject:section];
        gSectionItems[section] = [NSMutableArray array];
    }
    [section ? gSectionItems[section] : gPlatformItems addObject:item];
    layout(menu);
}

static NSMenuItem *actionItem(NSString *key, void (^action)(void)) {
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:@"" action:@selector(fire:) keyEquivalent:key];
    item.target = target;
    item.representedObject = [action copy];
    return item;
}

void FLMMenuAdd(NSString *title, NSString *key, void (^action)(void)) {
    // No AppKit before FL's main has made its own NSApplication subclass: the main queue runs after.
    dispatch_async(dispatch_get_main_queue(), ^{ addItem(title, actionItem(key, action)); });
}

void FLMMenuAddCommand(NSString *title, NSString *command, BOOL (^checked)(void)) {
    dispatch_async(dispatch_get_main_queue(), ^{
        modsMenu();
        NSMenuItem *item = actionItem(@"", ^{ FLMCommandRun(command, 0); });
        item.identifier = command;
        if (checked) gChecked[command] = [checked copy];
        addItem(title, item);
    });
}

void FLMHint(NSString *text) {
    if (!FLMNativeHint(text)) FLMLog(@"hint not shown (FL's hint bar unavailable): %@", text);
}

void FLMBubble(NSString *text) {
    FLMLog(@"bubble: %@", text);
    dispatch_async(dispatch_get_main_queue(), ^{
        static NSPanel *panel;
        static NSTextField *label;
        static NSUInteger shown;
        if (!panel) {
            panel = [[NSPanel alloc] initWithContentRect:NSMakeRect(0, 0, 10, 10)
                                               styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
                                                 backing:NSBackingStoreBuffered defer:YES];
            panel.backgroundColor = [NSColor colorWithCalibratedRed:0.17 green:0.19 blue:0.21 alpha:0.97];
            panel.hasShadow = YES;
            panel.ignoresMouseEvents = YES;
            panel.releasedWhenClosed = NO;
            label = [NSTextField labelWithString:@""];
            label.textColor = [NSColor colorWithCalibratedWhite:0.92 alpha:1];
            label.font = [NSFont systemFontOfSize:12];
            [panel.contentView addSubview:label];
        }
        label.stringValue = text;
        [label sizeToFit];
        NSSize size = NSMakeSize(label.frame.size.width + 20, label.frame.size.height + 12);
        label.frameOrigin = NSMakePoint(10, 6);
        NSPoint mouse = NSEvent.mouseLocation;
        NSRect area = (NSApp.mainWindow.screen ?: NSScreen.mainScreen).visibleFrame;
        NSPoint at = NSMakePoint(MIN(mouse.x + 14, NSMaxX(area) - size.width), MAX(mouse.y - size.height - 14, NSMinY(area)));
        [panel setFrame:NSMakeRect(at.x, at.y, size.width, size.height) display:YES];
        NSWindow *parent = NSApp.mainWindow ?: NSApp.keyWindow;
        if (parent && panel.parentWindow != parent) {
            [panel.parentWindow removeChildWindow:panel];
            [parent addChildWindow:panel ordered:NSWindowAbove];
        }
        [panel orderFront:nil];
        NSUInteger mine = ++shown;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 4 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            if (shown != mine) return;
            [panel.parentWindow removeChildWindow:panel];
            [panel orderOut:nil];
        });
    });
}

void FLMAlert(NSString *text) {
    FLMLog(@"alert: %@", text);
    const char *dev = getenv("FLMODS_DEV");
    if (dev && strcmp(dev, "1") == 0) return;  // dev runs: never block FL with a modal alert
    // A run-loop block, not a main-queue one: the modal loop then still lets the bridge's replies
    // and timeouts (main queue) through.
    CFRunLoopPerformBlock(CFRunLoopGetMain(), kCFRunLoopCommonModes, ^{
        NSAlert *alert = [NSAlert new];
        alert.messageText = @"Fruity Mods";
        alert.informativeText = text;
        [alert runModal];
    });
    CFRunLoopWakeUp(CFRunLoopGetMain());
}
