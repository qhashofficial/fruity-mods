// The ARA mod's Audio Unit format. FL hosts an AU through its own `auwrapper_x64.dylib`, whose AudioToolbox calls go
// through that image's symbol pointers: when it loads, the mod rebinds seven of them by name (no FL offset). An ARA AU
// v2 is bound the ARA SDK's way (kAudioUnitProperty_ARAFactory, kAudioUnitProperty_ARAPlugInExtensionBindingWithRoles)
// right after FL opened it, before FL initializes it, sets its state or opens its view; its renders and FL's
// Initialize/Uninitialize go through the mod's gate (ara_plug.h), and FL's host callbacks reach it through the mod's
// forwarders (the relocate of a region moved while FL plays).
#import <Foundation/Foundation.h>

/// Registers the format and watches for FL's AU host. Once, at the mod's start (FLMODS_ARA_NO_AU=1: the format only).
void FLMARAAUStart(void);
/// FL's AU host is loaded and its pointers are rebound.
BOOL FLMARAAUHooked(void);
