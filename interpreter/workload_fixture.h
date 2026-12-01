#ifndef TC_WORKLOAD_FIXTURE_H
#define TC_WORKLOAD_FIXTURE_H

#include <array>
#include <cstddef>
#include <cstdint>

// Kept byte-identical to workload.s by verify_workload.py. These are fixed
// project-authored instructions, never loaded from a game or external file.
alignas(4) static constexpr uint32_t tc_workload_words[] = {
    0xb4000261, 0xb4000242, 0xaa0003e4, 0xaa0103e5, 0xf9400086,
    0xca0300c6, 0xb10004c6, 0x54000062, 0xca4644c6, 0x14000002,
    0xaa2603e6, 0x9b037cc6, 0xf9000086, 0xca060063, 0x91002084,
    0xf10004a5, 0x54fffe81, 0xf1000442, 0x54fffe01, 0xaa0303e0,
    0xd65f03c0
};

constexpr size_t tc_workload_cells = 256;
constexpr uint64_t tc_workload_rounds = 64;
constexpr size_t tc_workload_calls = 16;
using TCWorkloadData = std::array<uint64_t, tc_workload_cells + 2>;

static inline TCWorkloadData tc_workload_input(uint64_t seed) {
    TCWorkloadData data;
    for (size_t i = 0; i < data.size(); ++i) {
        data[i] = UINT64_C(0x9e3779b97f4a7c15) * (i + 1) ^ seed;
    }
    // First active cell must take the ADDS carry branch for every seed.
    data[1] = ~seed;
    return data;
}

// Unsigned arithmetic specifies modulo 2^64 independently of NZCV/assembly.
static inline uint64_t tc_workload_oracle(uint64_t *data, size_t count,
                                          uint64_t rounds, uint64_t seed) {
    for (uint64_t round = 0; round < rounds; ++round) {
        for (size_t i = 0; i < count; ++i) {
            const uint64_t before = data[i] ^ seed;
            uint64_t value = before + 1;
            if (before == UINT64_MAX) value = ~value;
            else value ^= value >> 17;
            value *= seed;
            data[i] = value;
            seed ^= value;
        }
    }
    return seed;
}

#endif
