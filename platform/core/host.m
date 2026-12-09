// Each mod's FMHost (host.h): the public SDK's calls mapped onto the platform's services, with the checks the SDK
// promises (the mod's own setting keys, the raw and paint capabilities, FL's engine and anchors in place).
#import "host.h"
#import "anchors.h"
#import "clip_render.h"
#import "commands.h"
#import "fl_editor.h"
#import "fl_paint.h"
#import "fl_native.h"
#import "fl_theme.h"
#import "fl_undo.h"
#import "fl_vector.h"
#import "hooks.h"
#import "inline_hook.h"
#import "loader.h"
#import "log.h"
#import "menu.h"
#import "paths.h"
#import "project.h"
#import "settings.h"
#import "track_menu.h"

#ifndef FLM_VERSION
#define FLM_VERSION "0.0.0"
#endif

static NSMutableDictionary<NSString *, NSArray<NSString *> *> *gCapabilities;  // mod id -> its manifest's

static NSString *idOf(const FMHost *host) { return @(host->mod_id); }
static NSString *str(const char *s) { return s ? @(s) : @""; }

// "<id>.<name>"; a name that already names one of this mod's commands in full stays as it is.
static NSString *commandOf(const FMHost *host, const char *name) {
    NSString *n = str(name), *prefix = [idOf(host) stringByAppendingString:@"."];
    return [n hasPrefix:prefix] ? n : [prefix stringByAppendingString:n];
}

static BOOL ownKey(const FMHost *host, const char *key) {
    if ([str(key) hasPrefix:[idOf(host) stringByAppendingString:@"."]]) return YES;
    FLMLog(@"[%s] setting %@ refused: its keys start with \"%s.\"", host->mod_id, str(key), host->mod_id);
    return NO;
}

static int has(const FMHost *host, const char *capability) {
    NSString *c = str(capability);
    // Every capability uses FL's internals: known to work only once FL's engine and the anchors are in (paint: its
    // own).
    if (![gCapabilities[idOf(host)] containsObject:c] || !FLMHooksReady() || FLMAnchorsProblem()) return 0;
    return [c isEqual:@FM_CAP_PAINT] ? FLMEditorReady() : 1;
}

static void logLine(const FMHost *host, FMLogLevel level, const char *text) {
    // %@ with the text as UTF-8: %s would read a mod's bytes in the system's encoding.
    if (level == FM_LOG_DEBUG) FLMLogDebug(@"[%s] %@", host->mod_id, str(text));
    else FLMLog(@"[%s] %@", host->mod_id, str(text));
}

static int settingBool(const FMHost *host, const char *key, int fallback) {
    id v = ownKey(host, key) ? FLMSettings.shared.all[str(key)] : nil;
    return [v isKindOfClass:NSNumber.class] ? [v boolValue] : fallback;
}

static double settingNumber(const FMHost *host, const char *key, double fallback) {
    id v = ownKey(host, key) ? FLMSettings.shared.all[str(key)] : nil;
    return [v isKindOfClass:NSNumber.class] ? [v doubleValue] : fallback;
}

static size_t settingString(const FMHost *host, const char *key, char *buffer, size_t capacity) {
    id v = ownKey(host, key) ? FLMSettings.shared.all[str(key)] : nil;
    if (![v isKindOfClass:NSString.class]) return 0;
    const char *utf8 = [v UTF8String];
    size_t length = strlen(utf8);
    if (buffer && length + 1 <= capacity) memcpy(buffer, utf8, length + 1);
    return length;
}

static int settingSet(const FMHost *host, const char *key, const char *json) {
    if (!ownKey(host, key) || !json) return 0;
    id value = [NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:json length:strlen(json)]
                                               options:NSJSONReadingFragmentsAllowed error:nil];
    if (!value) {
        FLMLog(@"[%s] setting %@ refused: %@ isn't JSON", host->mod_id, str(key), str(json));
        return 0;
    }
    [FLMSettings.shared setSetting:value forKey:str(key)];
    return 1;
}

static int command(const FMHost *host, const char *name, const char *hint, FMTrackCallback run, void *ctx) {
    if (!name || !*name || !run) return 0;
    FLMCommandRegister(commandOf(host, name), str(hint), ^(int track) { run(ctx, track); });
    return 1;
}

static NSString *sectionOf(const FMHost *host) {
    for (NSDictionary *info in FLMModInfos())
        if ([info[@"id"] isEqual:idOf(host)]) return info[@"name"];
    return idOf(host);
}

static int menuItem(const FMHost *host, const char *title, const char *cmd, FMTrackPredicate checked, void *ctx) {
    if (!title) return 0;
    NSString *path = [NSString stringWithFormat:@"%@/%@", sectionOf(host), str(title)];
    FLMMenuAddCommand(path, cmd ? commandOf(host, cmd) : @"", checked ? ^BOOL { return checked(ctx, 0) != 0; } : nil);
    return 1;
}

static int trackMenuItem(const FMHost *host, const char *caption, const char *cmd, FMTrackPredicate visible, void *ctx) {
    if (!caption || !cmd) return 0;
    NSString *full = commandOf(host, cmd);
    void (^run)(int) = ^(int track) { FLMCommandRun(full, track); };
    if (visible) FLMTrackMenuAddVisible(full, str(caption), ^BOOL(int track) { return visible(ctx, track) != 0; }, run);
    else FLMTrackMenuAdd(full, str(caption), nil, run);
    return 1;
}

static void observe(NSString *name, void (^block)(NSNotification *)) {
    [NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:nil usingBlock:block];
}

static int on(const FMHost *host, FMEvent event, FMEventCallback callback, void *ctx) {
    if (!callback) return 0;
    void (^plain)(void) = ^{ callback(ctx, event, NULL); };
    if (event == FM_EVENT_PROJECT_OPENED) {
        // FL's history reset tells a project was opened: the undo service watches it, whether or not another mod asked
        // for undo.
        FLMHooksOnEngineLoaded(^{ FLMUndoStart(); });
        observe(FLMProjectOpened, ^(NSNotification *n) {
            NSString *path = n.userInfo[@"path"];
            callback(ctx, event, path.length ? path.UTF8String : NULL);
        });
    } else if (event == FM_EVENT_SETTING_CHANGED)
        observe(FLMSettingsChanged, ^(NSNotification *n) { callback(ctx, event, [n.object description].UTF8String); });
    else if (event == FM_EVENT_THEME_CHANGED)
        observe(FLMThemeChanged, ^(NSNotification *n) { plain(); });
    else if (event == FM_EVENT_MIXER_CHANGED) {
        observe(FLMMixerDirty, ^(NSNotification *n) { plain(); });
        observe(FLMControlsDirty, ^(NSNotification *n) { plain(); });
    } else if (event == FM_EVENT_HISTORY_ENTRY)
        FLMUndoOnEntry(plain);
    else if (event == FM_EVENT_HISTORY_TRAVEL)
        FLMUndoOnTravel(plain);
    else if (event == FM_EVENT_CLIPS_EDITED)
        FLMClipRenderOnEdit(plain);
    else {
        FLMLog(@"[%s] event %d refused: unknown", host->mod_id, (int)event);
        return 0;
    }
    return 1;
}

static void onEngineLoaded(const FMHost *host, FMCallback callback, void *ctx) {
    if (callback) FLMHooksOnEngineLoaded(^{ callback(ctx); });
}

static void hint(const FMHost *host, const char *text) { FLMHint(str(text)); }
static void bubble(const FMHost *host, const char *text) { FLMBubble(str(text)); }
static int undoBegin(const FMHost *host, const char *name) { return FLMUndoBegin(str(name), 0); }
static void undoEnd(const FMHost *host) { FLMUndoEnd(); }

// Raw tier: "<id>.<name>" first (a mod's own anchors file), then the name as it is.
static NSString *anchorName(const FMHost *host, const char *name) {
    NSString *own = [NSString stringWithFormat:@"%s.%@", host->mod_id, str(name)];
    return FLMAnchor(own) || FLMAnchorField(own) >= 0 ? own : str(name);
}

static BOOL raw(const FMHost *host) {
    if ([gCapabilities[idOf(host)] containsObject:@FM_CAP_RAW]) return YES;
    FLMLog(@"[%s] FL's internals refused: the manifest doesn't list the capability raw", host->mod_id);
    return NO;
}

static void *anchor(const FMHost *host, const char *name) { return raw(host) ? FLMAnchor(anchorName(host, name)) : NULL; }
static long anchorField(const FMHost *host, const char *name) { return raw(host) ? FLMAnchorField(anchorName(host, name)) : -1; }
static void *resolveMethod(const FMHost *host, const char *cls, const char *method) {
    return raw(host) ? FLMResolve(str(method), cls ? @(cls) : nil) : NULL;
}
static int hookMethod(const FMHost *host, const char *cls, const char *method, void *replacement, void **original) {
    return raw(host) && FLMHookMethod(str(method), cls ? @(cls) : nil, replacement, original);
}
static int hookAnchor(const FMHost *host, const char *name, void *replacement, void **original) {
    return raw(host) && FLMInlineHookAnchor(anchorName(host, name), replacement, original);
}

// The paint tier: thin wrappers over fl_editor.h, refused (0, -1, NULL, an empty rect, the fallback) without the
// capability paint in the manifest or on an FL whose paint anchors are missing.
static BOOL paint(const FMHost *host) { return [gCapabilities[idOf(host)] containsObject:@FM_CAP_PAINT] && FLMEditorReady(); }

static int editorTool(const FMHost *host, FMEditor editor) { return paint(host) ? FLMEditorTool(editor) : -1; }
static int editorSetTool(const FMHost *host, FMEditor editor, int tool) { return paint(host) && FLMEditorSetTool(editor, tool); }
static int editorTools(const FMHost *host, FMEditor editor, int *tools, int capacity) {
    return paint(host) ? FLMEditorTools(editor, tools, capacity) : 0;
}
static int editorOnPress(const FMHost *host, FMEditor editor, FMMouseCallback press, void *ctx) {
    return [gCapabilities[idOf(host)] containsObject:@FM_CAP_PAINT] && FLMEditorOnPress(editor, idOf(host), press, ctx);
}
static float editorScale(const FMHost *host, FMEditor editor) { return paint(host) ? FLMEditorScale(editor) : 1; }
static FMRect editorGrid(const FMHost *host, FMEditor editor) { return paint(host) ? FLMEditorGrid(editor) : (FMRect){0, 0, 0, 0}; }
static FMSurface *surfaceNew(const FMHost *host, FMEditor editor, FMPaintCallback draw, FMMouseCallback mouse, void *ctx) {
    return paint(host) ? FLMSurfaceNew(editor, draw, mouse, ctx) : NULL;
}
static void surfaceShow(const FMHost *host, FMSurface *s, FMRect bounds, int capture) {
    if (s && paint(host)) FLMSurfaceShow(s, bounds, capture);
}
static void surfaceHide(const FMHost *host, FMSurface *s) {
    if (s && paint(host)) FLMSurfaceHide(s);
}
static void surfaceInvalidate(const FMHost *host, FMSurface *s) {
    if (s && paint(host)) FLMSurfaceInvalidate(s);
}
static void paintDisc(const FMHost *host, FMCanvas *c, float cx, float cy, float inner, float radius, uint32_t argb) {
    if (c && paint(host)) FLMPaintDisc(c, cx, cy, inner, radius, argb);
}
static void paintTool(const FMHost *host, FMCanvas *c, FMEditor editor, int tool, int cx, int cy) {
    if (c && paint(host)) FLMPaintTool(c, editor, tool, cx, cy);
}
static uint32_t themeColor(const FMHost *host, const char *key, uint32_t fallback) {
    return paint(host) ? FLMThemeColorFor(key, fallback) : fallback;
}
static uint32_t editorColor(const FMHost *host, FMEditor editor, FMEditorColor which, uint32_t fallback) {
    return paint(host) ? FLMEditorColor(editor, which, fallback) : fallback;
}
static void paintSector(const FMHost *host, FMCanvas *c, float cx, float cy, float inner, float outer, float from, float to,
                        uint32_t argb) {
    if (c && paint(host)) FLMVectorSector(c, cx, cy, inner, outer, from, to, argb);
}
static void paintLine(const FMHost *host, FMCanvas *c, float x0, float y0, float x1, float y1, float width, uint32_t argb) {
    if (c && paint(host)) FLMVectorLine(c, x0, y0, x1, y1, width, argb);
}
static int editorActive(const FMHost *host) { return paint(host) ? FLMEditorActive() : 0; }
// FL's menu font, else its track-name font; one line centred on the box both ways, an ellipsis where it doesn't fit,
// clipped.
static void paintText(const FMHost *host, FMCanvas *c, const char *text, FMRect b, uint32_t argb) {
    void *font = c && text && paint(host) ? FLMPaintMenuFont() ?: FLMPaintFont() : NULL;
    if (font) FLMPaintTextMiddle(c, font, @(text) ?: @"", (FLMPaintRect){b.left, b.top, b.right, b.bottom}, FLMTextCenter | FLMTextEllipsis | FLMTextClip, argb);
}

const FMHost *FLMHostMake(NSString *modId, NSString *modDir, NSString *flBuild, NSArray<NSString *> *capabilities) {
    if (!gCapabilities) gCapabilities = [NSMutableDictionary dictionary];
    gCapabilities[modId] = [capabilities copy];
    FMHost *host = calloc(1, sizeof(FMHost));
    host->size = sizeof(FMHost);
    host->abi_major = FM_ABI_MAJOR;
    host->abi_minor = FM_ABI_MINOR;
    host->mod_id = strdup(modId.UTF8String);
    host->mod_dir = strdup(modDir.fileSystemRepresentation);
    host->data_dir = strdup(FLMModDataDir(modId).fileSystemRepresentation);
    host->fl_build = strdup(flBuild.UTF8String);
    host->platform_version = strdup(FLM_VERSION);
    host->has = has;
    host->log = logLine;
    host->setting_bool = settingBool;
    host->setting_number = settingNumber;
    host->setting_string = settingString;
    host->setting_set = settingSet;
    host->command = command;
    host->menu_item = menuItem;
    host->track_menu_item = trackMenuItem;
    host->on = on;
    host->on_engine_loaded = onEngineLoaded;
    host->hint = hint;
    host->bubble = bubble;
    host->undo_begin = undoBegin;
    host->undo_end = undoEnd;
    host->anchor = anchor;
    host->anchor_field = anchorField;
    host->resolve_method = resolveMethod;
    host->hook_method = hookMethod;
    host->hook_anchor = hookAnchor;
    host->editor_tool = editorTool;
    host->editor_set_tool = editorSetTool;
    host->editor_tools = editorTools;
    host->editor_on_press = editorOnPress;
    host->editor_scale = editorScale;
    host->editor_grid = editorGrid;
    host->surface_new = surfaceNew;
    host->surface_show = surfaceShow;
    host->surface_hide = surfaceHide;
    host->surface_invalidate = surfaceInvalidate;
    host->paint_disc = paintDisc;
    host->paint_tool = paintTool;
    host->theme_color = themeColor;
    host->editor_color = editorColor;
    host->paint_sector = paintSector;
    host->paint_line = paintLine;
    host->paint_text = paintText;
    host->editor_active = editorActive;
    return host;
}
