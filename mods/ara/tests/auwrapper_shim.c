// Stands in for FL's auwrapper_x64.dylib in the offline test (tests/ara_au.m): an image of that name whose AudioToolbox
// calls go through its own lazy symbol pointers, as FL's do (built with -Wl,-no_fixup_chains), so the ARA mod's
// rebinding (ara_au.m) acts on it as on FL's AU host.
#include <AudioToolbox/AudioToolbox.h>

#pragma clang diagnostic ignored "-Wdeprecated-declarations"

OSStatus shim_open(const AudioComponentDescription *description, AUGraph *graph, AudioUnit *unit) {
    AUNode node = 0;
    OSStatus status = NewAUGraph(graph);
    if (!status) status = AUGraphAddNode(*graph, description, &node);
    if (!status) status = AUGraphOpen(*graph);
    if (!status) status = AUGraphNodeInfo(*graph, node, NULL, unit);  // FL's one call site: where the mod binds
    return status;
}

OSStatus shim_initialize(AudioUnit unit) { return AudioUnitInitialize(unit); }
OSStatus shim_uninitialize(AudioUnit unit) { return AudioUnitUninitialize(unit); }
OSStatus shim_render(AudioUnit unit, AudioUnitRenderActionFlags *flags, const AudioTimeStamp *stamp, UInt32 bus, UInt32 frames,
                     AudioBufferList *data) {
    return AudioUnitRender(unit, flags, stamp, bus, frames, data);
}
OSStatus shim_dispose(AUGraph graph) { return DisposeAUGraph(graph); }
OSStatus shim_midi(AudioUnit unit, UInt32 status, UInt32 data1, UInt32 data2) { return MusicDeviceMIDIEvent(unit, status, data1, data2, 0); }
OSStatus shim_set_property(AudioUnit unit, AudioUnitPropertyID property, AudioUnitScope scope, AudioUnitElement element, const void *value,
                           UInt32 size) {
    return AudioUnitSetProperty(unit, property, scope, element, value, size);
}
