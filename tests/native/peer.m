// Fake FL script for the native tests: finds the platform's virtual MIDI ports named $FLMODS_MIDI_NAME,
// sends script_ready and answers every request, hello and echo with their results, as the dev MIDI script in FL does.
// Usage: peer normal|late|split|twice|nohello|restart  (late: replies after 3 s; split: every message in 3
// packets; twice: script_ready again after 1 s, as when FL reloads the script; nohello: never answers hello;
// restart: never answers hello and starts again (script_ready) 0.5 s after getting it, as FL does after a load).
// Prints what it saw to stdout; exits by itself after 30 s.
#import <CoreMIDI/CoreMIDI.h>
#import <Foundation/Foundation.h>

#pragma clang diagnostic ignored "-Wdeprecated-declarations"  // MIDIPacketList API, as in the platform's bridge

static const uint8_t HEADER[] = {0xF0, 0x7D, 0x46, 0x4D};
static NSString *mode;
static MIDIPortRef outPort;
static MIDIEndpointRef scriptOutput;  // the platform's virtual destination
static NSMutableData *incoming;       // SysEx being reassembled

static void say(NSString *fmt, ...) NS_FORMAT_FUNCTION(1, 2);
static void say(NSString *fmt, ...) {
    va_list args;
    va_start(args, fmt);
    NSString *line = [[NSString alloc] initWithFormat:fmt arguments:args];
    va_end(args);
    printf("%s\n", line.UTF8String);
    fflush(stdout);
}

static NSData *encode(NSDictionary *msg) {
    NSData *json = [NSJSONSerialization dataWithJSONObject:msg
                                                   options:NSJSONWritingSortedKeys | NSJSONWritingWithoutEscapingSlashes
                                                     error:nil];
    NSString *text = [[NSString alloc] initWithData:json encoding:NSUTF8StringEncoding];
    NSMutableString *ascii = [NSMutableString new];
    for (NSUInteger i = 0; i < text.length; i++) {
        unichar c = [text characterAtIndex:i];
        if (c < 0x7F) [ascii appendFormat:@"%C", c];
        else [ascii appendFormat:@"\\u%04x", c];
    }
    NSMutableData *out = [NSMutableData dataWithBytes:HEADER length:sizeof HEADER];
    [out appendData:[ascii dataUsingEncoding:NSASCIIStringEncoding]];
    [out appendBytes:"\xF7" length:1];
    return out;
}

static void sendBytes(NSData *data) {
    NSUInteger parts = [mode isEqual:@"split"] ? 3 : 1, step = (data.length + parts - 1) / parts;
    for (NSUInteger off = 0; off < data.length; off += step) {
        uint64_t buf[256];
        MIDIPacketList *list = (MIDIPacketList *)buf;
        MIDIPacketListAdd(list, sizeof buf, MIDIPacketListInit(list), 0, MIN(step, data.length - off),
                          (const Byte *)data.bytes + off);
        MIDISend(outPort, scriptOutput, list);
    }
    if (parts > 1) say(@"split %lu bytes into %lu packets", (unsigned long)data.length, (unsigned long)parts);
}

static void handle(NSData *sysex) {
    const uint8_t *b = sysex.bytes;
    BOOL sevenBit = YES;
    for (NSUInteger i = sizeof HEADER; i + 1 < sysex.length; i++) sevenBit = sevenBit && b[i] < 0x80;
    NSData *json = [sysex subdataWithRange:NSMakeRange(sizeof HEADER, sysex.length - sizeof HEADER - 1)];
    NSString *raw = [[NSString alloc] initWithData:json encoding:NSASCIIStringEncoding] ?: @"";
    NSDictionary *msg = [NSJSONSerialization JSONObjectWithData:json options:0 error:nil];
    NSString *cmd = msg[@"cmd"];
    say(@"got %@ (%lu bytes)", cmd, (unsigned long)sysex.length);
    if (sevenBit && [raw containsString:@"\\u00fc"] && [raw containsString:@"\\ud83e\\udd41"]) say(@"ascii ok");
    if ([cmd isEqual:@"settings"]) {
        NSData *values = [NSJSONSerialization dataWithJSONObject:msg[@"values"] options:NSJSONWritingSortedKeys error:nil];
        say(@"settings %@", [[NSString alloc] initWithData:values encoding:NSUTF8StringEncoding]);
    }
    NSDictionary *result = [cmd isEqual:@"hello"]
        ? @{@"api": @42, @"mixer_tracks": @31, @"playlist_tracks": @500, @"name": msg[@"name"] ?: @""}
        : [cmd isEqual:@"echo"] ? @{@"pad": msg[@"pad"] ?: @""} : @{};
    NSData *reply = encode(@{@"id": msg[@"id"] ?: NSNull.null, @"ok": @YES, @"result": result});
    if ([mode isEqual:@"restart"] && [cmd isEqual:@"hello"]) {
        NSData *ready = encode(@{@"event": @"script_ready", @"api": @42, @"mixer_tracks": @31, @"playlist_tracks": @500});
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 2), dispatch_get_global_queue(0, 0), ^{ sendBytes(ready); });
        return;
    }
    if ([mode isEqual:@"nohello"] && [cmd isEqual:@"hello"]) return;
    if ([mode isEqual:@"late"])
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), dispatch_get_global_queue(0, 0), ^{ sendBytes(reply); });
    else
        sendBytes(reply);
}

static void receive(const MIDIPacketList *list) {
    const MIDIPacket *p = list->packet;
    for (UInt32 i = 0; i < list->numPackets; i++, p = MIDIPacketNext(p)) {
        for (UInt16 j = 0; j < p->length; j++) {
            uint8_t b = p->data[j];
            if (b == 0xF0) incoming = [NSMutableData new];
            [incoming appendBytes:&b length:1];
            if (b == 0xF7 && incoming) {
                handle(incoming);
                incoming = nil;
            }
        }
    }
}

static MIDIEndpointRef find(ItemCount (*count)(void), MIDIEndpointRef (*get)(ItemCount), NSString *name) {
    for (int tries = 0; tries < 500; tries++) {  // 10 s
        for (ItemCount i = 0; i < count(); i++) {
            CFStringRef n = NULL;
            MIDIObjectGetStringProperty(get(i), kMIDIPropertyName, &n);
            if (n && [(__bridge_transfer NSString *)n isEqualToString:name]) return get(i);
        }
        CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0, true);  // let CoreMIDI deliver setup changes
        usleep(20000);
    }
    return 0;
}

int main(int argc, const char **argv) {
    @autoreleasepool {
        mode = argc > 1 ? @(argv[1]) : @"normal";
        NSString *name = NSProcessInfo.processInfo.environment[@"FLMODS_MIDI_NAME"] ?: @"";
        if (![name hasPrefix:@"FL Mods Test"]) {
            say(@"refusing MIDI name \"%@\": tests use \"FL Mods Test ...\"", name);
            return 1;
        }
        MIDIClientRef client;
        MIDIClientCreate(CFSTR("FL Mods test peer"), NULL, NULL, &client);
        MIDIEndpointRef scriptInput = find(MIDIGetNumberOfSources, MIDIGetSource, name);
        scriptOutput = find(MIDIGetNumberOfDestinations, MIDIGetDestination, name);
        if (!scriptInput || !scriptOutput) {
            say(@"no MIDI ports named \"%@\"", name);
            return 1;
        }
        MIDIPortRef inPort;
        MIDIInputPortCreateWithBlock(client, CFSTR("in"), &inPort, ^(const MIDIPacketList *list, void *ref) { receive(list); });
        MIDIPortConnectSource(inPort, scriptInput, NULL);
        MIDIOutputPortCreate(client, CFSTR("out"), &outPort);
        say(@"connected to \"%@\"", name);
        NSData *ready = encode(@{@"event": @"script_ready", @"api": @42, @"mixer_tracks": @31, @"playlist_tracks": @500});
        sendBytes(ready);
        if ([mode isEqual:@"twice"]) {
            sleep(1);
            sendBytes(ready);
        }
        sleep(30);  // replies go out from CoreMIDI's thread
    }
    return 0;
}
