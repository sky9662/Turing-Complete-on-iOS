// SPDX-License-Identifier: GPL-3.0-only
// Copyright 2026 sky9662. Own-app opt-in diagnostics, never persisted per frame.
#ifndef TC_IMGUI_MODAL_STATUS_H
#define TC_IMGUI_MODAL_STATUS_H
#include <stddef.h>
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
enum { TC_IMGUI_WINDOW_LIMIT = 32, TC_IMGUI_NAME_LIMIT = 256 };
typedef struct {
    char name[TC_IMGUI_NAME_LIMIT];
    float x, y, width, height;
    float work_x, work_y, work_width, work_height;
    int32_t frame, flags, popup;
    uint64_t relocations;
} TCImGuiWindowRecord;
// Reads only this thread's bounded adapter cache. Does not load a library,
// inspect arbitrary memory, create a context, write files or change game state.
size_t TCImGuiCopyWindowSnapshot(TCImGuiWindowRecord *records, size_t capacity,
                               int32_t *frame, uint64_t *relocations);
void TCImGuiWriteStatus(void);
#ifdef __cplusplus
}
#endif
#endif
