// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright 2026 sky9662. Madeira Converter Exception: LICENSE-EXCEPTION.md.
#ifndef TC_STEAM_CHUNK_BRIDGE_H
#define TC_STEAM_CHUNK_BRIDGE_H
#include <stddef.h>
#include <stdint.h>
#include "SecureInstallTree.h"
// Output is usable only on success. No filesystem, network or process exits.
int TCSteamChunkDecode(const uint8_t *input, size_t input_size,
                       uint8_t *output, size_t expected_size);
uint32_t TCSteamChunkAdler(const uint8_t *input, size_t size);
#endif
