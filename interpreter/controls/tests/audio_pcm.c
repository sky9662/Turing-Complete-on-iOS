// SPDX-License-Identifier: GPL-3.0-only
// Copyright 2026 sky9662
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
static int failAllocation, allocations, releases, calls, converted, expectedByte;
static const void *original;
static int expectedFormat, expectedSize, expectedFrequency;
static void *allocate(size_t size) { allocations++; return failAllocation ? NULL : malloc(size); }
static void release(void *pointer) { releases++; free(pointer); }
#define TC_AUDIO_ALLOC allocate
#define TC_AUDIO_FREE release
#include "../audio_pcm.h"
static void native(unsigned buffer, int format, const void *data, int size, int frequency) {
    calls++; assert(buffer == 19 && format == expectedFormat);
    if (converted) {
        assert(size == 48000 && frequency == 48000 && data != original);
        for (int i = 0; i < size; i++) assert(((const unsigned char *)data)[i] == expectedByte);
        assert((double)size / frequency == 1.0);
    } else assert(data == original && size == expectedSize && frequency == expectedFrequency);
}
static void forward(const void *data, int format, int size, int frequency, int shouldConvert) {
    original = data; expectedFormat = format; expectedSize = size; expectedFrequency = frequency;
    converted = shouldConvert; int previous = calls;
    assert(tc_audio_forward(native, 19, format, data, size, frequency) == shouldConvert);
    assert(calls == previous + 1);
}
int main(void) {
    for (int byte = 0; byte <= 255; byte++) {
        unsigned char value = (unsigned char)byte; expectedByte = byte;
        forward(&value, 0x1100, 1, 1, 1);
    }
    unsigned char bytes[4] = {0, 1, 2, 3};
    forward(bytes, 0x1103, 4, 48000, 0);
    forward(bytes, 0x1100, 2, 1, 0);
    forward(bytes, 0x1100, 1, 22050, 0);
    forward(NULL, 0x1100, 1, 1, 0);
    failAllocation = 1; forward(bytes, 0x1100, 1, 1, 0);
    assert(allocations == 257 && releases == 256 && calls == 261);
    puts("PASS: 256 PCM amplitudes/duration, native pass-through, null input and allocation-failure fallback; no AL error override");
}
