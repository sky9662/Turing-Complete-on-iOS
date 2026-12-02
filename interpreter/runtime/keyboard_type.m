#include <stdint.h>

// Matches the virtual ANSI layout supplied by diagnostics/keyboard.m.
// 40 is the ANSI keyboard type returned by LMGetKbdType for generic ANSI
// keyboards (also used by Mozilla's Cocoa keyboard implementation).
__attribute__((visibility("default"))) uint8_t LMGetKbdType(void) { return 40; }
