// Shortcut texts and the key monitor that runs commands from them (keys.h).
#import "keys.h"
#import "commands.h"
#import "settings.h"
#import "anchors.h"
#import "dev.h"
#import "hooks.h"

static const NSEventModifierFlags kChecked =
    NSEventModifierFlagControl | NSEventModifierFlagShift | NSEventModifierFlagOption | NSEventModifierFlagCommand;

NSDictionary *FLMShortcutParse(NSString *text) {
    if (![text isKindOfClass:NSString.class]) return nil;  // a hand-edited settings.json may hold anything
    NSString *rest = text.lowercaseString;
    if (![rest hasPrefix:@"ctrl+"]) return nil;
    rest = [rest substringFromIndex:5];
    NSEventModifierFlags mods = NSEventModifierFlagControl;
    if (rest.length > 6 && [rest hasPrefix:@"shift+"]) {
        mods |= NSEventModifierFlagShift;
        rest = [rest substringFromIndex:6];
    }
    // One-character keys only: a named key ("space", "f1") needs a table of names here first.
    return rest.length == 1 ? @{@"mods": @(mods), @"key": rest} : nil;
}

BOOL FLMShortcutMatches(NSString *text, NSEvent *keyDown) {
    NSDictionary *shortcut = FLMShortcutParse(text);
    // charactersIgnoringModifiers keeps Shift: Control+Shift+G arrives as "G".
    return shortcut && keyDown.type == NSEventTypeKeyDown && (keyDown.modifierFlags & kChecked) == [shortcut[@"mods"] unsignedIntegerValue] &&
           [keyDown.charactersIgnoringModifiers.lowercaseString isEqual:shortcut[@"key"]];
}

// FL draws its own text fields (TQuickEdit and the like): AppKit's first responder stays FL's window,
// and the VCL form behind the key window holds the control that has the keyboard.
static NSString *flFocusedControl(NSWindow *w) {
    void *form = FLMViewControl(w.contentView);
    NSInteger off = FLMAnchorField(@"form_active_control");
    void *active = form && off >= 0 ? *(void **)((uint8_t *)form + off) : NULL;
    return FLMControlName(FLMControlView(active));
}

static BOOL flTextFocused(NSWindow *w) {
    NSString *cls = [flFocusedControl(w) componentsSeparatedByString:@":"].firstObject;
    return [@[@"TQuickEdit", @"TEdit", @"TMemo", @"TMaskEdit", @"TComboBox", @"TSpinEdit"] containsObject:cls];
}

// A plug-in's own text field: a view that takes text input (NSTextInputClient) and isn't one of FL's views (those have
// a MacVcl name; FL's own text fields are told by their class above).
static BOOL foreignTextFocused(NSWindow *w) {
    id r = w.firstResponder;
    return [r isKindOfClass:NSView.class] && !FLMControlName(r).length && [r conformsToProtocol:@protocol(NSTextInputClient)];
}

void FLMKeysStart(void) {
    static BOOL started;
    if (started) return;
    started = YES;
    FLMDevRegister(@"focus", ^(NSDictionary *a, FLMReply reply) {  // dev: what has the keyboard
        NSWindow *w = NSApp.keyWindow;
        reply(@{@"window": @(w.windowNumber), @"responder": w.firstResponder ? NSStringFromClass(w.firstResponder.class) : @"",
                @"control": flFocusedControl(w), @"text": @(flTextFocused(w))}, nil);
    });
    // No AppKit before FL's main has made its own NSApplication subclass: the main queue runs after.
    dispatch_async(dispatch_get_main_queue(), ^{
        [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown handler:^NSEvent *(NSEvent *event) {
            NSWindow *window = event.window ?: NSApp.keyWindow;
            if (NSApp.modalWindow || [window.firstResponder isKindOfClass:NSText.class] || foreignTextFocused(window)) return event;
            NSDictionary *shortcuts = FLMSettings.shared.all[@"shortcuts"];
            for (NSString *command in FLMCommandNames()) {
                if (!FLMShortcutMatches(shortcuts[command], event)) continue;
                if (flTextFocused(window)) return event;  // typing in one of FL's own text fields
                if (!event.isARepeat) FLMCommandRun(command, 0);
                return nil;
            }
            return event;
        }];
    });
}
