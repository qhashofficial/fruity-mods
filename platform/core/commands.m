// The command registry (commands.h): names to their hints and blocks, in registration order.
#import "commands.h"
#import "keys.h"
#import "log.h"

static NSMutableArray<NSString *> *gNames;
static NSMutableDictionary<NSString *, NSArray *> *gCommands;  // name -> @[hint, run]

void FLMCommandRegister(NSString *name, NSString *hint, void (^run)(int track)) {
    if (!gNames) {
        gNames = [NSMutableArray array];
        gCommands = [NSMutableDictionary dictionary];
        FLMKeysStart();
    }
    if (!gCommands[name]) [gNames addObject:name];
    gCommands[name] = @[hint ?: @"", [run copy]];
}

BOOL FLMCommandRun(NSString *name, int track) {
    void (^run)(int) = gCommands[name].lastObject;
    if (!run) {
        FLMLog(@"command %@: not registered", name);
        return NO;
    }
    run(track);
    return YES;
}

NSString *FLMCommandHint(NSString *name) { return gCommands[name].firstObject ?: @""; }

NSArray<NSString *> *FLMCommandNames(void) { return [gNames copy] ?: @[]; }

void FLMCommandRemove(NSString *name) {
    if (!gCommands[name]) return;
    [gNames removeObject:name];
    gCommands[name] = nil;
}
