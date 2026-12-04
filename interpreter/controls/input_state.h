// SPDX-License-Identifier: GPL-3.0-only
// Copyright 2026 sky9662
#ifndef TC_INPUT_STATE_H
#define TC_INPUT_STATE_H
#include <stdint.h>
#include <stddef.h>
typedef struct { uint8_t keys[256], mouse[3]; } TCInputState;
// Returns whether the shared native input needs an edge. Up on an input which
// is not held is ignored; overlapping sources release only on the final up.
static inline int tcInputChange(uint8_t *counts, size_t length, int index, int down) {
    if (index < 0 || (size_t)index >= length) return 0;
    uint8_t before = counts[index];
    if (down) {
        if (before == UINT8_MAX) return 0;
        ++counts[index]; return before == 0;
    }
    if (!before) return 0;
    --counts[index]; return counts[index] == 0;
}
static inline unsigned long tcInputModifiers(const TCInputState *state) {
    const uint8_t *keys = state->keys;
    unsigned long flags = 0;
    if (keys[0x10] || keys[0xa0] || keys[0xa1]) flags |= 1ul << 17;
    if (keys[0x11] || keys[0xa2] || keys[0xa3]) flags |= 1ul << 18;
    if (keys[0x12] || keys[0xa4] || keys[0xa5]) flags |= 1ul << 19;
    if (keys[0x5b] || keys[0x5c]) flags |= 1ul << 20;
    return flags;
}
#endif
