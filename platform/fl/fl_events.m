// FL's event IDs and its event function (ProcessRECEvent): values read and set, and the knob gesture (fl_events.h).
#import "fl_events.h"
#import "anchors.h"
#import "fl_undo.h"
#import "log.h"

typedef int32_t (*ProcessRecFn)(uint32_t event, int32_t value, uint32_t flags);
typedef uint32_t (*RangeFn)(int32_t event, int32_t *min, int32_t *max);

// FL's midi.py: REC_GetValue; REC_Control | REC_UpdateControl; REC_NoSaveUndo.
enum { FLMRecGetValue = 0x2, FLMRecControl = 0x3DD, FLMRecNoSaveUndo = 0x8000 };

uint32_t FLMEventMixer(int mixer, FLMMixerParam param) { return 0x70001FC0u + (uint32_t)param + ((uint32_t)mixer << 22); }
uint32_t FLMEventSlotOn(int mixer, int slot) { return 0x70001F00u + (((uint32_t)mixer * 64 + (uint32_t)slot) << 16); }
uint32_t FLMEventSlotMix(int mixer, int slot) { return 0x70001F01u + (((uint32_t)mixer * 64 + (uint32_t)slot) << 16); }

BOOL FLMEventRange(uint32_t event, int *min, int *max) {
    RangeFn range = FLMAnchor(@"event_range");
    if (!range) return NO;
    uint32_t kind = range((int32_t)event, min, max);
    return !(kind & 2) && *max > *min;  // bit 1: the raw value is a float (FL's 0…0x100000): not a knob of ours
}

BOOL FLMEventSetRaw(uint32_t event, int raw) {
    ProcessRecFn rec = FLMAnchor(@"process_rec_event");
    if (!rec || raw == INT_MIN) return NO;
    rec(event, raw, 0x809D);  // the flags FL's own knob undo restores values with: no entry
    return YES;
}

int FLMEventRaw(uint32_t event) {
    ProcessRecFn rec = FLMAnchor(@"process_rec_event");
    int min, max;
    return rec && FLMEventRange(event, &min, &max) ? rec(event, 0, FLMRecGetValue) : INT_MIN;
}

double FLMEventGet(uint32_t event) {
    ProcessRecFn rec = FLMAnchor(@"process_rec_event");
    int min, max;
    if (!rec || !FLMEventRange(event, &min, &max)) return -1;
    return (double)(rec(event, 0, FLMRecGetValue) - min) / (max - min);
}

static uint32_t gEvent;
static BOOL gOpen, gWritten;
static double gSince;

BOOL FLMEventGestureBegin(uint32_t event) {
    double now = NSProcessInfo.processInfo.systemUptime;
    if (gOpen && now - gSince > 10) {
        FLMLog(@"knob: a gesture open for %.0f s was closed", now - gSince);
        gOpen = NO;
    }
    int min, max;
    // Inside an open mod group FL's entry would land in the group.
    if (gOpen || FLMUndoBusy() || !FLMAnchor(@"process_rec_event") || !FLMEventRange(event, &min, &max)) return NO;
    gEvent = event;
    gOpen = YES;
    gWritten = NO;
    gSince = now;
    return YES;
}

BOOL FLMEventGestureSet(double value) {
    ProcessRecFn rec = FLMAnchor(@"process_rec_event");
    int min, max;
    if (!gOpen || !rec || !FLMEventRange(gEvent, &min, &max)) return NO;
    int raw = (int)lround(min + MIN(MAX(value, 0), 1) * (max - min));
    // The first write makes FL's own entry (FL's knob undo records the value before it); the others ride on it.
    rec(gEvent, raw, gWritten ? (FLMRecControl | FLMRecNoSaveUndo) : FLMRecControl);
    gWritten = YES;
    return YES;
}

void FLMEventGestureEnd(void) { gOpen = NO; }
BOOL FLMEventGestureOpen(void) { return gOpen; }
