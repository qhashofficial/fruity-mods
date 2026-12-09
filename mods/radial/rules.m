// The ring's key and name rules (rules.h): which key closes the ring and whether FL still gets it, and how a tool's
// name splits over the center's two lines.
#import "rules.h"
#import <stdio.h>
#import <string.h>

FMRadialKeyAction FMRadialKeyDown(int keyCode, int repeat) {
    if (repeat) return FMRadialKeyPass;
    return keyCode == 53 ? FMRadialKeyCloseSwallow : FMRadialKeyClose;
}

int FMRadialNameLines(const char *name, int fit, char *line1, char *line2, int capacity) {
    const char *space = name ? strchr(name, ' ') : NULL;
    int n = name ? (int)strlen(name) : 0, two = space && n > fit, cut = two ? (int)(space - name) : n;
    if (capacity < 1) return 0;
    snprintf(line1, (size_t)capacity, "%.*s", cut, name ? name : "");
    snprintf(line2, (size_t)capacity, "%s", two ? space + 1 : "");
    return two ? 2 : 1;
}
