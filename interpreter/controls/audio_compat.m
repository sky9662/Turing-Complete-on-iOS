// SPDX-License-Identifier: GPL-3.0-only
// Copyright 2026 sky9662
// Ordinary signed compatibility code. A separately verified import binding
// selects this adapter; no dynamic interposition, JIT or permission changes.
#include "audio_pcm.h"
#include <dlfcn.h>
#include <pthread.h>
#include <stdio.h>
static TCBufferData nativeBufferData;
static pthread_once_t audioOnce = PTHREAD_ONCE_INIT;
static int enabled;
static void resolveAudio(void) {
    void *library = dlopen("/System/Library/Frameworks/OpenAL.framework/OpenAL", RTLD_NOW | RTLD_LOCAL);
    if (library) nativeBufferData = (TCBufferData)dlsym(library, "alBufferData");
    const char *option = getenv("TCI_AUDIO_COMPAT");
    enabled = !option || strcmp(option, "0") != 0;
    if (!nativeBufferData) { fputs("[TCAudio] native OpenAL unavailable\n", stderr); abort(); }
}
void alBufferData(unsigned buffer, int format, const void *data, int size, int frequency) {
    pthread_once(&audioOnce, resolveAudio);
    if (nativeBufferData == alBufferData) { fputs("[TCAudio] recursive native resolution rejected\n", stderr); abort(); }
    if (!enabled) { nativeBufferData(buffer, format, data, size, frequency); return; }
    if (tc_audio_forward(nativeBufferData, buffer, format, data, size, frequency))
        fputs("[TCAudio] one-Hz placeholder expanded to equal one-second 48-kHz PCM\n", stderr);
    // Native AL error state is left for the game's normal error handling.
}
