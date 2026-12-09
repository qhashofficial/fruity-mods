// FL's editors for the SDK's capability paint (sdk/include/fruitymods.h): an editor's tool, toolbar, scale and grid,
// presses in its grid before FL, surfaces, its tool buttons stamped into a bitmap, its theme colors. Surfaces are
// fl_paint.h's paint boxes and the drawing is fl_paint.h's: one implementation of FL's canvas. The editors are the
// Playlist and FL's Piano roll (the one of the last press in a Piano roll grid). Main thread.
#import <Foundation/Foundation.h>
#import "fruitymods.h"

NS_ASSUME_NONNULL_BEGIN

/// YES when FL's canvas, its vector renderer and every anchor the editors use are there for this FL (from the
/// engine-loaded callback on).
BOOL FLMEditorReady(void);

/// The editor FL's keys and menus go to: FM_EDITOR_PLAYLIST, FM_EDITOR_PIANO_ROLL, else 0.
int FLMEditorActive(void);
/// The editor's current tool; -1 without the editor.
int FLMEditorTool(FMEditor editor);
/// The editor's tool set through FL's own setter: toolbar, cursor and hints follow. NO without the editor or the tool's
/// button.
BOOL FLMEditorSetTool(FMEditor editor, int tool);
/// The toolbar's shown tools in its order, at most `capacity` of them into `tools`; returns how many it shows.
int FLMEditorTools(FMEditor editor, int *tools, int capacity);
/// FL pixels per point of the editor's grid, 1 when unknown.
float FLMEditorScale(FMEditor editor);
/// The grid in the form's pixels; empty without the editor or while its form is hidden.
FMRect FLMEditorGrid(FMEditor editor);
/// Presses in the editor's grid, in the form's pixels, before FL; the first claim returning 1 takes the press. One
/// claim per `owner` (a mod's id) and editor; NO for a second, or for an editor other than the Playlist and the Piano
/// roll.
BOOL FLMEditorOnPress(FMEditor editor, NSString *owner, FMMouseCallback press, void *_Nullable ctx);

/// A surface on the editor's form: an FL paint box that FL lays out, clips and paints, hidden until FLMSurfaceShow.
/// `paint` runs inside FL's paint, `mouse` gets the box's mouse events. NULL without the editor. The surface lives as
/// long as FL.
FMSurface *_Nullable FLMSurfaceNew(FMEditor editor, FMPaintCallback paint, FMMouseCallback _Nullable mouse, void *_Nullable ctx);
/// Shows the surface over `bounds` (the form's pixels) on the editor's current form, above FL's controls; `capture`:
/// FL's mouse capture on it while shown.
void FLMSurfaceShow(FMSurface *surface, FMRect bounds, BOOL capture);
/// Hides the surface and releases its capture.
void FLMSurfaceHide(FMSurface *surface);
/// FL paints the shown surface again in its next frame.
void FLMSurfaceInvalidate(FMSurface *surface);

/// FL's own button of `tool` in the editor's toolbar, painted into `canvas` centred on (cx, cy).
void FLMPaintTool(FMCanvas *canvas, FMEditor editor, int tool, int cx, int cy);
/// FL's theme color for theme key `key` (FL gets `fallbackARGB` as its default), with the fallback's alpha; the
/// fallback when the editors aren't ready.
uint32_t FLMThemeColorFor(const char *key, uint32_t fallbackARGB);
/// An editor's color as FL shows it in the current theme, 0xAARRGGBB; `fallbackARGB` without the editor.
uint32_t FLMEditorColor(FMEditor editor, FMEditorColor which, uint32_t fallbackARGB);

NS_ASSUME_NONNULL_END
