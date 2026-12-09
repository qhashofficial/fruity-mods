// One Audio Unit hosted as a host hosts it, knowing nothing of FL: instantiate, stream format, host callbacks,
// initialize, Cocoa view, render, dispose. An effect is given the caller's audio on its input bus. Its test hosts
// Apple's DLS synth and low-pass filter (tests/au_host_test.m). Main thread, except FLMSPLAUHostRender,
// FLMSPLAUHostProcess, FLMSPLAUHostReady, render:frames:time: and the transport block, which run on the render thread.
#import <AudioToolbox/AudioToolbox.h>
#import <Cocoa/Cocoa.h>
#import "splice_logic.h"

NS_ASSUME_NONNULL_BEGIN

/// What the host callbacks answer: tempo, the song position in beats, playing. 4/4, no cycle, never recording.
typedef struct { double bpm, beat; BOOL playing; } FLMSPLTransport;

/// One Audio Unit, found by its component description, from its load to its unload.
@interface FLMSPLAUHost : NSObject
@property (readonly) FLMSPLState state;            ///< Idle, Loading, Ready, Missing, Failed
@property (readonly) OSStatus status;              ///< why Failed
@property (readonly, nullable) NSView *view;       ///< the unit's Cocoa view once Ready, if it has one; it sizes itself
@property (readonly, nullable) AudioUnit unit;     ///< the instance while loaded
@property (readonly) double sampleRate;            ///< the rate the unit runs at (0 before a load)
/// Called on the render thread from the host callbacks: must only read atomics. Set before loading.
@property (copy, nullable) FLMSPLTransport (^transport)(void);
@property (copy, nullable) void (^changed)(void);  ///< the state changed (main thread)
/// The unit of that component; nothing is loaded yet.
- (instancetype)initWithType:(OSType)type subtype:(OSType)subtype manufacturer:(OSType)manufacturer;
/// Instantiate, format, host callbacks, initialize, view: Loading, then Ready, Missing or Failed. Nothing while loaded.
- (void)loadAtSampleRate:(double)rate;
/// Uninitialize, format, initialize, once no render is in flight; nothing when the rate is the same or not Ready.
- (void)setSampleRate:(double)rate;
/// Render thread: the unit's output bus 0 into `buffers`; kAudioUnitErr_Uninitialized while not Ready.
- (OSStatus)render:(AudioBufferList *)buffers frames:(UInt32)frames time:(const AudioTimeStamp *)time;
/// View out, uninitialize, dispose, once no render is in flight: Idle. Safe twice.
- (void)unload;
@end

/// The render for a real-time thread: plain C, no message sent, nothing retained. `rate` is the caller's sample rate:
/// kAudioUnitErr_FormatNotSupported when the unit runs at another, kAudioUnitErr_Uninitialized while it isn't Ready.
OSStatus FLMSPLAUHostRender(__unsafe_unretained FLMSPLAUHost *host, double rate, AudioBufferList *buffers, UInt32 frames,
                            const AudioTimeStamp *time);
/// The same for an effect (type 'aufx'): `left` and `right` (`frames` samples each) are what the unit gets on input bus
/// 0 during this render. Outside such a render an effect's input is silence.
OSStatus FLMSPLAUHostProcess(__unsafe_unretained FLMSPLAUHost *host, double rate, const float *left, const float *right,
                             AudioBufferList *buffers, UInt32 frames, const AudioTimeStamp *time);
/// Any thread, one atomic read: whether a render would reach the unit now.
bool FLMSPLAUHostReady(__unsafe_unretained FLMSPLAUHost *host);

NS_ASSUME_NONNULL_END
