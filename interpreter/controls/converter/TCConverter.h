// SPDX-License-Identifier: GPL-3.0-only
// Copyright 2026 sky9662
#ifndef TC_CONVERTER_H
#define TC_CONVERTER_H
#include <stdint.h>
#include <stddef.h>
#ifdef __cplusplus
extern "C" {
#endif
// Known unencrypted thin ARM64 chained-fixup input, plus the independently
// assembled bundled trampoline. Output is unsigned data needing normal signing.
// Returns 0 success, 1 unsupported/invalid, 2 allocation failure. Outputs are
// cleared on failure. No downloaded code is loaded or executed by this API.
int TCPrepareMachO(const uint8_t* input,size_t inputSize,
                  const uint8_t* adapter,size_t adapterSize,
                  uint8_t** output,size_t* outputSize);
void TCConverterFree(void* value);
#ifdef __cplusplus
}
#endif
#endif
