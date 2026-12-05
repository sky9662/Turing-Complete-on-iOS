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
typedef struct { const char* source; const char* destination; } TCPathMapping;
// Unsigned metadata conversion only: ordinary ARM64 macOS -> iOS17, bounded
// load-command padding, path/ID/rpath mapping and optional signed-host adapter
// dependency. Sections retain their addresses/content. Only unreferenced zero
// alignment bytes after the final LINKEDIT atom may be trimmed when removing
// a trailing signature; the result still needs normal signing/installation.
int TCRetagMachO(const uint8_t* input,size_t inputSize,
                const TCPathMapping* mappings,size_t mappingCount,
                const char* installID,const char* rpath,const char* dependency,
                uint8_t** output,size_t* outputSize);
// Retarget exactly one ordinary OpenAL _alBufferData import to the existing
// signed event adapter dependency. No instructions or load commands change.
int TCRetargetAudio(const uint8_t* input,size_t inputSize,
                    uint8_t** output,size_t* outputSize);
// Retarget the three existing ordinary UI API imports to the existing signed
// event adapter. Caller must establish its separately validated provider ABI.
// Both import tables agree; no instructions, dependencies or signatures change.
int TCRetargetImGui(const uint8_t* input,size_t inputSize,
                    uint8_t** output,size_t* outputSize);
// Bounded JSON metadata for an iOS image. exportsOnly permits inspecting a
// trusted bundled framework with legacy bindings; full reports require the
// validated chained/nlist tables. Reads bytes only, including signed images.
int TCMachOReport(const uint8_t* input,size_t inputSize,int exportsOnly,
                 uint8_t** output,size_t* outputSize);
#ifdef __cplusplus
}
#endif
#endif
