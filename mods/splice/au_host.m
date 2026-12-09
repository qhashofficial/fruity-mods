// One Audio Unit hosted as a host hosts it (au_host.h). Splice Sounds loads, shows its view and renders with these
// calls in this order in a plain host outside FL.
#import <AudioUnit/AUCocoaUIView.h>
#import <stdatomic.h>
#import "au_host.h"

@implementation FLMSPLAUHost {
    AudioComponentDescription _desc;
    double _rate;
    atomic_bool _ready;     // render may call the unit: set last in load, cleared first in unload
    atomic_int _rendering;  // renders in flight: unload and a rate change wait for none before touching the unit
    BOOL _wasPlaying;       // render thread only: transportStateChanged
    const float *_inLeft, *_inRight;  // render thread only: an effect's input for the render in flight (FLMSPLAUHostProcess)
}

- (instancetype)initWithType:(OSType)type subtype:(OSType)subtype manufacturer:(OSType)manufacturer {
    if ((self = [super init])) _desc = (AudioComponentDescription){type, subtype, manufacturer, 0, 0};
    return self;
}

- (void)setState:(FLMSPLState)state status:(OSStatus)status {
    _state = state;
    _status = status;
    if (self.changed) self.changed();
}

// The render thread's view of the transport: the block set before loading, read without retaining it.
static FLMSPLTransport transportOf(void *ctx) {
    __unsafe_unretained FLMSPLAUHost *host = (__bridge FLMSPLAUHost *)ctx;
    __unsafe_unretained FLMSPLTransport (^block)(void) = host->_transport;
    FLMSPLTransport t = block ? block() : (FLMSPLTransport){.bpm = 120};
    if (t.bpm <= 0) t.bpm = 120;
    return t;
}

static OSStatus beatAndTempo(void *ctx, Float64 *beat, Float64 *tempo) {
    FLMSPLTransport t = transportOf(ctx);
    if (beat) *beat = t.beat;
    if (tempo) *tempo = t.bpm;
    return noErr;
}

static OSStatus musicalTime(void *ctx, UInt32 *toNextBeat, Float32 *num, UInt32 *den, Float64 *downbeat) {
    FLMSPLTransport t = transportOf(ctx);
    __unsafe_unretained FLMSPLAUHost *host = (__bridge FLMSPLAUHost *)ctx;
    if (toNextBeat) *toNextBeat = (UInt32)llround((ceil(t.beat) - t.beat) * 60 / t.bpm * host->_rate);
    if (num) *num = 4;
    if (den) *den = 4;
    if (downbeat) *downbeat = floor(t.beat / 4) * 4;
    return noErr;
}

static OSStatus transportState2(void *ctx, Boolean *playing, Boolean *recording, Boolean *changed, Float64 *sample,
                                Boolean *cycling, Float64 *cycleStart, Float64 *cycleEnd) {
    FLMSPLTransport t = transportOf(ctx);
    __unsafe_unretained FLMSPLAUHost *host = (__bridge FLMSPLAUHost *)ctx;
    if (playing) *playing = t.playing;
    if (recording) *recording = false;
    if (changed) *changed = t.playing != host->_wasPlaying;
    host->_wasPlaying = t.playing;
    if (sample) *sample = t.beat * 60 / t.bpm * host->_rate;
    if (cycling) *cycling = false;
    if (cycleStart) *cycleStart = 0;
    if (cycleEnd) *cycleEnd = 0;
    return noErr;
}

static OSStatus transportState(void *ctx, Boolean *playing, Boolean *changed, Float64 *sample, Boolean *cycling,
                               Float64 *cycleStart, Float64 *cycleEnd) {
    return transportState2(ctx, playing, NULL, changed, sample, cycling, cycleStart, cycleEnd);
}

// Float stereo, non-interleaved, at `rate`, on the output bus, and on the input bus of an effect.
static OSStatus setFormat(AudioUnit unit, double rate, BOOL effect) {
    AudioStreamBasicDescription f = {rate, kAudioFormatLinearPCM,
                                     kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked | kAudioFormatFlagIsNonInterleaved, 4, 1, 4, 2, 32, 0};
    OSStatus st = AudioUnitSetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 0, &f, sizeof f);
    if (!st && effect) st = AudioUnitSetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, &f, sizeof f);
    return st;
}

// An effect's input bus 0, pulled by the unit inside its render: the caller's two channels, or silence outside
// FLMSPLAUHostProcess. Render thread: plain C.
static OSStatus pullInput(void *ctx, AudioUnitRenderActionFlags *flags, const AudioTimeStamp *time, UInt32 bus, UInt32 frames,
                          AudioBufferList *data) {
    __unsafe_unretained FLMSPLAUHost *host = (__bridge FLMSPLAUHost *)ctx;
    const float *in[2] = {host->_inLeft, host->_inRight};
    static const float silence[8192];  // MaximumFramesPerSlice
    for (UInt32 i = 0; i < data->mNumberBuffers; i++) {
        const float *src = in[i ? 1 : 0] ?: silence;
        UInt32 bytes = MIN(frames, 8192) * (UInt32)sizeof(float);
        if (data->mBuffers[i].mData) memcpy(data->mBuffers[i].mData, src, MIN(bytes, data->mBuffers[i].mDataByteSize));
        else data->mBuffers[i].mData = (void *)src;  // the unit gave no memory: it reads the caller's for this render
    }
    return noErr;
}

// The unit's Cocoa view, as a host asks for it (nil for a unit without one).
static NSView *cocoaView(AudioUnit unit) {
    UInt32 size = 0;
    Boolean writable = false;
    if (AudioUnitGetPropertyInfo(unit, kAudioUnitProperty_CocoaUI, kAudioUnitScope_Global, 0, &size, &writable) || !size) return nil;
    AudioUnitCocoaViewInfo *info = calloc(1, size);
    NSView *view = nil;
    if (!AudioUnitGetProperty(unit, kAudioUnitProperty_CocoaUI, kAudioUnitScope_Global, 0, info, &size) && info->mCocoaAUViewBundleLocation) {
        NSBundle *bundle = [NSBundle bundleWithURL:(__bridge NSURL *)info->mCocoaAUViewBundleLocation];
        Class cls = [bundle classNamed:(__bridge NSString *)info->mCocoaAUViewClass[0]];
        if ([cls conformsToProtocol:@protocol(AUCocoaUIBase)]) view = [[cls new] uiViewForAudioUnit:unit withSize:NSMakeSize(420, 720)];
        CFRelease(info->mCocoaAUViewBundleLocation);
        for (UInt32 i = 0; i < (size - sizeof(CFURLRef)) / sizeof(CFStringRef); i++) CFRelease(info->mCocoaAUViewClass[i]);
    }
    free(info);
    return view;
}

- (void)loadAtSampleRate:(double)rate {
    if (_unit) return;
    [self setState:FLMSPLLoading status:noErr];
    AudioComponent component = AudioComponentFindNext(NULL, &_desc);
    if (!component) return [self setState:FLMSPLMissing status:noErr];
    AudioUnit unit = NULL;
    OSStatus st = AudioComponentInstanceNew(component, &unit);
    if (st) return [self setState:FLMSPLFailed status:st];
    _rate = rate;
    UInt32 frames = 8192;
    AudioUnitSetProperty(unit, kAudioUnitProperty_MaximumFramesPerSlice, kAudioUnitScope_Global, 0, &frames, sizeof frames);
    HostCallbackInfo callbacks = {(__bridge void *)self, beatAndTempo, musicalTime, transportState, transportState2};
    BOOL effect = _desc.componentType == kAudioUnitType_Effect;
    AURenderCallbackStruct input = {pullInput, (__bridge void *)self};
    st = setFormat(unit, rate, effect);
    if (!st && effect) st = AudioUnitSetProperty(unit, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0, &input, sizeof input);
    if (!st) st = AudioUnitSetProperty(unit, kAudioUnitProperty_HostCallbacks, kAudioUnitScope_Global, 0, &callbacks, sizeof callbacks);
    if (!st) st = AudioUnitInitialize(unit);
    if (st) {
        AudioComponentInstanceDispose(unit);
        return [self setState:FLMSPLFailed status:st];
    }
    _unit = unit;
    _view = cocoaView(unit);
    atomic_store(&_ready, true);
    [self setState:FLMSPLReady status:noErr];
}

// No render is in the unit when this returns, and none starts until _ready is set again.
- (void)stopRendering {
    atomic_store(&_ready, false);
    while (atomic_load(&_rendering)) usleep(100);  // polling is enough: a render lasts well under a millisecond
}

- (void)setSampleRate:(double)rate {
    if (!_unit || rate == _rate || _state != FLMSPLReady) return;
    [self stopRendering];
    _rate = rate;
    AudioUnitUninitialize(_unit);
    OSStatus st = setFormat(_unit, rate, _desc.componentType == kAudioUnitType_Effect);
    if (!st) st = AudioUnitInitialize(_unit);
    if (st) return [self setState:FLMSPLFailed status:st];
    atomic_store(&_ready, true);
}

OSStatus FLMSPLAUHostRender(__unsafe_unretained FLMSPLAUHost *host, double rate, AudioBufferList *buffers, UInt32 frames,
                            const AudioTimeStamp *time) {
    atomic_fetch_add(&host->_rendering, 1);
    OSStatus st = kAudioUnitErr_Uninitialized;
    if (atomic_load(&host->_ready)) {  // _rate and _unit only change behind the closed gate (stopRendering)
        AudioUnitRenderActionFlags flags = 0;
        st = rate == host->_rate ? AudioUnitRender(host->_unit, &flags, time, 0, frames, buffers) : kAudioUnitErr_FormatNotSupported;
    }
    atomic_fetch_sub(&host->_rendering, 1);
    return st;
}

OSStatus FLMSPLAUHostProcess(__unsafe_unretained FLMSPLAUHost *host, double rate, const float *left, const float *right,
                             AudioBufferList *buffers, UInt32 frames, const AudioTimeStamp *time) {
    host->_inLeft = left;
    host->_inRight = right;
    OSStatus st = FLMSPLAUHostRender(host, rate, buffers, frames, time);
    host->_inLeft = host->_inRight = NULL;
    return st;
}

bool FLMSPLAUHostReady(__unsafe_unretained FLMSPLAUHost *host) { return atomic_load(&host->_ready); }

- (OSStatus)render:(AudioBufferList *)buffers frames:(UInt32)frames time:(const AudioTimeStamp *)time {
    return FLMSPLAUHostRender(self, _rate, buffers, frames, time);
}

- (double)sampleRate { return _rate; }

- (void)unload {
    if (!_unit) {
        if (_state != FLMSPLIdle) [self setState:FLMSPLIdle status:noErr];
        return;
    }
    [self stopRendering];
    @autoreleasepool {  // the view is gone (its editor with it) before the unit is
        [_view removeFromSuperview];
        _view = nil;
    }
    AudioUnitUninitialize(_unit);
    AudioComponentInstanceDispose(_unit);
    _unit = NULL;
    _rate = 0;
    [self setState:FLMSPLIdle status:noErr];
}

@end
