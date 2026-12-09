// Dev measurements on a VST3 slot's plug-in (FLMODS_DEV only): its process() time per block, what FL calls on it, and
// the null test of its ARA rendering against FL's own playback. Copies of the plug-in's vtables, no locks.
#import <Foundation/Foundation.h>

/// Registers ara_time, ara_probe and ara_null with the dev channel.
void FLMARADevMeasureRegister(void);
