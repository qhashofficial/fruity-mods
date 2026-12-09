// FL's editors for the SDK's paint capability (fl_editor.h): forms, tools, grids, presses claimed before FL, surfaces
// and colors.
#import "fl_editor.h"
#import <Cocoa/Cocoa.h>
#import "anchors.h"
#import "fl_paint.h"
#import "fl_theme.h"
#import "fl_vector.h"
#import "fpc.h"
#import "hooks.h"
#import "log.h"

// What only the editors need (platform/anchors/<build>.json); boxes, the disc and FL's paint of a control are
// fl_paint's.
enum { SET_TOOL, THEME_COLOR, GRID_DOWN, FORM, PIANO_ROLL, FORMS, ACTIVE, NFN };
static NSString *const kFn[NFN] = {@"editor_set_tool", @"theme_color_for_key", @"playlist_grid_mouse_down", @"playlist_form",
                                   @"piano_roll_form", @"event_forms", @"event_form_active"};
static void *fn[NFN];
enum { F_TOOL, F_BUTTONS, F_GRID, F_LEFT, F_TOP, F_WIDTH, F_HEIGHT, F_PARENT, F_DOWN, V_VISIBLE, F_COLOR, F_FONT, F_FONT_COLOR,
       F_MODE, F_ITEMS, F_COUNT, NFIELD };
static NSString *const kField[NFIELD] = {@"form_tool", @"form_tool_buttons", @"form_main_panel", @"control_left", @"control_top",
    @"control_width", @"control_height", @"control_parent", @"control_on_mouse_down", @"control_vmt_visible", @"control_color",
    @"button_font", @"font_color", @"form_mode", @"event_forms_items", @"event_forms_count"};
static long field[NFIELD];

BOOL FLMEditorReady(void) {
    static int state;  // 0 not tried, 1 ready, -1 missing
    if (state || !FLMHooksReady()) return state > 0;
    NSString *missing = FLMPaintReady() ? FLMVectorReady() ? nil : @"FL's vector renderer" : @"FL's canvas";
    for (int i = 0; i < NFN; i++)
        if (!(fn[i] = FLMAnchor(kFn[i]))) missing = kFn[i];
    for (int i = 0; i < NFIELD; i++)
        if ((field[i] = FLMAnchorField(kField[i])) < 0) missing = kField[i];
    state = missing ? -1 : 1;
    FLMLog(@"editors: %@", missing ? [NSString stringWithFormat:@"%@ unavailable: the capability paint is off", missing] : @"FL's tools and drawing found");
    return state > 0;
}

#define AT(p, f) ((uint8_t *)(p) + field[f])
#define PTR(p, f) (*(void **)AT(p, f))
#define I32(p, f) (*(int32_t *)AT(p, f))
static void *vslot(void *object, int f) { return *(void **)(*(uint8_t **)object + field[f]); }

// ---- the editors: the Playlist and FL's Piano roll, both TEventEditForms (mode 2 and 1) ----

static void *gPianoRoll;  // the Piano roll form of the last press in a Piano roll grid (FL may keep more than one)

// A form FL still keeps in its list of event-edit forms, in mode 1: a Piano roll (its pointer is never used after FL
// freed the form, since FL takes freed forms out of the list).
static BOOL isPianoRoll(void *f) {
    void *list = f ? *(void **)fn[FORMS] : NULL;
    void **items = list ? PTR(list, F_ITEMS) : NULL;
    for (int i = 0, n = items ? I32(list, F_COUNT) : 0; i < n && i < 256; i++)
        if (items[i] == f) return I32(f, F_MODE) == 1;
    return NO;
}

static void *form(FMEditor editor) {
    if (!FLMEditorReady()) return NULL;
    if (editor == FM_EDITOR_PLAYLIST) return *(void **)fn[FORM];
    if (editor != FM_EDITOR_PIANO_ROLL) return NULL;
    if (isPianoRoll(gPianoRoll)) return gPianoRoll;
    void *f = *(void **)fn[PIANO_ROLL];  // FL's Piano roll with a channel; NULL before it was first shown
    return isPianoRoll(f) ? f : NULL;
}

static FMEditor editorOf(void *f) {
    if (!f || !FLMEditorReady()) return 0;
    return f == *(void **)fn[FORM] ? FM_EDITOR_PLAYLIST : isPianoRoll(f) ? FM_EDITOR_PIANO_ROLL : 0;
}

static void *grid(void *f) { return f ? PTR(f, F_GRID) : NULL; }  // every editor's main grid (form_main_panel)
static void *toolButton(void *f, int tool) { return f && tool >= 0 && tool < FM_TOOL_COUNT ? ((void **)AT(f, F_BUTTONS))[tool] : NULL; }

int FLMEditorActive(void) { return FLMEditorReady() ? editorOf(*(void **)fn[ACTIVE]) : 0; }

// FL's key bits of a mouse event (Shift, Option, Command, double click) and the Control key, which FL doesn't pass on.
static int keysOf(uint64_t shift) {
    int keys = (int)(shift & (FM_KEY_SHIFT | FM_KEY_OPTION | FM_KEY_COMMAND | FM_KEY_DOUBLE));
    return NSApp.currentEvent.modifierFlags & NSEventModifierFlagControl ? keys | FM_KEY_CONTROL : keys;
}

// A control's rectangle in the form's pixels: its Left and Top summed up its parents (FL keeps them per parent).
static FMRect rectInForm(void *control, void *f) {
    int x = 0, y = 0, depth = 0;
    for (void *p = control; p != f; p = PTR(p, F_PARENT)) {
        if (!p || ++depth > 8) return (FMRect){0, 0, 0, 0};
        x += I32(p, F_LEFT), y += I32(p, F_TOP);
    }
    return (FMRect){x, y, x + I32(control, F_WIDTH), y + I32(control, F_HEIGHT)};
}

int FLMEditorTool(FMEditor editor) {
    void *f = form(editor);
    return f ? I32(f, F_TOOL) : -1;
}

BOOL FLMEditorSetTool(FMEditor editor, int tool) {
    void *f = form(editor);
    if (!toolButton(f, tool)) return NO;
    ((void (*)(void *, long))fn[SET_TOOL])(f, tool);
    return YES;
}

int FLMEditorTools(FMEditor editor, int *tools, int capacity) {
    void *f = form(editor);
    int shown[FM_TOOL_COUNT], left[FM_TOOL_COUNT], n = 0;
    for (int t = 0; t < FM_TOOL_COUNT; t++) {
        void *b = toolButton(f, t);
        if (!b || !(((int (*)(void *))vslot(b, V_VISIBLE))(b) & 0xff)) continue;
        int x = rectInForm(b, f).left, i = n++;
        for (; i > 0 && left[i - 1] > x; i--) shown[i] = shown[i - 1], left[i] = left[i - 1];  // in the toolbar's order
        shown[i] = t, left[i] = x;
    }
    for (int i = 0; i < n && i < capacity && tools; i++) tools[i] = shown[i];
    return n;
}

// The grid's interface scale (FLMPaintScale reads its canvas, NULL-safe: 0 before FL first painted it).
float FLMEditorScale(FMEditor editor) {
    float s = (float)FLMPaintScale(grid(form(editor)));
    return s > 0.5f && s < 8 ? s : 1;
}

// Empty while the editor's form is hidden: FL only hides the Playlist when it is closed (TEventEditForm.FormClose).
FMRect FLMEditorGrid(FMEditor editor) {
    void *f = form(editor), *g = grid(f);
    BOOL shown = f && (((int (*)(void *))vslot(f, V_VISIBLE))(f) & 0xff);
    return g && shown ? rectInForm(g, f) : (FMRect){0, 0, 0, 0};
}

// ---- presses in the grids: FL's OnMouseDown code pointer of each editor's grid object, swapped ----

typedef void (*MouseFn)(void *data, void *sender, uint64_t button, uint64_t keys, uint64_t x, uint64_t y);
static NSMutableArray<NSArray *> *gClaims;  // @[owner, editor, callback, ctx] in claim order

// FL's handler gets the form as its data in both editors.
static void gridDown(void *data, void *sender, uint64_t button, uint64_t keys, uint64_t x, uint64_t y) {
    FMEditor editor = editorOf(data);
    if (editor && sender == grid(data)) {
        if (editor == FM_EDITOR_PIANO_ROLL) gPianoRoll = data;  // the Piano roll the user works in
        FMRect g = rectInForm(sender, data);
        FMMouse m = {sizeof m, FM_MOUSE_DOWN, (int)(button & 0xff), keysOf(keys), g.left + (int32_t)x, g.top + (int32_t)y};
        for (NSArray *claim in [gClaims copy])
            if ([claim[1] intValue] == (int)editor && ((FMMouseCallback)[claim[2] pointerValue])([claim[3] pointerValue], &m)) return;
    }
    ((MouseFn)fn[GRID_DOWN])(data, sender, button, keys, x, y);
}

static void claimOn(void *f, NSString *what) {
    static NSMutableSet *warned;
    void *g = grid(f);
    if (!g) return;
    void **code = (void **)AT(g, F_DOWN);
    if (*code == (void *)gridDown) return;
    if (*code != fn[GRID_DOWN]) {
        if (![warned containsObject:what]) FLMLog(@"editors: the %@ grid's press handler isn't FL's own: presses are left alone", what);
        (warned = warned ?: [NSMutableSet set]), [warned addObject:what];
        return;
    }
    *code = (void *)gridDown;
    FLMLogDebug(@"editors: %@ presses claimed", what);
}

// A check every 250 ms that each claimed editor's grid handler is ours, so forms FL creates later (the Piano roll on
// first show, a second Piano roll) are covered; a hook on TEventEditForm.FormCreate would do it without polling.
static void claimGrids(void) {
    BOOL playlist = NO, pianoRoll = NO;
    for (NSArray *claim in gClaims) playlist |= [claim[1] intValue] == FM_EDITOR_PLAYLIST, pianoRoll |= [claim[1] intValue] == FM_EDITOR_PIANO_ROLL;
    if (playlist) claimOn(form(FM_EDITOR_PLAYLIST), @"Playlist");
    void *list = pianoRoll && FLMEditorReady() ? *(void **)fn[FORMS] : NULL;
    void **items = list ? PTR(list, F_ITEMS) : NULL;
    for (int i = 0, n = items ? I32(list, F_COUNT) : 0; i < n && i < 256; i++)
        if (items[i] && I32(items[i], F_MODE) == 1) claimOn(items[i], @"Piano roll");
}

BOOL FLMEditorOnPress(FMEditor editor, NSString *owner, FMMouseCallback press, void *ctx) {
    if ((editor != FM_EDITOR_PLAYLIST && editor != FM_EDITOR_PIANO_ROLL) || !press) return NO;
    for (NSArray *claim in gClaims)
        if ([claim[0] isEqual:owner] && [claim[1] intValue] == (int)editor) return NO;
    if (!gClaims) {
        gClaims = [NSMutableArray array];
        static dispatch_source_t timer;
        timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
        dispatch_source_set_timer(timer, DISPATCH_TIME_NOW, NSEC_PER_SEC / 4, NSEC_PER_SEC / 16);
        dispatch_source_set_event_handler(timer, ^{  // stops when FL quits: its forms go
            if (FLMQuitting()) dispatch_source_cancel(timer);
            else claimGrids();
        });
        dispatch_resume(timer);
    }
    [gClaims addObject:@[owner, @(editor), [NSValue valueWithPointer:(const void *)press], [NSValue valueWithPointer:ctx]]];
    return YES;
}

// ---- surfaces: fl_paint's FL paint boxes on the editor's form ----

enum { kBoxes = 4 };
struct FMSurface {
    FMEditor editor;
    __unsafe_unretained FLMPaintBox *boxes[kBoxes];  // one per form it was shown on; fl_paint keeps every box it made
    __unsafe_unretained FLMPaintBox *shown;          // the box shown now, nil when hidden
    int next;                                        // the slot a fifth form takes
    FMPaintCallback paint;
    FMMouseCallback mouse;
    void *ctx;
    BOOL captured;
};

static void boxMouse(FMSurface *s, FLMPaintMouse kind, int button, uint32_t shift, int x, int y) {
    FMMouseKind k = kind == FLMMouseDown ? FM_MOUSE_DOWN : kind == FLMMouseMove ? FM_MOUSE_MOVE : kind == FLMMouseUp ? FM_MOUSE_UP
                  : kind == FLMMouseLeave ? FM_MOUSE_LEAVE : 0;
    FMMouse m = {sizeof m, k, k == FM_MOUSE_MOVE || k == FM_MOUSE_LEAVE ? -1 : button & 0xff, keysOf(shift), x, y};
    if (k && s->mouse) s->mouse(s->ctx, &m);
}

// The surface's box on form f: the one made for it before, else a new one (FL frees each box with its form).
static FLMPaintBox *boxOn(FMSurface *s, void *f) {
    int slot = -1;
    for (int i = 0; i < kBoxes; i++) {
        if (s->boxes[i].control && s->boxes[i].form == f) return s->boxes[i];
        if (slot < 0 && !s->boxes[i].control) slot = i;
    }
    // A fifth form in turn takes the oldest slot; that box stays hidden on its form until FL frees it.
    if (slot < 0) slot = s->next++ % kBoxes;
    FLMPaintBox *box = FLMPaintBoxNew(f, grid(f), ^(void *dib, int width, int height) { s->paint(s->ctx, s, (FMCanvas *)dib); },
                                      ^(FLMPaintMouse kind, int button, uint32_t shift, int x, int y) { boxMouse(s, kind, button, shift, x, y); });
    if (!box) return nil;
    [box setTransparent:YES];
    [box setVisible:NO];
    s->boxes[slot] = box;
    return box;
}

FMSurface *FLMSurfaceNew(FMEditor editor, FMPaintCallback paint, FMMouseCallback mouse, void *ctx) {
    void *f = form(editor);
    if (!f || !paint) return NULL;
    FMSurface *s = calloc(1, sizeof *s);
    s->editor = editor, s->paint = paint, s->mouse = mouse, s->ctx = ctx;
    if (!boxOn(s, f)) {
        free(s);
        return NULL;
    }
    return s;
}

void FLMSurfaceHide(FMSurface *s) {
    FLMPaintBox *box = s->shown;
    s->shown = nil;
    if (!box.control) {  // FL freed it with its form: so went its capture
        s->captured = NO;
        return;
    }
    if (s->captured) FLMPaintCapture(box.control, NO), s->captured = NO;
    [box setVisible:NO];
}

void FLMSurfaceInvalidate(FMSurface *s) {
    if (s->shown.control) [s->shown invalidate];
}

void FLMSurfaceShow(FMSurface *s, FMRect b, BOOL capture) {
    void *f = form(s->editor);
    FLMPaintBox *box = f ? boxOn(s, f) : nil;
    if (!box) return;
    if (s->shown && s->shown != box) FLMSurfaceHide(s);  // the editor's form changed (another Piano roll)
    s->shown = box;
    [box setBounds:NSMakeRect(b.left, b.top, b.right - b.left, b.bottom - b.top)];
    [box setVisible:YES];
    [box bringToFront];
    [box invalidate];
    if (capture && !s->captured) FLMPaintCapture(box.control, YES), s->captured = YES;
    else if (!capture && s->captured) FLMPaintCapture(box.control, NO), s->captured = NO;  // shown again without: released
}

// ---- painting into FL's frame bitmap ----

void FLMPaintTool(FMCanvas *c, FMEditor editor, int tool, int cx, int cy) {
    void *b = toolButton(form(editor), tool);
    if (b) FLMPaintControl(c, b, cx - I32(b, F_WIDTH) / 2, cy - I32(b, F_HEIGHT) / 2);
}

static uint32_t swapRB(uint32_t c) { return (c & 0xff00ff00u) | (c & 0xff) << 16 | (c >> 16 & 0xff); }

uint32_t FLMThemeColorFor(const char *key, uint32_t fallback) {
    if (!key || !FLMEditorReady()) return fallback;
    uint32_t bgr = ((uint32_t (*)(uint32_t, const void *, long))fn[THEME_COLOR])(swapRB(fallback) & 0xffffff, FLMFpcConstString(@(key)), 0);
    return (fallback & 0xff000000u) | (swapRB(bgr) & 0xffffff);
}

// ---- FL's colors of an editor ----

// The ground under the tool buttons is the form's own base color, themed by FL at paint time (the Playlist's focused
// frame, #3F484D in FL's default look, is #25292B on the Dark theme); the icons' color is their font's, FL's theme
// TextColor; FL's dark panel line is its picker box border #1D262B through FL's line theming.
uint32_t FLMEditorColor(FMEditor editor, FMEditorColor which, uint32_t fallback) {
    void *f = form(editor), *b = toolButton(f, FM_TOOL_DRAW), *font = b ? PTR(b, F_FONT) : NULL;
    if (which == FM_COLOR_TOOLBAR && f) return 0xff000000u | FLMThemeSurface(swapRB((uint32_t)I32(f, F_COLOR)) & 0xffffff);
    if (which == FM_COLOR_TOOL_ICON && font) return 0xff000000u | (swapRB((uint32_t)I32(font, F_FONT_COLOR)) & 0xffffff);
    if (which == FM_COLOR_BORDER && f) return 0xff000000u | FLMThemeLine(0x1D262B);
    return fallback;
}
