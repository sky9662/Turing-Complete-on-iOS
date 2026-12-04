// SPDX-License-Identifier: GPL-3.0-only
// Copyright 2026 sky9662
#include "../input_state.h"
#include <assert.h>
#include <stdio.h>
int main(void) {
    TCInputState state = {0};
    assert(!tcInputChange(state.keys, 256, -1, 1));
    assert(!tcInputChange(state.keys, 256, 256, 1));
    assert(!tcInputChange(state.mouse, 3, 3, 1));
    assert(!tcInputChange(state.keys, 256, 0x11, 0));
    assert(tcInputChange(state.keys, 256, 0x11, 1));
    assert(!tcInputChange(state.keys, 256, 0x11, 1));
    assert(tcInputModifiers(&state) == (1ul << 18));
    assert(!tcInputChange(state.keys, 256, 0x11, 0));
    assert(tcInputModifiers(&state) == (1ul << 18));
    assert(tcInputChange(state.keys, 256, 0x11, 0));
    assert(tcInputModifiers(&state) == 0);
    assert(!tcInputChange(state.keys, 256, 0x11, 0));
    // General and side-specific modifier bindings can overlap as separate keys.
    assert(tcInputChange(state.keys, 256, 0x10, 1));
    assert(tcInputChange(state.keys, 256, 0xa1, 1));
    assert(tcInputChange(state.keys, 256, 0x10, 0));
    assert(tcInputModifiers(&state) == (1ul << 17));
    assert(tcInputChange(state.keys, 256, 0xa1, 0));
    assert(tcInputModifiers(&state) == 0);
    // All 64 latch controls plus the pad's drag may hold the same mouse input.
    unsigned down_edges=0, up_edges=0;
    for (int i=0; i<65; ++i) down_edges += tcInputChange(state.mouse, 3, 0, 1);
    assert(down_edges == 1 && state.mouse[0] == 65);
    for (int i=0; i<64; ++i) up_edges += tcInputChange(state.mouse, 3, 0, 0);
    assert(up_edges == 0 && state.mouse[0] == 1);
    assert(tcInputChange(state.mouse, 3, 0, 0));
    assert(!tcInputChange(state.mouse, 3, 0, 0));
    assert(tcInputChange(state.mouse, 3, 1, 1));
    assert(state.mouse[0] == 0 && state.mouse[1] == 1);
    assert(tcInputChange(state.mouse, 3, 1, 0));
    assert(tcInputChange(state.mouse,3,2,1));
    assert(!tcInputChange(state.mouse,3,2,1));
    assert(!tcInputChange(state.mouse,3,2,0));
    assert(state.mouse[2] == 1 && state.mouse[0] == 0 && state.mouse[1] == 0);
    assert(tcInputChange(state.mouse,3,2,0));
    assert(!tcInputChange(state.mouse,3,2,0));
    puts("PASS: overlapping keys/buttons, modifier aliases, unmatched releases, 64 latches plus trackpad drag");
}
