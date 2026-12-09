// FL's canvas: drawing inside FL's own paint of a control with FL's own functions, so what a mod draws is part of FL's
// frame, under FL's clip and FL's windows, in the frame FL shows; FL's themed knob stamped from a hidden FL wheel; FL's
// header meter; FL paint boxes that FL lays out, layers, paints and routes the mouse to.
//
// Internal API for first-party mods. The declarations marked SDK are the subset fit for the SDK's `paint` capability
// (sdk/include/fruitymods.h), which wraps some of them.
// Coordinates are FL pixels of the control being painted: origin its top left, y down (FLMPaintScale converts points).
// Colors 0xAARRGGBB; an alpha below 0xFF blends. Main thread only. Inside a paint never invalidate, move or resize a
// control (FL's rule).
#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

/// FL's TRect (left, top, right, bottom), passed by value as FL passes it.
typedef struct { int32_t l, t, r, b; } FLMPaintRect;
/// The rectangle at x, y, w wide and h high.
static inline FLMPaintRect FLMPaintRectXYWH(int x, int y, int w, int h) { return (FLMPaintRect){x, y, x + w, y + h}; }

/// YES when every anchor this service uses is there for this FL (FL's engine loaded).
BOOL FLMPaintReady(void);

// ---- inside FL's paint of a control ----

/// SDK. The bitmap FL paints `control` into now; NULL outside its paint.
void *_Nullable FLMPaintDIB(void *control);
/// SDK. FL pixels per point of the control (2 on a Retina screen); 0 when unknown.
CGFloat FLMPaintScale(void *control);
/// What FL paints now: FL's clip (the update rectangle, minus FL windows); empty when unavailable.
FLMPaintRect FLMPaintClip(void *dib);
/// SDK. Fills r.
void FLMPaintFill(void *dib, FLMPaintRect r, uint32_t argb);
/// FL's own paint of `control` into `dib` with its top left at x, y.
void FLMPaintControl(void *dib, void *control, int x, int y);
/// SDK. A frame `thickness` pixels wide, inside r.
void FLMPaintFrame(void *dib, FLMPaintRect r, uint32_t argb, int thickness);
/// SDK. An antialiased disc centred at (cx, cy), a ring when `inner` is above 1 (FL's own disc routine).
void FLMPaintDisc(void *dib, float cx, float cy, float inner, float radius, uint32_t argb);
/// FLMPaintText's flags: right aligned, centred, cut with an ellipsis, glyphs clipped to r.
enum { FLMTextRight = 0x1, FLMTextCenter = 0x2, FLMTextEllipsis = 0x40, FLMTextClip = 0x40000 };
/// SDK. Text with FL's text routine and an FL font (FLMPaintFont): left aligned and centred vertically unless flags say
/// otherwise; with FLMTextEllipsis cut with "…" where it doesn't fit; FLMTextClip keeps the glyphs inside r.
void FLMPaintText(void *dib, void *font, NSString *text, FLMPaintRect r, uint32_t flags, uint32_t argb);
/// The same, one line with its letters (cap top to baseline) centred on r's middle: FL's Text sets the line from the
/// box's top.
void FLMPaintTextMiddle(void *dib, void *font, NSString *text, FLMPaintRect r, uint32_t flags, uint32_t argb);
/// SDK. FL's font of its Playlist track names (the smallest); NULL when unavailable.
void *_Nullable FLMPaintFont(void);
/// SDK. FL's font of its menu items; NULL when unavailable.
void *_Nullable FLMPaintMenuFont(void);
/// The font's size in FL pixels; 0 when unknown.
CGFloat FLMPaintFontSize(void *_Nullable font);
/// The look FLMPaintKnob stamps: the mixer's pan knob, that look lit from the left (a volume knob), the slot list's mix
/// knob.
typedef NS_ENUM(int, FLMPaintKnobLook) { FLMKnobPan, FLMKnobVolume, FLMKnobSlotMix };
/// SDK. FL's knob: a hidden FL wheel with the look of FL's own (pan: the mixer's pan knob, bipolar, from the centre;
/// volume: the same look from the left; slot mix: the mixer slot list's mix knob), its pointer at `value` (0…1),
/// stamped into `dib` over r (square, its side the knob's size), with `control`'s interface scale. NO when FL's wheel
/// isn't there.
BOOL FLMPaintKnob(void *dib, void *control, FLMPaintKnobLook look, FLMPaintRect r, double value);
/// FL's round LED (its mixer slot list's mute switch): FL's own LED glyph, its lit frame when `on` (`locked`: FL's
/// glyph for a slot kept out of solo), blended centred into r as FL's switch draws it. NO when FL's glyph isn't there.
BOOL FLMPaintLed(void *dib, void *control, FLMPaintRect r, BOOL on, BOOL locked);
/// Dev: the middle pixel of FL's LED glyph, lit or off (0xFFRRGGBB), 0 when unavailable.
uint32_t FLMPaintLedSample(BOOL on);
/// FL's level meter of Playlist track `track` in its header's selection strip, from mixer track `mixer`, as FL draws
/// its own on an Instrument track's header (FL's selection outline kept). `panel` is the header column being painted.
void FLMPaintHeaderMeter(void *panel, void *dib, int track, int mixer);
/// FL's own setting: YES when FL meters its Audio (`audio` YES) or Instrument (NO) track headers itself.
BOOL FLMPaintHeaderMeters(BOOL audio);

// ---- outside a paint ----

/// SDK. FL paints that part of the control again in its next pass.
void FLMPaintInvalidate(void *control, FLMPaintRect r);
/// FL's colour for the line where a dragged slot lands (0xFFRRGGBB).
uint32_t FLMPaintDropLineColor(void);
/// SDK. FL paints the whole control again in its next pass.
void FLMPaintInvalidateAll(void *control);
/// FL's own repaint of the Playlist header's strip column (its meter tick).
void FLMPaintHeaderStrips(void);
/// FL's knob menu (reset, type in, link, automation clip …) for event `event`, at a screen point (Cocoa's): FL's
/// WheelMenu popped for the hidden wheel of `look` with the event in its Tag, as for FL's own knobs. Modal: returns
/// once it closed. NO when unavailable.
BOOL FLMPaintKnobMenu(FLMPaintKnobLook look, uint32_t event, NSPoint screen);
/// FL's mouse capture: moves and the release go to `control` while on.
void FLMPaintCapture(void *control, BOOL on);
/// YES when FL's mouse capture is on `control` now.
BOOL FLMPaintCaptured(void *_Nullable control);

// ---- FL paint boxes (surfaces) ----

/// A paint box's mouse events. FL's mouse arguments with them: button 0 left, 1 right, 2 middle (FLMMouseWheel: the
/// wheel's delta, 120 a notch); shift bits FLMShift*; x, y in the box's pixels.
typedef NS_ENUM(int, FLMPaintMouse) { FLMMouseDown, FLMMouseMove, FLMMouseUp, FLMMouseLeave, FLMMouseWheel };
/// FL's shift bits of a mouse event: Shift, Option (FL's Alt), Command, the middle button, a double click.
enum { FLMShiftShift = 0x1, FLMShiftAlt = 0x2, FLMShiftCommand = 0x4, FLMShiftMiddle = 0x20, FLMShiftDouble = 0x40 };
/// A TQuickPaintBox FL owns, on an FL form: FL lays it out with the form, paints it in the form's frame under FL's
/// windows and frees it with the form. Once FL destroys the form, `control` is NULL and the blocks are never called
/// again.
@interface FLMPaintBox : NSObject
@property (readonly, nullable) void *control;  ///< FL's TQuickPaintBox; NULL once FL freed it
@property (readonly, nullable) void *form;     ///< the form it is on; NULL once FL freed it
- (void)setBounds:(NSRect)frame;               ///< the form's pixels; outside a paint
- (void)invalidate;                            ///< FL paints the whole box again in its next pass
- (void)invalidate:(FLMPaintRect)r;            ///< the box's pixels
- (void)setVisible:(BOOL)visible;              ///< FL's Visible: a hidden box gets no paint and no mouse
- (void)setTransparent:(BOOL)transparent;      ///< FL paints what lies under it first
- (void)bringToFront;                          ///< above FL's other controls on the form
- (NSRect)bounds;                              ///< the form's pixels, as FL holds them
@end
/// A new paint box on `form`, with the interface metrics (scale, line widths) of `sibling`, a graphic control of FL's
/// on that form. `paint` runs inside FL's paint (box pixels, the box's size); `mouse` gets FL's mouse events for it.
/// nil when unavailable.
FLMPaintBox *_Nullable FLMPaintBoxNew(void *form, void *sibling, void (^paint)(void *dib, int width, int height),
                                      void (^mouse)(FLMPaintMouse kind, int button, uint32_t shift, int x, int y));

/// The hook on FL's TEventEditForm.FormDestroy that drops paint boxes with their form; idempotent, from the
/// constructor.
void FLMPaintStart(void);

NS_ASSUME_NONNULL_END
