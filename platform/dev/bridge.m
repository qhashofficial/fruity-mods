// The script bridge (bridge.h): SysEx framing, the two virtual MIDI ports, and the requests' ids, timeouts and
// back-off.
#import "bridge.h"
#import <CoreMIDI/CoreMIDI.h>
#import "log.h"

// The MIDIPacketList API passes SysEx bytes through as they are (the newer event lists carry UMP).
#pragma clang diagnostic ignored "-Wdeprecated-declarations"

static const uint8_t HEADER[] = {0xF0, 0x7D, 0x46, 0x4D};  // 7D: non-commercial manufacturer ID, "FM"

NSData *FLMEncode(NSDictionary *msg) {
    if (![NSJSONSerialization isValidJSONObject:msg]) return nil;
    NSData *json = [NSJSONSerialization dataWithJSONObject:msg
                                                   options:NSJSONWritingSortedKeys | NSJSONWritingWithoutEscapingSlashes
                                                     error:nil];
    NSString *text = [[NSString alloc] initWithData:json encoding:NSUTF8StringEncoding];
    NSMutableData *out = [NSMutableData dataWithBytes:HEADER length:sizeof HEADER];
    for (NSUInteger i = 0; i < text.length; i++) {
        unichar c = [text characterAtIndex:i];  // UTF-16, so emoji become surrogate pairs as in Python
        char ascii[8];
        int n = c < 0x7F ? snprintf(ascii, sizeof ascii, "%c", c) : snprintf(ascii, sizeof ascii, "\\u%04x", c);
        [out appendBytes:ascii length:n];
    }
    [out appendBytes:"\xF7" length:1];
    return out;
}

NSDictionary *FLMDecode(NSData *sysex) {
    const uint8_t *b = sysex.bytes;
    NSUInteger n = sysex.length;
    if (n < sizeof HEADER + 1 || memcmp(b, HEADER, sizeof HEADER) != 0 || b[n - 1] != 0xF7) return nil;
    for (NSUInteger i = sizeof HEADER; i < n - 1; i++)
        if (b[i] & 0x80) return nil;
    NSData *json = [sysex subdataWithRange:NSMakeRange(sizeof HEADER, n - sizeof HEADER - 1)];
    id msg = [NSJSONSerialization JSONObjectWithData:json options:0 error:nil];
    return [msg isKindOfClass:NSDictionary.class] ? msg : nil;
}

static NSString *jsonText(id obj) {
    NSData *data = [NSJSONSerialization dataWithJSONObject:obj options:NSJSONWritingSortedKeys error:nil];
    return data ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : [obj description];
}

@implementation FLMBridge {
    MIDIClientRef _client;
    MIDIEndpointRef _source, _destination;
    BOOL _dev;                                                 // FLMODS_DEV=1: the only runs with ports
    NSMutableData *_sysex;                                     // being reassembled; MIDI thread only
    NSInteger _lastId;                                         // main thread only, as are the ones below
    NSMutableDictionary<NSNumber *, FLMReply> *_pending;
    NSMutableArray<void (^)(NSDictionary *)> *_eventHandlers;
    NSTimeInterval _readyAt, _lastReplyAt;                     // uptime of the last script_ready and the last reply
    NSMutableDictionary<NSNumber *, NSString *> *_kinds;       // the pending requests' commands
    NSTimeInterval _quiet, _quietUntil;                        // back-off after a timeout (s) and until when
}

static NSTimeInterval uptime(void) { return NSProcessInfo.processInfo.systemUptime; }

+ (instancetype)shared {
    static FLMBridge *bridge;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ bridge = [FLMBridge new]; });
    return bridge;
}

- (instancetype)init {
    if (!(self = [super init])) return nil;
    // Ids start at 7 digits so message sizes don't depend on the id (the selftest sizes its echo to
    // exactly FLM_MAX_SYSEX); that holds for 9 million requests per FL session.
    _lastId = 1000000;
    _pending = [NSMutableDictionary new];
    _eventHandlers = [NSMutableArray new];
    const char *dev = getenv("FLMODS_DEV");
    _dev = dev && strcmp(dev, "1") == 0;
    if (!_dev) {  // a release run: no MIDI port, so no FL (this one or another) binds or answers a script of ours
        FLMLog(@"MIDI: no script bridge (not a dev run)");
        return self;
    }
    NSString *name = NSProcessInfo.processInfo.environment[@"FLMODS_MIDI_NAME"] ?: @"FL Mods";
    CFStringRef cfName = (__bridge CFStringRef)name;  // name keeps the string alive
    OSStatus client = MIDIClientCreate(cfName, NULL, NULL, &_client);
    OSStatus input = MIDISourceCreate(_client, cfName, &_source);
    OSStatus output = MIDIDestinationCreateWithBlock(_client, cfName, &_destination,
                                                     ^(const MIDIPacketList *list, void *ref) { [self receive:list]; });
    FLMLog(@"MIDI \"%@\": client %d, input %d, output %d (0 = OK)", name, (int)client, (int)input, (int)output);
    return self;
}

// MIDI thread. A SysEx may come in any number of packets and packet lists.
- (void)receive:(const MIDIPacketList *)list {
    const MIDIPacket *p = list->packet;
    for (UInt32 i = 0; i < list->numPackets; i++, p = MIDIPacketNext(p)) {
        for (UInt16 j = 0; j < p->length; j++) {
            uint8_t b = p->data[j];
            if (b >= 0xF8) continue;  // real-time bytes may sit inside a SysEx
            if (b == 0xF0) {
                _sysex = [NSMutableData dataWithBytes:&b length:1];
            } else if (!_sysex) {
                continue;  // not ours to read
            } else if (b == 0xF7) {
                [_sysex appendBytes:&b length:1];
                NSDictionary *msg = FLMDecode(_sysex);
                _sysex = nil;
                if (msg) dispatch_async(dispatch_get_main_queue(), ^{ [self handle:msg]; });
            } else if (b & 0x80) {
                _sysex = nil;  // a status byte cuts the SysEx short
            } else if (_sysex.length >= FLM_MAX_SYSEX - 1) {
                FLMLog(@"dropped a SysEx from the script: over %d bytes", FLM_MAX_SYSEX);
                _sysex = nil;
            } else {
                [_sysex appendBytes:&b length:1];
            }
        }
    }
}

- (void)handle:(NSDictionary *)msg {
    if (msg[@"event"]) {
        if ([msg[@"event"] isEqual:@"script_ready"]) {
            FLMLog(@"script event %@", jsonText(msg));
            _scriptReady = YES;
            _readyAt = uptime();
            _quiet = _quietUntil = 0;
            [_kinds removeAllObjects];  // requests sent before are lost to the restart: they hold no kind back
        } else {
            FLMLogDebug(@"script event %@", jsonText(msg));  // mixer_dirty and the like: per event
        }
        for (void (^handler)(NSDictionary *) in [_eventHandlers copy]) handler(msg);
        return;
    }
    NSNumber *rid = msg[@"id"];
    if (![rid isKindOfClass:NSNumber.class]) {
        FLMLog(@"script sent something that is neither a reply nor an event: %@", jsonText(msg));
        return;
    }
    _scriptReady = YES;
    _lastReplyAt = uptime();
    _quiet = _quietUntil = 0;
    [_kinds removeObjectForKey:rid];
    FLMReply cb = _pending[rid];
    if (!cb) {
        FLMLog(@"reply %@ came after its timeout", rid);
        return;
    }
    [_pending removeObjectForKey:rid];
    if ([msg[@"ok"] isEqual:@YES]) {
        cb([msg[@"result"] isKindOfClass:NSDictionary.class] ? msg[@"result"] : @{}, nil);
    } else {
        NSString *error = [msg[@"error"] description] ?: @"error without text";
        FLMLog(@"script error for request %@: %@", rid, error);
        cb(nil, error);
    }
}

// Sends a registered request and gives it 2 s. A request the script lost by starting again (FL re-inits it after
// loading a project) fails with "script restarted"; otherwise "timeout", which makes scriptReady NO only when no
// reply came after the request went out (a later reply means the script runs and this request was lost).
- (void)transmit:(NSData *)data cmd:(NSDictionary *)cmd id:(NSNumber *)rid {
    // FL routes the bridge's input to the script only once the script's OnInit has returned: a request made within a
    // second of script_ready (the script's first mixer_dirty, its settings) waits out that second, also when the
    // script starts again meanwhile.
    NSTimeInterval wait = _readyAt + 1 - uptime();
    if (wait > 0) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(wait * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [self transmit:data cmd:cmd id:rid];
        });
        return;
    }
    uint64_t buf[(FLM_MAX_SYSEX + 64) / 8];  // packet list header + one packet
    MIDIPacketList *list = (MIDIPacketList *)buf;
    MIDIPacket *packet = MIDIPacketListAdd(list, sizeof buf, MIDIPacketListInit(list), 0, data.length, data.bytes);
    OSStatus st = packet ? MIDIReceived(_source, list) : -1;
    if (st != noErr) FLMLog(@"%@: MIDI send failed (%d)", cmd[@"cmd"], (int)st);
    NSTimeInterval sentAt = uptime();
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        FLMReply waiting = self->_pending[rid];
        if (!waiting) return;
        [self->_pending removeObjectForKey:rid];
        [self->_kinds removeObjectForKey:rid];
        if (self->_readyAt > sentAt) {
            FLMLogDebug(@"%@ (request %@): lost, the script started again after it was sent", cmd[@"cmd"], rid);
            waiting(nil, @"script restarted");
            return;
        }
        if (self->_lastReplyAt < sentAt) self->_scriptReady = NO;
        self->_quiet = MIN(MAX(self->_quiet * 2, 2), 60);
        self->_quietUntil = uptime() + self->_quiet;
        FLMLog(@"%@ (request %@): no reply from the script in 2 s; no requests but an echo for %.0f s", cmd[@"cmd"], rid, self->_quiet);
        waiting(nil, @"timeout");
    });
}

- (void)send:(NSDictionary *)cmd reply:(FLMReply)cb {
    if (!_dev) {
        dispatch_async(dispatch_get_main_queue(), ^{ cb(nil, @"no script"); });
        return;
    }
    if (!NSThread.isMainThread) {  // pending replies live on the main thread
        dispatch_async(dispatch_get_main_queue(), ^{ [self send:cmd reply:cb]; });
        return;
    }
    // No storm of requests at a script that stopped answering: one request of a kind at a time, and after a timeout
    // none but an echo until the back-off (2 s, doubling up to 60 s) is over.
    NSString *kind = [cmd[@"cmd"] description] ?: @"";
    if (!_kinds) _kinds = [NSMutableDictionary dictionary];
    NSString *held = [_kinds.allValues containsObject:kind] ? @"busy: one is waiting for its reply"
                   : uptime() < _quietUntil && ![kind isEqual:@"echo"] ? @"script not answering" : nil;
    if (held) {
        FLMLogDebug(@"%@ not sent: %@", kind, held);
        dispatch_async(dispatch_get_main_queue(), ^{ cb(nil, held); });
        return;
    }
    NSNumber *rid = @(++_lastId);
    NSMutableDictionary *msg = [cmd mutableCopy];
    msg[@"id"] = rid;
    NSData *data = FLMEncode(msg);
    NSString *refused = !data ? @"bad request" : data.length > FLM_MAX_SYSEX ? @"request too large" : nil;
    if (refused) {
        FLMLog(@"%@ not sent: %@", cmd[@"cmd"], refused);
        dispatch_async(dispatch_get_main_queue(), ^{ cb(nil, refused); });
        return;
    }
    _pending[rid] = [cb copy];  // awaitingReply covers a wait in transmit too
    _kinds[rid] = kind;
    [self transmit:data cmd:cmd id:rid];
}

static void sendFrom(FLMBridge *bridge, NSArray<NSDictionary *> *cmds, NSMutableArray *results,
                     void (^done)(NSArray<NSDictionary *> *, NSString *)) {
    if (results.count == cmds.count) {
        done(results, nil);
        return;
    }
    NSDictionary *cmd = cmds[results.count];
    [bridge send:cmd reply:^(NSDictionary *r, NSString *e) {
        if (e) {
            done(nil, [NSString stringWithFormat:@"%@: %@", cmd[@"cmd"], e]);
            return;
        }
        [results addObject:r];
        sendFrom(bridge, cmds, results, done);
    }];
}

- (void)sendAll:(NSArray<NSDictionary *> *)cmds done:(void (^)(NSArray<NSDictionary *> *, NSString *))done {
    sendFrom(self, cmds, [NSMutableArray array], done);
}

- (void)onEvent:(void (^)(NSDictionary *))handler {
    [_eventHandlers addObject:[handler copy]];
}

- (void)onScriptReady:(dispatch_block_t)handler {
    dispatch_block_t later = [handler copy];
    [self onEvent:^(NSDictionary *event) {
        if ([event[@"event"] isEqual:@"script_ready"])
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), later);
    }];
}

- (BOOL)awaitingReply {
    return _pending.count > 0;
}

@end
