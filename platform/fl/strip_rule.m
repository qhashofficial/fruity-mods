// Holds the one track-to-strip rule a mod registers (strip_rule.h).
#import "strip_rule.h"

static int (^gStripResolver)(int track);

void FLMTrackStripSetResolver(int (^resolver)(int track)) { gStripResolver = resolver; }

int FLMTrackStripResolve(int track) { return gStripResolver ? gStripResolver(track) : -1; }

BOOL FLMTrackStripHasResolver(void) { return gStripResolver != nil; }
