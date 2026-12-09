// Pure native tests of the mods window's view (platform/ui/mods_view.m) with the real setting rows of the platform
// (build/platform/platform.json) and Sync (mods/sync/mod.json): no FL, no fake FL, no MIDI. Linked against
// build/platform/fruitymods.dylib and run from the repo root, like logic. Renders build/test/mods-window.png: Sync's
// page and a refused mod's page. Prints PASS/FAIL lines; exit status = number of failures.
#import <Cocoa/Cocoa.h>
#import "mods_view.h"
#import "settings.h"
#import "ara.h"

static int failures;

static void check(BOOL ok, NSString *what) {
    printf("%s %s\n", ok ? "PASS" : "FAIL", what.UTF8String);
    if (!ok) failures++;
}

static NSView *part(NSView *root, NSString *identifier) {
    for (NSView *v in root.subviews)
        if ([v.identifier isEqual:identifier]) return v;
    return nil;
}

static NSString *labelOf(NSView *root, NSString *identifier) { return part(root, identifier).accessibilityLabel; }
static id valueOf(NSView *root, NSString *identifier) { return part(root, identifier).accessibilityValue; }

static void press(NSView *root, NSString *identifier) { [part(root, identifier) accessibilityPerformPress]; }

static BOOL isBool(id value, BOOL expected) {
    return value && CFGetTypeID((__bridge CFTypeRef)value) == CFBooleanGetTypeID() && [value boolValue] == expected;
}

static NSArray *mods(void) {
    return @[
        @{@"id": @"platform", @"name": @"Fruity Mods", @"version": @"0.1.0", @"state": @"on", @"running": @YES, @"description": @"The platform's own settings."},
        @{@"id": @"sync", @"name": @"Sync Workflow", @"version": @"0.1.0", @"state": @"on", @"running": @YES, @"description": @"Track N is strip N."},
        @{@"id": @"ara", @"name": @"ARA2 Support", @"version": @"0.1.0", @"state": @"on", @"running": @YES, @"on": @YES,
          @"description": @"A Playlist track's audio clips edited in an ARA plug-in on the track's mixer strip."},
        @{@"id": @"later", @"name": @"Later", @"version": @"0.2.0", @"state": @"needs restart", @"running": @NO, @"on": @YES, @"description": @""},
        @{@"id": @"old", @"name": @"Old mod", @"version": @"0.3.0", @"state": @"refused: made for FL 25.1.0.1000, this is FL 26.2.0.5708",
          @"running": @NO, @"on": @YES, @"description": @"Made for an older FL."},
    ];
}

static NSDictionary *coreValues(void) {
    return @{@"ableton_mode": @YES, @"chain_panel": @YES, @"header_knobs": @NO, @"bus_name_template": @"BUS {n}", @"bus_color": @"#9C3D65",
             @"log_level": @"info", @"shortcuts/create_bus": @"ctrl+g", @"shortcuts/remove_bus": @"ctrl+shift+g",
             @"shortcuts/convert_to_instrument_tracks": @"ctrl+i", @"shortcuts/ableton_mode": @"ctrl+shift+a",
             @"shortcuts/chain_panel": @"ctrl+d", @"shortcuts/sync_mixer": @"ctrl+shift+s", @"shortcuts/settings": @"ctrl+,"};
}

static NSArray *schema(NSString *path) {
    return [NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:path] options:0 error:nil][@"settings"];
}

static FLMModsView *viewOf(NSString *selected, NSDictionary *values) {
    NSMutableArray *pages = [NSMutableArray array];
    for (NSDictionary *mod in mods()) [pages addObject:FLMSettingRows(mod[@"id"])];
    NSSize size = [FLMModsView sizeForMods:mods() pages:pages];
    FLMModsView *view = [[FLMModsView alloc] initWithFrame:NSMakeRect(0, 0, size.width, size.height)];
    [view showMods:mods() selected:selected rows:FLMSettingRows(selected) values:values];
    return view;
}

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        FLMSettingsAddSchema(@"platform", schema(@"build/platform/platform.json"));
        FLMSettingsAddSchema(@"sync", schema(@"mods/sync/mod.json"));
        NSMutableArray<NSString *> *calls = [NSMutableArray array];

        FLMModsView *sync = viewOf(@"sync", coreValues()), *platform = viewOf(@"platform", coreValues());
        for (FLMModsView *view in @[sync, platform]) {
            view.onChange = ^(NSString *key, id value) {
                [calls addObject:[NSString stringWithFormat:@"%@ %@%@", key, value, isBool(value, [value boolValue]) ? @" (bool)" : @""]];
            };
            view.onSelect = ^(NSString *mod) { [calls addObject:[@"select " stringByAppendingString:mod]]; };
            view.onSwitch = ^(NSString *mod) { [calls addObject:[@"switch " stringByAppendingString:mod]]; };
        }
        check([labelOf(sync, @"mod.platform") isEqual:@"Fruity Mods 0.1.0"] && [valueOf(sync, @"mod.platform") isEqual:@"on"] &&
                  !part(sync, @"switch.platform") && [labelOf(sync, @"mod.ara") isEqual:@"ARA2 Support 0.1.0"] && isBool(valueOf(sync, @"switch.ara"), YES) &&
                  NSMinY(part(sync, @"mod.platform").frame) < NSMinY(part(sync, @"mod.ara").frame),
              @"the list: Fruity Mods first without a switch, then ARA2 Support 0.1.0 with its state and its switch on");
        check([valueOf(sync, @"mod.old") hasPrefix:@"refused: made for FL 25.1.0.1000"] && [valueOf(sync, @"mod.later") isEqual:@"needs restart"],
              @"a refused mod's row shows its reason, a switched one \"needs restart\"");
        check([labelOf(sync, @"label.ableton_mode") isEqual:@"Sync mode"] && [labelOf(sync, @"help.ableton_mode") length] &&
                  isBool(valueOf(sync, @"ableton_mode"), YES) && [labelOf(sync, @"ableton_mode") isEqual:@"On"] &&
                  isBool(valueOf(sync, @"header_knobs"), NO) && [labelOf(sync, @"header_knobs") isEqual:@"Off"] && !part(sync, @"log_level=info"),
              @"Sync Workflow's page from its manifest: \"Sync mode\" with its help line, On; Track knobs Off; no log level");
        check(isBool(valueOf(platform, @"log_level=info"), YES) && isBool(valueOf(platform, @"log_level=debug"), NO) && !part(platform, @"ableton_mode"),
              @"the Fruity Mods page from platform.json: the log level's options are info and debug, info selected");
        NSTextField *busName = (NSTextField *)part(sync, @"bus_name_template"), *create = (NSTextField *)part(sync, @"shortcuts/create_bus");
        check([busName.stringValue isEqual:@"BUS {n}"] && [create.stringValue isEqual:@"ctrl+g"] && [part(sync, @"bus_color") isKindOfClass:NSColorWell.class] &&
                  [((NSTextField *)part(platform, @"shortcuts/settings")).stringValue isEqual:@"ctrl+,"],
              @"the bus name and the shortcuts are text fields with their values, the bus color a color well");

        press(sync, @"ableton_mode");
        press(platform, @"log_level=debug");
        create.stringValue = @" ctrl+k ";
        [create sendAction:create.action to:create.target];
        press(sync, @"mod.ara");
        press(sync, @"switch.ara");
        check([calls isEqual:(@[@"ableton_mode 0 (bool)", @"log_level debug", @"shortcuts/create_bus ctrl+k", @"select ara", @"switch ara"])],
              [NSString stringWithFormat:@"clicks report key and value (a bool as false), a field its trimmed text, the list its mod [%@]",
                                         [calls componentsJoinedByString:@", "]]);
        NSView *box = part(sync, @"ableton_mode");
        [sync setValues:@{@"ableton_mode": @NO}];
        [platform setValues:@{@"log_level": @"debug"}];
        check(part(sync, @"ableton_mode") == box && isBool(valueOf(sync, @"ableton_mode"), NO) && [labelOf(sync, @"ableton_mode") isEqual:@"Off"] &&
                  isBool(valueOf(platform, @"log_level=debug"), YES) && isBool(valueOf(platform, @"log_level=info"), NO),
              @"setValues changes the same controls in place");

        FLMModsView *old = viewOf(@"old", @{});
        check([labelOf(old, @"page.state") hasPrefix:@"refused: made for FL 25.1.0.1000"] &&
                  [labelOf(old, @"page.message") isEqual:@"Its settings show while it runs."],
              @"a refused mod's page: the reason, and no settings while it doesn't run");

        // build/test/mods-window.png at 2x: Sync's page and a refused mod's page side by side.
        FLMModsView *shown[] = {viewOf(@"sync", coreValues()), viewOf(@"old", @{})};
        NSSize size = shown[0].frame.size;
        NSBox *sheet = [[NSBox alloc] initWithFrame:NSMakeRect(0, 0, 2 * size.width + 24, size.height + 16)];
        sheet.boxType = NSBoxCustom;
        sheet.borderWidth = 0;
        sheet.fillColor = [NSColor colorWithSRGBRed:0x20 / 255.0 green:0x25 / 255.0 blue:0x27 / 255.0 alpha:1];  // FL's backdrop
        for (int n = 0; n < 2; n++) {
            shown[n].frameOrigin = NSMakePoint(8 + n * (size.width + 8), 8);
            [sheet addSubview:shown[n]];
        }
        NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:2 * NSWidth(sheet.frame)
                                                                         pixelsHigh:2 * NSHeight(sheet.frame) bitsPerSample:8 samplesPerPixel:4
                                                                           hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace
                                                                        bytesPerRow:0 bitsPerPixel:0];
        rep.size = sheet.frame.size;
        [sheet cacheDisplayInRect:sheet.bounds toBitmapImageRep:rep];
        check([[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:@"build/test/mods-window.png" atomically:YES],
              @"the window is rendered to build/test/mods-window.png");
    }
    return failures;
}
