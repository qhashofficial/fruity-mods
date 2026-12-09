// The mods window (Mods > Settings…): FLMModsView fed from the settings, the registered rows and the loader.
#import "fl_theme.h"
#import <Cocoa/Cocoa.h>
#import "loader.h"
#import "mods_view.h"
#import "settings.h"

#ifndef FLM_VERSION
#define FLM_VERSION ""
#endif

// Borderless, as FL's own windows (the view draws the title bar), yet it takes the keyboard for its text fields.
@interface FLMModsWindow : NSWindow
@end

@implementation FLMModsWindow
- (BOOL)canBecomeKeyWindow {
    return YES;
}
@end

// "name/entry": an entry of the dictionary setting `name` (shortcuts/create_bus); else the setting itself.
static id valueFor(NSDictionary *all, NSString *key) {
    NSArray<NSString *> *path = [key componentsSeparatedByString:@"/"];
    id value = all[path[0]];
    if (path.count == 1) return value;
    return [value isKindOfClass:NSDictionary.class] ? value[path[1]] : nil;
}

// A mod's state from the loader's status (nil: registered without the loader, so always on) and whether mods.disabled
// leaves it on at the next start.
static NSString *stateOf(NSDictionary *status, BOOL wanted) {
    if (!status) return @"on";
    NSString *state = status[@"state"];
    if ([state isEqual:@"loaded"]) return wanted ? @"on" : @"needs restart";
    if (!wanted) return @"off";
    if ([state isEqual:@"off"]) return @"needs restart";  // turned off at FL's start, on again since
    return [NSString stringWithFormat:@"%@: %@", state, status[@"reason"]];  // refused or failed, with the reason
}

@interface FLMSettingsController : NSObject <NSWindowDelegate>
@property (readonly) NSWindow *window;
@property (copy) NSString *selected;
@end

@implementation FLMSettingsController {
    FLMModsView *_view;
}

- (instancetype)init {
    if (!(self = [super init])) return nil;
    _selected = @"platform";
    _view = [FLMModsView new];
    __weak FLMSettingsController *weakSelf = self;
    _view.onSelect = ^(NSString *mod) {
        // A running mod without settings has no page (the list keeps its switch); a refused one shows why.
        NSDictionary *entry = [[weakSelf mods] filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"id == %@", mod]].firstObject;
        if (![mod isEqual:@"platform"] && [entry[@"running"] boolValue] && !FLMSettingRows(mod).count) return;
        weakSelf.selected = mod;
        [weakSelf refresh];
    };
    _view.onSwitch = ^(NSString *mod) { [weakSelf flip:mod]; };
    _view.onChange = ^(NSString *key, id value) { [weakSelf set:value forKey:key]; };
    _view.onClose = ^{ [weakSelf.window close]; };
    _window = [[FLMModsWindow alloc] initWithContentRect:NSMakeRect(0, 0, 600, 400) styleMask:NSWindowStyleMaskBorderless
                                                 backing:NSBackingStoreBuffered defer:NO];
    _window.title = @"Mods";  // not drawn: for the Window menu and the tests
    _window.hasShadow = YES;
    _window.releasedWhenClosed = NO;
    _window.autorecalculatesKeyViewLoop = YES;
    _window.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];  // the color panel, a field's caret
    _window.delegate = self;
    _window.contentView = _view;
    // A change from anywhere (the window, the Mods menu, a shortcut) shows at once.
    [NSNotificationCenter.defaultCenter addObserverForName:FLMSettingsChanged object:nil queue:nil usingBlock:^(NSNotification *n) {
        if (!weakSelf.window.visible) return;
        if ([n.object isEqual:@"mods.disabled"]) [weakSelf refresh];
        else [weakSelf showValues];
    }];
    [NSNotificationCenter.defaultCenter addObserverForName:FLMThemeChanged object:nil queue:nil usingBlock:^(NSNotification *n) {
        for (NSView *part in weakSelf.window.contentView.subviews) part.needsDisplay = YES;  // its LEDs in FL's theme colors
    }];
    return self;
}

// The platform first, then the loader's mods (in its order), then mods registered without it.
- (NSArray<NSDictionary *> *)mods {
    NSArray *disabled = FLMSettings.shared.all[@"mods.disabled"];
    if (![disabled isKindOfClass:NSArray.class]) disabled = @[];
    NSMutableArray<NSString *> *ids = [[FLMModsStatus() valueForKey:@"id"] mutableCopy];
    NSMutableDictionary<NSString *, NSDictionary *> *status = [NSMutableDictionary dictionary], *infos = [NSMutableDictionary dictionary];
    for (NSDictionary *s in FLMModsStatus()) status[s[@"id"]] = s;
    for (NSDictionary *info in FLMModInfos()) {
        infos[info[@"id"]] = info;
        if (![ids containsObject:info[@"id"]]) [ids addObject:info[@"id"]];
    }
    NSMutableArray *mods = [NSMutableArray arrayWithObject:@{@"id": @"platform", @"name": @"Fruity Mods", @"version": @FLM_VERSION, @"state": @"on",
                                                             @"running": @YES, @"description": @"The platform's own settings."}];
    for (NSString *mid in ids) {
        NSDictionary *s = status[mid], *info = infos[mid];
        BOOL wanted = ![disabled containsObject:mid];
        NSMutableDictionary *mod = [@{@"id": mid, @"name": info[@"name"] ?: mid, @"version": info[@"version"] ?: @"",
                                      @"description": info[@"description"] ?: @"", @"state": stateOf(s, wanted),
                                      @"running": @(!s || [s[@"state"] isEqual:@"loaded"])} mutableCopy];
        if (s) mod[@"on"] = @(wanted);  // only the loader's mods can be switched
        [mods addObject:mod];
    }
    return mods;
}

- (NSDictionary *)values {
    NSDictionary *all = FLMSettings.shared.all;
    NSMutableDictionary *values = [NSMutableDictionary dictionary];
    for (NSDictionary *row in FLMSettingRows(_selected)) values[row[@"key"]] = valueFor(all, row[@"key"]);
    return values;
}

- (void)refresh {
    NSArray<NSDictionary *> *mods = [self mods];
    if (![[mods valueForKey:@"id"] containsObject:_selected]) _selected = @"platform";
    NSMutableArray *pages = [NSMutableArray array];
    for (NSDictionary *mod in mods) [pages addObject:FLMSettingRows(mod[@"id"])];
    NSSize size = [FLMModsView sizeForMods:mods pages:pages];
    NSRect frame = _window.frame;
    [_window setFrame:NSMakeRect(NSMinX(frame), NSMaxY(frame) - size.height, size.width, size.height) display:NO];  // top left stays
    [_view showMods:mods selected:_selected rows:FLMSettingRows(_selected) values:[self values]];
}

- (void)showValues {
    [_view setValues:[self values]];
}

- (void)set:(id)value forKey:(NSString *)key {
    NSArray<NSString *> *path = [key componentsSeparatedByString:@"/"];
    if (path.count == 1) return [FLMSettings.shared setSetting:value forKey:key];
    if ([valueFor(FLMSettings.shared.all, key) isEqual:value]) return;
    // That entry alone, in the file's dictionary as it is now: the other entries keep their defaults (a later default
    // reaches them) and an entry the app wrote a moment ago stays, as the app's set("shortcuts/…") does.
    [FLMSettings.shared updateSetting:path[0] with:^id(id now) {
        NSMutableDictionary *entries = [now isKindOfClass:NSDictionary.class] ? [now mutableCopy] : [NSMutableDictionary dictionary];
        entries[path[1]] = value;
        return entries;
    }];
}

// The loader reads mods.disabled when FL starts: the list says "needs restart" until then.
- (void)flip:(NSString *)mod {
    [FLMSettings.shared updateSetting:@"mods.disabled" with:^id(id now) {
        NSMutableArray *disabled = [now isKindOfClass:NSArray.class] ? [now mutableCopy] : [NSMutableArray array];
        if ([disabled containsObject:mod]) [disabled removeObject:mod];
        else [disabled addObject:mod];
        return disabled;
    }];
}

- (void)windowWillClose:(NSNotification *)note {
    [_window makeFirstResponder:nil];  // a field being edited saves its text
    for (NSView *view in _view.subviews)
        if ([view isKindOfClass:NSColorWell.class]) [(NSColorWell *)view deactivate];
}

@end

void FLMSettingsWindowShow(void) {
    static FLMSettingsController *controller;
    BOOL first = !controller;
    if (first) controller = [FLMSettingsController new];
    [controller refresh];
    if (first) [controller.window center];
    [controller.window makeKeyAndOrderFront:nil];
}
