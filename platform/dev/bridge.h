// The MIDI SysEx link between the platform and its dev script inside FL (FLMODS_DEV=1 only): JSON requests out, replies
// and events back.
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Bytes per SysEx message, framing included; the dev script on FL's side keeps the same limit.
#define FLM_MAX_SYSEX 1024

/// F0 7D 46 4D <JSON in 7-bit ASCII, non-ASCII as \uXXXX> F7: the same bytes Python's
/// json.dumps(msg, ensure_ascii=True, separators=(",", ":")) gives with the keys sorted.
/// nil if msg can't be JSON. No size check.
NSData *_Nullable FLMEncode(NSDictionary *msg);
/// The JSON object in one of our SysEx messages; nil for foreign or broken data.
NSDictionary *_Nullable FLMDecode(NSData *sysex);

/// A request's answer: the reply's result, or nil and an error text.
typedef void (^FLMReply)(NSDictionary *_Nullable result, NSString *_Nullable error);

/// The platform's end of the link to the FL script, for dev runs only (FLMODS_DEV=1): a virtual MIDI source (the
/// script's input) and a virtual destination (the script's output), both named $FLMODS_MIDI_NAME (default "FL Mods").
/// Other runs create no MIDI port: every request answers "no script" on the next main-queue turn and scriptReady stays
/// NO.
@interface FLMBridge : NSObject
/// The one bridge; the first call creates the MIDI ports in a dev run.
+ (instancetype)shared;
/// YES after script_ready or any valid reply, NO after a request timed out.
@property (readonly) BOOL scriptReady;
/// YES while a request waits for its reply (or its timeout). Main thread.
@property (readonly) BOOL awaitingReply;
/// Sends cmd with a fresh "id". cb runs once on the main thread, with the reply's result or an
/// error: "timeout" (no reply in 2 s), "script restarted" (lost: script_ready came after it was sent),
/// "busy: one is waiting for its reply" (one request per command at a time), "script not answering" (the back-off
/// after a timeout, which lets only an echo through), "request too large", "bad request", "no script" (not a dev run)
/// or the script's own error. Within a second of script_ready a request waits out that second first (FL routes the
/// input to the script only then); a timeout makes scriptReady NO only when no reply came after the request went out.
- (void)send:(NSDictionary *)cmd reply:(FLMReply)cb;
/// Sends `cmds` one after another; `done` gets every result in order, or the first error ("<cmd>: <error>").
- (void)sendAll:(NSArray<NSDictionary *> *)cmds done:(void (^)(NSArray<NSDictionary *> *_Nullable results, NSString *_Nullable error))done;
/// handler runs on the main thread for every event ({"event": ...}) from the script.
- (void)onEvent:(void (^)(NSDictionary *event))handler;
/// handler runs on the main thread 1 s after each script_ready: FL routes the bridge's MIDI input to the script only
/// once the script's OnInit has returned, so a request sent at once would time out.
- (void)onScriptReady:(dispatch_block_t)handler;
@end

NS_ASSUME_NONNULL_END
