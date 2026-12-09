// FL's automatable values by event ID (FL's midi.py, REC_*), read and set through FL's own event function, and the
// knob gesture. Main thread only.
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// A mixer track's knob, for FLMEventMixer: volume, pan, stereo separation.
typedef NS_ENUM(int, FLMMixerParam) { FLMMixerVolume, FLMMixerPan, FLMMixerStereo };
/// The event ID of a mixer track's knob: 0x70001FC0 + param + (mixer << 22).
uint32_t FLMEventMixer(int mixer, FLMMixerParam param);
/// The event ID of an effect slot's switch (1 on), FL's "Mute / solo": 0x70001F00 + ((mixer * 64 + slot) << 16).
uint32_t FLMEventSlotOn(int mixer, int slot);
/// The event ID of an effect slot's dry/wet: 0x70001F01 + ((mixer * 64 + slot) << 16).
uint32_t FLMEventSlotMix(int mixer, int slot);
/// The event's value scaled to 0…1; -1 when unavailable.
double FLMEventGet(uint32_t event);
/// FL's raw value (for exact comparisons); INT_MIN when unavailable.
int FLMEventRaw(uint32_t event);
/// FL's raw range; NO for a float event or when unavailable.
BOOL FLMEventRange(uint32_t event, int *min, int *max);
/// Writes FL's raw value as FL's knob undo puts one back: no history entry. NO when unavailable or `raw` is INT_MIN.
BOOL FLMEventSetRaw(uint32_t event, int raw);

/// Opens a knob gesture. One gesture = one FL "knob tweak" entry, or none when FL merges it into the same knob's entry
/// made less than 400 ms before (FL's own rule, as for its own knobs). Begin holds nothing of FL's open.
/// NO: unavailable, a mod action's undo group is busy, or a gesture is open (one older than 10 s is closed first).
BOOL FLMEventGestureBegin(uint32_t event);
/// The open gesture's value, clamped 0…1. The gesture's first Set writes with flags 0x3DD (FL saves its entry, shows
/// its hint, moves its own control); later ones with 0x83DD (the same, no new entry). NO without an open gesture or
/// when unavailable.
BOOL FLMEventGestureSet(double value);
/// Closes the open gesture.
void FLMEventGestureEnd(void);
/// YES while a gesture is open.
BOOL FLMEventGestureOpen(void);

NS_ASSUME_NONNULL_END
