// SPDX-License-Identifier: GPL-3.0-only
// Copyright 2026 sky9662
#ifndef TC_AUDIO_PCM_H
#define TC_AUDIO_PCM_H
#include <stdlib.h>
#include <string.h>
typedef void (*TCBufferData)(unsigned, int, const void *, int, int);
#ifndef TC_AUDIO_ALLOC
#define TC_AUDIO_ALLOC malloc
#define TC_AUDIO_FREE free
#endif
// A constant one-frame, one-Hz unsigned sample lasts one second. Expanding it
// to 48,000 equal frames preserves duration and amplitude without interpolation.
// Only this exact placeholder is normalized; every other call is forwarded.
static int tc_audio_forward(TCBufferData native, unsigned buffer, int format,
                            const void *data, int size, int frequency) {
    if (format == 0x1100 && data && size == 1 && frequency == 1) {
        unsigned char *pcm = TC_AUDIO_ALLOC(48000);
        if (pcm) {
            memset(pcm, *(const unsigned char *)data, 48000);
            native(buffer, format, pcm, 48000, 48000);
            TC_AUDIO_FREE(pcm);
            return 1;
        }
    }
    native(buffer, format, data, size, frequency);
    return 0;
}
#endif
