// Radial Tools: Control + middle button (the default trigger) over FL's Playlist or Piano roll opens a ring of that
// editor's tools at the pointer, one wedge per tool, in the colors of FL's toolbar. Moving into a wedge and releasing
// picks the tool; a quick tap leaves the ring open for a click; Esc, the right button or a release in the center
// cancels. Built on fruitymods.h alone: FL's editors and FL's drawing come through the platform's paint capability
// (FM_CAP_PAINT). The user's guide: docs/guide/radial-tools.md.
#import <Cocoa/Cocoa.h>
#import "fruitymods.h"
#import "geometry.h"
#import "palette.h"
#import "rules.h"

static const FMHost *host;
static FMSurface *surfaces[3];  // by FMEditor, made on the first open in that editor

// FL's names of its tools (its toolbar hints); the ring's center has room for a short one.
static const char *const kName[FM_TOOL_COUNT] = {"Draw", "Paint", "Delete", "Interpolate", "Select", "Zoom", "Slice",
                                                 "Playback", "Slip", "Mute", "Paint in drum sequencer mode"};
static const char *const kShort[FM_TOOL_COUNT] = {"Draw", "Paint", "Delete", "Interpolate", "Select", "Zoom", "Slice",
                                                  "Playback", "Slip", "Mute", "Drum paint"};
// Per editor, the setting that hides a tool from its ring (mod.json); a tool without one shows when FL's toolbar does.
static const char *const kShow[3][FM_TOOL_COUNT] = {
    {NULL},
    {"radial.show_draw", "radial.show_paint", "radial.show_delete", NULL, "radial.show_select", "radial.show_zoom",
     "radial.show_slice", "radial.show_playback", "radial.show_slip", "radial.show_mute", NULL},
    {"radial.pr_show_draw", "radial.pr_show_paint", "radial.pr_show_delete", NULL, "radial.pr_show_select", "radial.pr_show_zoom",
     "radial.pr_show_slice", "radial.pr_show_playback", NULL, "radial.pr_show_mute", "radial.pr_show_step"}};
static const char *const kEditorOn[3] = {NULL, "radial.playlist", "radial.piano_roll"};
static const float kMargin = 9;  // points kept around the ring for its shadow (7.5 out from a center 1.5 lower)

static struct {
    FMEditor editor;                 // where the ring is open
    int open, sticky, moved;         // sticky: open after a tap, until a click; moved: threshold() away from the press
    int clickPending;                // a mouse press FL got while open, not yet seen by the ring (see watch)
    double opened;
    float pressX, pressY;            // the press in the surface's pixels
    FMRadialRing ring;               // in the surface's pixels
    FMRect origin;                   // the surface in the form
    int tools[FM_TOOL_COUNT], count, hover;
    id monitor, resign;
} menu;

static double now(void) { return CFAbsoluteTimeGetCurrent(); }

static int settingIs(const char *key, const char *value) {
    char text[32];
    size_t n = host->setting_string(host, key, text, sizeof text);
    return n > 0 && n < sizeof text && !strcmp(text, value);
}

static int clampi(int v, int lo, int hi) { return lo > hi ? (lo + hi) / 2 : v < lo ? lo : v > hi ? hi : v; }

// A choice setting holding a number ("300"), else the fallback.
static double settingNumberText(const char *key, double fallback) {
    char text[16];
    size_t n = host->setting_string(host, key, text, sizeof text);
    double v = n > 0 && n < sizeof text ? atof(text) : 0;
    return v > 0 ? v : fallback;
}
// Seconds: a release this soon, unmoved, is a tap.
static double tapTime(void) { return settingNumberText("radial.tap", 300) / 1000; }
// Points the pointer goes from the press before anything is picked.
static float threshold(void) { return (float)settingNumberText("radial.threshold", 4); }

static void closeMenu(int tool) {
    if (!menu.open) return;
    menu.open = 0;
    host->surface_hide(host, surfaces[menu.editor]);
    if (menu.monitor) [NSEvent removeMonitor:menu.monitor];
    if (menu.resign) [NSNotificationCenter.defaultCenter removeObserver:menu.resign];
    menu.monitor = menu.resign = nil;
    host->hint(host, "");
    if (tool >= 0) host->editor_set_tool(host, menu.editor, tool);
}

static void paint(void *ctx, FMSurface *s, FMCanvas *c) {
    if (!menu.open) return;
    FMRadialRing r = menu.ring;
    FMEditor e = menu.editor;
    float scale = host->editor_scale(host, e), w = fmaxf(1, roundf(scale));
    FMRadialPalette p = FMRadialPaletteMake(host->editor_color(host, e, FM_COLOR_TOOLBAR, 0xff3f484d),
                                            host->editor_color(host, e, FM_COLOR_TOOL_ICON, 0xffc9cfd3),
                                            host->editor_color(host, e, FM_COLOR_BORDER, 0xff1d262b));
    if (host->setting_bool(host, "radial.shadow", 1)) {  // three soft rings below the disc, a little lower
        const float band[4] = {-2, 2, 4.5f, 7.5f};  // from inside the disc: no grid between the outline and the shadow
        const uint32_t alpha[3] = {0x38, 0x20, 0x10};
        for (int i = 0; i < 3; i++)
            host->paint_disc(host, c, r.cx, r.cy + 1.5f * scale, r.outer + band[i] * scale, r.outer + band[i + 1] * scale, alpha[i] << 24);
    }
    host->paint_disc(host, c, r.cx, r.cy, 0, r.outer, p.ground);
    float from, to;
    if (menu.hover >= 0) {
        FMRadialSector(r, menu.hover, &from, &to);
        host->paint_sector(host, c, r.cx, r.cy, r.inner, r.outer, from, to, p.hover);
    }
    for (int i = 0; i < menu.count && menu.count > 1; i++) {  // the dividers, at each wedge's start
        FMRadialSector(r, i, &from, &to);
        host->paint_line(host, c, r.cx + r.inner * sinf(from), r.cy - r.inner * cosf(from), r.cx + r.outer * sinf(from),
                         r.cy - r.outer * cosf(from), w, p.divider);
    }
    host->paint_disc(host, c, r.cx, r.cy, r.inner - w, r.inner, p.divider);
    host->paint_disc(host, c, r.cx, r.cy, r.outer - w, r.outer, p.border);
    for (int i = 0; i < menu.count; i++) {
        float x, y;
        FMRadialSlot(r, i, &x, &y);
        host->paint_tool(host, c, e, menu.tools[i], (int)lroundf(x), (int)lroundf(y));
    }
    if (menu.hover >= 0 && host->setting_bool(host, "radial.show_name", 1)) {
        // One line of FL's menu font is about 16 points, its letters about 9 high; a long name with a space takes two
        // lines. Each line is as wide as the center circle is where its letters end, less 2 points each side.
        char one[32], two[32];
        int lines = FMRadialNameLines(kShort[menu.tools[menu.hover]], 9, one, two, sizeof one);
        float line = 16 * scale, top = r.cy - lines * line / 2;
        for (int i = 0; i < lines; i++) {
            float mid = top + (i + 0.5f) * line, dy = fabsf(mid - r.cy) + 4.5f * scale;
            float half = sqrtf(fmaxf(0, (r.inner - w) * (r.inner - w) - dy * dy)) - 2 * scale;
            FMRect box = {(int)(r.cx - half), (int)(mid - line / 2), (int)(r.cx + half), (int)(mid + line / 2)};
            host->paint_text(host, c, i ? two : one, box, p.text);
        }
    }
}

static void setHover(int hover) {
    if (hover == menu.hover) return;
    menu.hover = hover;
    host->hint(host, hover >= 0 ? kName[menu.tools[hover]] : "Cancel");  // FL's full name in FL's hint bar
    host->surface_invalidate(host, surfaces[menu.editor]);
}

static int mouse(void *ctx, const FMMouse *m) {
    if (!menu.open) return 0;
    if (m->kind == FM_MOUSE_LEAVE) {  // after a tap: the pointer left the ring's square
        if (menu.sticky) setHover(-1);
        return 1;
    }
    int hit = FMRadialHit(menu.ring, m->x, m->y), on = hypotf(m->x - menu.ring.cx, m->y - menu.ring.cy) <= menu.ring.outer;
    // Nothing counts until the pointer left the press: a ring moved inward at an edge has a wedge under it. While held
    // the direction picks at any distance; after a tap only a wedge of the ring itself.
    menu.moved |= FMRadialMoved(menu.pressX, menu.pressY, m->x, m->y, host->editor_scale(host, menu.editor), threshold());
    int target = !menu.moved || (menu.sticky && !on) ? -1 : hit;
    if (m->kind == FM_MOUSE_DOWN) {
        // Any press resolves the ring, on the press (FL may end the capture at the release): the wedge under it, or
        // nothing (the right button, the center, off the ring after a tap).
        menu.clickPending = 0;
        closeMenu(m->button == FM_BUTTON_RIGHT || target < 0 ? -1 : menu.tools[target]);
        return 1;
    }
    setHover(target);
    if (m->kind == FM_MOUSE_UP && !menu.sticky && m->button == FM_BUTTON_MIDDLE) {
        if (target >= 0) closeMenu(menu.tools[target]);
        else if (!menu.moved && now() - menu.opened < tapTime()) {  // a tap: open for a click, FL's capture let go
            menu.sticky = 1;
            host->surface_show(host, surfaces[menu.editor], menu.origin, 0);
            host->hint(host, "Click a tool; the center or Esc cancels");
        } else
            closeMenu(-1);
    }
    return 1;
}

// Keys and presses anywhere in FL while the ring is open: Esc cancels and goes no further (FL's Esc would hide the
// editor); another key cancels and goes on to FL; a press the ring doesn't get (a click elsewhere) closes it.
static void watch(void) {
    if (!NSApp) return;
    NSEventMask mask = NSEventMaskKeyDown | NSEventMaskLeftMouseDown | NSEventMaskRightMouseDown | NSEventMaskOtherMouseDown;
    menu.monitor = [NSEvent addLocalMonitorForEventsMatchingMask:mask handler:^NSEvent *(NSEvent *e) {
        if (e.type == NSEventTypeKeyDown) {
            FMRadialKeyAction action = FMRadialKeyDown(e.keyCode, e.isARepeat);
            if (action != FMRadialKeyPass) closeMenu(-1);
            return action == FMRadialKeyCloseSwallow ? nil : e;
        }
        menu.clickPending = 1;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (menu.clickPending) closeMenu(-1);
        });
        return e;
    }];
    menu.resign = [NSNotificationCenter.defaultCenter addObserverForName:NSApplicationDidResignActiveNotification object:nil
                                                                    queue:nil usingBlock:^(NSNotification *n) { closeMenu(-1); }];
}

static int editorOn(FMEditor editor) { return editor > 0 && editor < 3 && host->setting_bool(host, kEditorOn[editor], 1); }

// Opens the ring of `editor` centered at (x, y) in its form's pixels, moved inward to lie inside its grid. 0: it can't
// (the editor isn't there or every tool of its ring is off).
static int openAt(FMEditor editor, int x, int y, int sticky) {
    if (menu.open) closeMenu(-1);
    if (!host->has(host, FM_CAP_PAINT)) return 0;
    if (!surfaces[editor]) surfaces[editor] = host->surface_new(host, editor, paint, mouse, NULL);
    int all[FM_TOOL_COUNT], n = surfaces[editor] ? host->editor_tools(host, editor, all, FM_TOOL_COUNT) : 0;
    menu.count = 0;
    for (int i = 0; i < n && i < FM_TOOL_COUNT; i++)
        if (all[i] >= 0 && all[i] < FM_TOOL_COUNT && (!kShow[editor][all[i]] || host->setting_bool(host, kShow[editor][all[i]], 1)))
            menu.tools[menu.count++] = all[i];
    if (!menu.count) return 0;
    float scale = host->editor_scale(host, editor);
    int size = settingIs("radial.size", "small") ? 0 : settingIs("radial.size", "large") ? 2 : 1;
    menu.ring = FMRadialRingMake(0, 0, menu.count, size, scale);
    int half = (int)ceilf(menu.ring.outer + kMargin * scale);
    FMRect g = host->editor_grid(host, editor);
    if (g.right <= g.left) return 0;  // the editor is hidden
    int cx = clampi(x, g.left + half, g.right - half), cy = clampi(y, g.top + half, g.bottom - half);
    menu.ring.cx = menu.ring.cy = half;
    menu.pressX = half + x - cx, menu.pressY = half + y - cy;
    menu.editor = editor;
    // moved is set at once when the command opened the ring (sticky, no press): the pointer may be anywhere.
    menu.open = 1, menu.sticky = sticky, menu.moved = sticky, menu.clickPending = 0, menu.hover = -1, menu.opened = now();
    menu.origin = (FMRect){cx - half, cy - half, cx + half, cy + half};
    // Held: with FL's mouse capture. Open for a click: without it, so a press elsewhere reaches FL (watch closes the
    // ring then).
    host->surface_show(host, surfaces[editor], menu.origin, !sticky);
    watch();
    host->hint(host, sticky ? "Click a tool; the center or Esc cancels" : "Move to a tool and let go; the center or Esc cancels");
    return 1;
}

static int isTrigger(const FMMouse *m) {
    int keys = settingIs("radial.trigger", "command+middle") ? FM_KEY_COMMAND
             : settingIs("radial.trigger", "shift+middle") ? FM_KEY_SHIFT : FM_KEY_CONTROL;
    return m->kind == FM_MOUSE_DOWN && m->button == FM_BUTTON_MIDDLE &&
           (m->keys & (FM_KEY_SHIFT | FM_KEY_OPTION | FM_KEY_COMMAND | FM_KEY_CONTROL)) == keys;
}

// ctx: the editor whose grid got the press. A trigger press opens a fresh ring (an open one closes first); any other
// press in the editor whose ring is open (its capture is free after a tap) is the ring's click.
static int press(void *ctx, const FMMouse *m) {
    FMEditor editor = (FMEditor)(intptr_t)ctx;
    if (isTrigger(m) && editorOn(editor) && openAt(editor, m->x, m->y, 0)) return 1;
    if (menu.open && menu.editor == editor) {
        FMMouse local = *m;
        local.x -= menu.origin.left, local.y -= menu.origin.top;
        return mouse(ctx, &local);
    }
    return 0;
}

// The ring in the middle of the editor FL's keys go to (the Playlist or a Piano roll), else the Playlist's.
static void openCommand(void *ctx, int track) {
    host->log(host, FM_LOG_INFO, "open");
    int paint = host->has(host, FM_CAP_PAINT), active = paint ? host->editor_active(host) : 0, none = 1;
    FMEditor order[2] = {active == FM_EDITOR_PIANO_ROLL ? FM_EDITOR_PIANO_ROLL : FM_EDITOR_PLAYLIST, FM_EDITOR_PLAYLIST};
    for (int i = 0; i < 2 && paint; i++) {
        FMRect g = editorOn(order[i]) ? host->editor_grid(host, order[i]) : (FMRect){0, 0, 0, 0};
        if (g.right <= g.left) continue;
        none = 0;
        if (openAt(order[i], (g.left + g.right) / 2, (g.top + g.bottom) / 2, 1)) return;
    }
    host->bubble(host, !paint ? "Radial Tools: FL's editors aren't available"
                       : none ? "Radial Tools: open the Playlist or the Piano roll first"
                              : "Radial Tools: every tool is turned off");
}

int fm_mod_main(const FMHost *h) {
    host = h;
    if (!FM_HAS(h, editor_active)) return 1;  // a platform without the ring's paint entries or the Piano roll
    host->command(host, "open", "Open the tool picker in the Playlist or the Piano roll", openCommand, NULL);
    host->menu_item(host, "Open tool picker", "open", NULL, NULL);
    host->editor_on_press(host, FM_EDITOR_PLAYLIST, press, (void *)(intptr_t)FM_EDITOR_PLAYLIST);
    host->editor_on_press(host, FM_EDITOR_PIANO_ROLL, press, (void *)(intptr_t)FM_EDITOR_PIANO_ROLL);
    return 0;
}
