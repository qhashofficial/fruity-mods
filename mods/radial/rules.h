// The ring's pure decisions besides its geometry: what a key does while it is open, and the lines of a tool's name.
#ifndef FMRADIAL_RULES_H
#define FMRADIAL_RULES_H

/// What a key does while the ring is open. Pass: the ring stays open and the key goes on to FL; Close: the ring closes
/// and the key goes on; CloseSwallow: the ring closes and the key goes no further.
typedef enum { FMRadialKeyPass, FMRadialKeyClose, FMRadialKeyCloseSwallow } FMRadialKeyAction;
/// A key pressed while the ring is open: Esc (key code 53) closes it and goes no further (FL's own Esc would close the
/// editor); another key closes it and goes on to FL; a repeat (a key held since before the ring opened, such as the
/// shortcut that opened it) changes nothing.
FMRadialKeyAction FMRadialKeyDown(int keyCode, int repeat);

/// The name in the ring's center on one line, or on two split at its first space when it is longer than `fit`
/// characters. Returns the number of lines (line2 is empty for one); 0, writing nothing, when `capacity` is under 1.
int FMRadialNameLines(const char *name, int fit, char *line1, char *line2, int capacity);

#endif
