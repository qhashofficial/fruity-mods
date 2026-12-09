// Fruity Mods SDK: the one header a mod needs. C99, also valid C++. MIT licence (the SDK's LICENSE).
//
// A mod is a folder with mod.json (the SDK's docs/manifest.md) and a dylib that exports exactly one symbol,
// fm_mod_main. The platform calls it once, on FL's main thread, before FL's engine has loaded, with the mod's own
// FMHost: a table of functions. The mod registers what it offers (commands, menu items, event callbacks) and returns 0.
// It links against nothing of Fruity Mods: every call goes through the table.
//
// Rules (the SDK's README.md, "ABI" and "Rules inside FL"):
//  - FMHost only grows at its end; a field never moves or changes meaning inside a major version. Enums only gain
//    values at their end. A mod that wants to run on a platform older than its header checks FM_HAS before using a
//    field.
//  - Every call and every callback happens on FL's main thread. Strings are UTF-8; a string the platform returns or
//    passes to a callback is valid until the callback (or the call) returns, unless noted otherwise. Strings a mod
//    passes in are copied.
//  - A registration (a command, a menu item, an event callback, a press claim, a surface) lasts for the rest of the
//    run: there is no call to remove one, so its ctx must stay valid that long.
//  - Functions returning int answer 1 for done or true, 0 for refused or false, unless noted otherwise. A refusal
//    noted as logged leaves its reason in the Fruity Mods log (~/Library/Logs/Fruity Mods/fruitymods.log).
//  - A mod is inside FL's process: no constructors, no +load, every Objective-C class carries the manifest's
//    objc_prefix, nothing licensing-related.
#ifndef FRUITYMODS_H
#define FRUITYMODS_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/// The major part of the API version this header describes; mod.json's "api" names it as "<major>.<minor>". While
/// the major is 0 the platform's minor must equal the mod's; from 1.0 on, the platform's major must be the same and
/// its minor at least the mod's.
#define FM_ABI_MAJOR 0
/// The minor part of the API version (see FM_ABI_MAJOR).
#define FM_ABI_MINOR 2

/// The table of functions the platform hands each mod (struct FMHost, below).
typedef struct FMHost FMHost;

/// A log line's level: FM_LOG_INFO lines are always written, FM_LOG_DEBUG lines only while the setting log_level is
/// "debug".
typedef enum { FM_LOG_INFO, FM_LOG_DEBUG } FMLogLevel;

/// What `on` reports. The callback's detail is the path of the project file FL opened for FM_EVENT_PROJECT_OPENED (NULL
/// for a new project or a template), the key that changed for FM_EVENT_SETTING_CHANGED (any key, not only the mod's
/// own), and NULL for the others.
typedef enum {
    FM_EVENT_PROJECT_OPENED = 1,  ///< a project was opened or a new one started
    FM_EVENT_SETTING_CHANGED,     ///< a setting changed, in FL or in the Fruity Mods app
    FM_EVENT_THEME_CHANGED,       ///< FL's theme colors changed
    FM_EVENT_MIXER_CHANGED,       ///< FL changed mixer tracks or their controls (capability mixer_events)
    FM_EVENT_HISTORY_ENTRY,       ///< FL made an undo history entry (capability undo)
    FM_EVENT_HISTORY_TRAVEL,      ///< undo or redo moved FL's history level (capability undo)
    FM_EVENT_CLIPS_EDITED         ///< FL edited Playlist clips, also by undo and redo (capability clip_events)
} FMEvent;

/// A plain callback (on_engine_loaded). ctx is the pointer given when it was registered, passed back unchanged.
typedef void (*FMCallback)(void *ctx);
/// A command's callback. track: the Playlist track a track-menu item was opened on (1-based), 0 otherwise.
typedef void (*FMTrackCallback)(void *ctx, int track);
/// A menu item's test (checked, visible): non-zero for yes. track as for FMTrackCallback.
typedef int (*FMTrackPredicate)(void *ctx, int track);
/// An event callback (on). detail: see FMEvent.
typedef void (*FMEventCallback)(void *ctx, FMEvent event, const char *detail);

// Capability names, for the manifest's "capabilities" and for has(). A capability named in the manifest makes the
// platform start that service before fm_mod_main. has() answers for the running FL build once the engine-loaded
// callback runs (the anchors are verified then); before that it answers 0.

/// Gives undo_begin, undo_end and the `FM_EVENT_HISTORY_*` events.
#define FM_CAP_UNDO "undo"
/// Gives track_menu_item.
#define FM_CAP_TRACK_MENU "track_menu"
/// Gives FM_EVENT_MIXER_CHANGED.
#define FM_CAP_MIXER_EVENTS "mixer_events"
/// Gives FM_EVENT_CLIPS_EDITED.
#define FM_CAP_CLIP_EVENTS "clip_events"
/// Gives anchor, anchor_field, resolve_method, hook_method and hook_anchor: FL's internals, per FL build (the manifest
/// lists the builds in fl_builds).
#define FM_CAP_RAW "raw"
/// Gives the `editor_*`, `surface_*` and `paint_*` functions and theme_color: FL's editors and FL's drawing.
#define FM_CAP_PAINT "paint"

// ---- Editors and painting (capability paint) ----

/// A rectangle in FL pixels; right and bottom are exclusive (the width is right - left). All 0: empty.
typedef struct { int32_t left, top, right, bottom; } FMRect;

/// FL's editors. FM_EDITOR_PIANO_ROLL is the Piano roll of the last press in a Piano roll grid, else FL's own, and
/// isn't there until FL first showed it.
typedef enum { FM_EDITOR_PLAYLIST = 1, FM_EDITOR_PIANO_ROLL } FMEditor;

/// FL's tool numbers; FM_TOOL_COUNT is how many there are. An editor's toolbar shows some of them (editor_tools).
enum { FM_TOOL_DRAW, FM_TOOL_PAINT, FM_TOOL_DELETE, FM_TOOL_INTERPOLATE, FM_TOOL_SELECT, FM_TOOL_ZOOM, FM_TOOL_SLICE,
       FM_TOOL_PLAYBACK, FM_TOOL_SLIP, FM_TOOL_MUTE, FM_TOOL_STEP, FM_TOOL_COUNT };

/// What a mouse event is: a press, a move, a release, or FM_MOUSE_LEAVE, the pointer leaving a surface with no button
/// held (a surface's mouse callback only).
typedef enum { FM_MOUSE_DOWN = 1, FM_MOUSE_MOVE, FM_MOUSE_UP, FM_MOUSE_LEAVE } FMMouseKind;
/// FMMouse.button: the left button.
#define FM_BUTTON_LEFT 0
/// FMMouse.button: the right button.
#define FM_BUTTON_RIGHT 1
/// FMMouse.button: the middle button.
#define FM_BUTTON_MIDDLE 2
/// FMMouse.keys: Shift is held.
#define FM_KEY_SHIFT 0x1
/// FMMouse.keys: Option is held (FL calls it "Alt").
#define FM_KEY_OPTION 0x2
/// FMMouse.keys: Command is held (FL calls it "Ctrl").
#define FM_KEY_COMMAND 0x4
/// FMMouse.keys: the press is a double click.
#define FM_KEY_DOUBLE 0x40
/// FMMouse.keys: Control is held. FL itself ignores the Control key (Control + middle pans as the middle button alone
/// does); the platform reads it from the event.
#define FM_KEY_CONTROL 0x1000

/// A mouse event, as an FMMouseCallback gets it.
typedef struct {
    uint32_t size;          ///< bytes of this struct as the platform filled it: a field past it isn't there
    FMMouseKind kind;       ///< a press, a move, a release or a leave
    int button;             ///< FM_BUTTON_*, -1 for a move and a leave
    int keys;               ///< FM_KEY_* bits
    int x, y;               ///< FL pixels: the editor form's for editor_on_press, the surface's own for a surface
} FMMouse;
/// A mouse callback. For editor_on_press it returns 1 to take the press (FL never sees it) and 0 to leave it to FL. The
/// events over a surface are the surface's whatever its callback returns.
typedef int (*FMMouseCallback)(void *ctx, const FMMouse *mouse);

/// An FL paint box on an editor's form, made by surface_new: FL lays it out, clips and paints it. It lives as long as
/// FL.
typedef struct FMSurface FMSurface;
/// FL's bitmap while a surface paints, for the `paint_*` functions. Valid only inside the paint callback.
typedef struct FMCanvas FMCanvas;
/// A surface's paint callback: it draws on `canvas` with the `paint_*` functions, in the surface's pixels.
typedef void (*FMPaintCallback)(void *ctx, FMSurface *surface, FMCanvas *canvas);

/// FL's own colors of an editor, as FL shows them in the current theme (editor_color).
typedef enum {
    FM_COLOR_TOOLBAR = 1,  ///< the ground FL's tool buttons sit on
    FM_COLOR_TOOL_ICON,    ///< FL's idle tool icons (the theme's text color)
    FM_COLOR_BORDER        ///< the dark line FL draws around its panels
} FMEditorColor;

// tests/sdk_build.sh reads FMHost's fields from the struct's text: a comment inside it holds no semicolon and no
// "(*name)", either of which would read as a field.
/// The platform's table of functions for one mod, passed to fm_mod_main and valid while FL runs. Every function takes
/// the host it belongs to as its first argument.
struct FMHost {
    uint32_t size;                        ///< bytes of this struct as the platform built it: see FM_HAS
    uint16_t abi_major, abi_minor;        ///< the platform's FM_ABI_MAJOR, FM_ABI_MINOR
    /// Valid while FL runs: the mod's id, its folder (read only: an update replaces it), its data folder (made before
    /// fm_mod_main runs, kept when the mod is removed), FL's build ("26.2.0.5708") and the platform's version
    /// ("0.1.0").
    const char *mod_id, *mod_dir, *data_dir, *fl_build, *platform_version;

    /// Whether the manifest lists `capability` (an `FM_CAP_*` name) and it works on the running FL build. 0 until FL's
    /// engine has loaded.
    int (*has)(const FMHost *, const char *capability);
    /// Writes one line to the Fruity Mods log, as "[<id>] text".
    void (*log)(const FMHost *, FMLogLevel, const char *text);

    // Settings: a key must start with "<mod id>.", else the call is refused (logged) and answers its fallback or 0. A
    // key the manifest declares reads as its default there while settings.json holds no value of the row's type.
    /// The setting's bool, else `fallback`.
    int (*setting_bool)(const FMHost *, const char *key, int fallback);
    /// The setting's number, else `fallback`.
    double (*setting_number)(const FMHost *, const char *key, double fallback);
    /// Copies the setting's text with its terminating 0 into `buffer` when it fits (length + 1 <= capacity, else the
    /// buffer is left alone). Returns the length in bytes without the 0, or 0 when the setting holds no text.
    size_t (*setting_string)(const FMHost *, const char *key, char *buffer, size_t capacity);
    /// Sets the setting to `json_value`, JSON text such as "true", "2" or "\"a\"" (refused and logged when it isn't
    /// JSON). FM_EVENT_SETTING_CHANGED reports the change, also to this mod.
    int (*setting_set)(const FMHost *, const char *key, const char *json_value);

    /// Registers the command "<mod id>.<name>" (a name already starting with "<mod id>." is kept as it is), which the
    /// Mods menu, shortcuts (key "shortcuts/<mod id>.<name>") and track-menu items run. hint: FL's hint bar text while
    /// the pointer is on its menu item, or NULL. 0 for an empty name or a NULL run.
    int (*command)(const FMHost *, const char *name, const char *hint, FMTrackCallback run, void *ctx);
    /// Adds an item to the mod's section of the Mods menu that runs one of the mod's commands, given as "<name>" or in
    /// full. Title "-" is a separator. checked: NULL, or ticks the item while it returns non-zero (track 0).
    int (*menu_item)(const FMHost *, const char *title, const char *command, FMTrackPredicate checked, void *ctx);
    /// Adds an item to FL's Playlist track menu (capability track_menu) that runs one of the mod's commands (named as
    /// for menu_item) with the menu's track. visible: NULL, or shows the item while it returns non-zero for that track.
    int (*track_menu_item)(const FMHost *, const char *caption, const char *command, FMTrackPredicate visible, void *ctx);
    /// Calls `callback` for every `event` from now on. Refused and logged for an unknown event.
    int (*on)(const FMHost *, FMEvent, FMEventCallback, void *ctx);
    /// Runs `callback` once FL's engine has loaded and the anchors are verified, or at once when that already happened.
    void (*on_engine_loaded)(const FMHost *, FMCallback, void *ctx);
    /// Shows `text` in FL's hint bar.
    void (*hint)(const FMHost *, const char *text);
    /// Shows `text` as a short note near the pointer.
    void (*bubble)(const FMHost *, const char *text);

    // One undo step (capability undo): what FL records between undo_begin and undo_end is undone and redone as one
    // step, under the history entry "Mods: <name>".
    /// Opens the step. Refused and logged while undo is unavailable on this FL or a step is already open.
    int (*undo_begin)(const FMHost *, const char *name);
    /// Closes the step undo_begin opened.
    void (*undo_end)(const FMHost *);

    // Raw tier (capability raw): FL's internals, for the builds the manifest lists in fl_builds. Without the capability
    // every call is refused and logged. A name resolves in <mod dir>/anchors/<build>.json first, then in the platform's
    // anchors. The anchors are verified when FL's engine loads: look them up from the engine-loaded callback on.
    /// The address of a verified function or global anchor, NULL when it is missing or unverified.
    void *(*anchor)(const FMHost *, const char *name);
    /// The offset of a verified field anchor inside an FL object, -1 when it is missing or unverified.
    long (*anchor_field)(const FMHost *, const char *name);
    /// FL's code address of a published method of the FL class `cls` (NULL cls: a method name only one class has),
    /// NULL when unknown or ambiguous.
    void *(*resolve_method)(const FMHost *, const char *cls, const char *method);
    // One hook per target: a second hook on the same method or anchor (by this mod, another mod or the platform) is
    // refused and logged.
    /// Hooks a published method of the FL class `cls` (NULL cls: a method name only one class has). A hook asked for
    /// before FL's engine loads is installed when it loads, and FL binds its form handlers by name as it creates its
    /// forms, so a form handler is hooked from fm_mod_main. FL's own function is written to *original when the hook is
    /// installed: it must point to storage that lasts, such as a static variable.
    int (*hook_method)(const FMHost *, const char *cls, const char *method, void *replacement, void **original);
    /// Hooks the function behind an anchor, from the engine-loaded callback on. The anchor's byte signature must cover
    /// the function's first 16 bytes, which must be position-independent code. *original gets FL's own function.
    int (*hook_anchor)(const FMHost *, const char *name, void *replacement, void **original);

    // Editors (capability paint).
    /// FL's current tool in the editor (an `FM_TOOL_*` number), -1 when the editor isn't there.
    int (*editor_tool)(const FMHost *, FMEditor);
    /// Switches the tool as FL's toolbar does: the toolbar, the cursor and the hints follow. 0 for a tool the editor
    /// has no button for.
    int (*editor_set_tool)(const FMHost *, FMEditor, int tool);
    /// Writes the tools the editor's toolbar shows, in its order, into tools[0] to tools[capacity - 1]. Returns how
    /// many it shows, which may be more than capacity.
    int (*editor_tools)(const FMHost *, FMEditor, int *tools, int capacity);
    /// Presses in the editor's grid (the Playlist's clips, the Piano roll's notes) go to `press` before FL, as
    /// FM_MOUSE_DOWN in the form's pixels. It returns 1 to take one (FL never sees it). Claims are asked in the order
    /// they were made until one takes the press. One claim per editor and mod, which fm_mod_main may already make.
    int (*editor_on_press)(const FMHost *, FMEditor, FMMouseCallback press, void *ctx);
    /// FL pixels per point in the editor (2 on a Retina screen), 1 when unknown.
    float (*editor_scale)(const FMHost *, FMEditor);
    /// The grid's bounds in the form's pixels. Empty while the editor is closed or not there.
    FMRect (*editor_grid)(const FMHost *, FMEditor);

    // Surfaces (capability paint).
    /// A surface on the editor's form that paints with `paint` and gets mouse events through `mouse` (may be NULL),
    /// hidden until surface_show. NULL when the editor isn't there.
    FMSurface *(*surface_new)(const FMHost *, FMEditor, FMPaintCallback paint, FMMouseCallback mouse, void *ctx);
    /// Shows the surface on top of the editor's form at `bounds` (the form's pixels). With capture FL's mouse capture
    /// is on the surface: every mouse event goes to its mouse callback wherever the pointer is, until surface_hide or a
    /// surface_show without capture releases it (FL may also end it at a release). Without capture the surface gets the
    /// events over it (and FM_MOUSE_LEAVE), FL's controls the others.
    void (*surface_show)(const FMHost *, FMSurface *, FMRect bounds, int capture);
    /// Hides the surface and releases its capture.
    void (*surface_hide)(const FMHost *, FMSurface *);
    /// Has FL paint the surface again in its next frame.
    void (*surface_invalidate)(const FMHost *, FMSurface *);

    // Painting (capability paint): inside a paint callback, in the surface's pixels, colors as 0xAARRGGBB.
    /// An antialiased disc of `radius` centred at cx, cy, drawn by FL's own disc routine. With `inner` above 1 it is a
    /// ring from that radius out.
    void (*paint_disc)(const FMHost *, FMCanvas *, float cx, float cy, float inner, float radius, uint32_t argb);
    /// FL's own toolbar button of `tool`, centred at cx, cy: FL's icon in FL's theme, pressed while it is the tool.
    void (*paint_tool)(const FMHost *, FMCanvas *, FMEditor, int tool, int cx, int cy);
    /// FL's theme color for a key such as "forms.eventeditform.playlist.picker.background", else the fallback. The
    /// alpha is the fallback's. Not only while painting.
    uint32_t (*theme_color)(const FMHost *, const char *key, uint32_t fallback);

    // A 0.2 platform may lack the fields from here on: check FM_HAS before using them.
    /// An editor's color as FL shows it in the current theme, opaque, else the fallback when the editor isn't there.
    /// Read it at each paint: a theme change applies at once.
    uint32_t (*editor_color)(const FMHost *, FMEditor, FMEditorColor, uint32_t fallback);
    /// A filled ring sector around cx, cy between the radii, from angle `from` to `to` (radians, 0 straight up,
    /// clockwise, from < to, at most a full turn, inner 0: a pie slice), antialiased by FL's vector renderer.
    void (*paint_sector)(const FMHost *, FMCanvas *, float cx, float cy, float inner, float outer, float from, float to,
                         uint32_t argb);
    /// A straight antialiased line `width` pixels wide, by FL's vector renderer.
    void (*paint_line)(const FMHost *, FMCanvas *, float x0, float y0, float x1, float y1, float width, uint32_t argb);
    /// One line of text in FL's menu font, its letters centred on `box` both ways, cut with an ellipsis where it
    /// doesn't fit. FL keeps each distinct text for the rest of the run: a text that changes at every paint costs a
    /// little memory per value.
    void (*paint_text)(const FMHost *, FMCanvas *, const char *text, FMRect box, uint32_t argb);
    /// The editor FL's keys and menus go to (the Playlist or a Piano roll), 0 when it is neither.
    int (*editor_active)(const FMHost *);
};

/// Whether the platform's FMHost has `field`: a platform older than this header may lack the newest ones. The platform
/// sets `size` to the end of the last field it implements, and every function inside `size` is non-NULL: one that can't
/// serve on the running FL answers its refusal (0, -1, NULL, an empty FMRect or the fallback).
#define FM_HAS(host, field) ((host)->size >= offsetof(FMHost, field) + sizeof((host)->field))

/// The mod's entry point, called once on FL's main thread before FL's engine loads. `host` stays valid while FL runs:
/// keep it. Return 0. Non-zero turns the mod off for this run, with the reason "its start returned <n>".
__attribute__((visibility("default"))) int fm_mod_main(const FMHost *host);

#ifdef __cplusplus
}
#endif

#endif
