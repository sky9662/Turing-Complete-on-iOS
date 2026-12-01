#include "../dispatch_fixture.h"
#include "../workload_fixture.h"
#include <cstdio>
#include <cstring>

extern "C" {
void *c_get_memory(size_t);
void *c_get_persistent_memory(size_t);
void c_set_protection(void *, size_t, int);
uint64_t c_jit(const void *, uint64_t *, uint64_t, uint64_t, uint64_t);
int c_free_memory(void *, size_t);
}
int main() {
    constexpr size_t prefix = 16, bytes = sizeof(tc_dispatch_words), size = prefix + bytes;
    void *allocation = c_get_memory(size);
    if (!allocation) { std::fputs("FAIL: native fixture bridge not connected\n", stderr); return 1; }
    auto *code = static_cast<unsigned char *>(allocation) + prefix;
    std::memcpy(code, tc_dispatch_words, bytes);
    c_set_protection(code, bytes, 1);
    for (size_t count : {size_t(0), size_t(1), tc_workload_cells}) {
        for (uint64_t rounds : {UINT64_C(0), UINT64_C(1), UINT64_C(17)}) {
            for (uint64_t seed : {UINT64_C(0), UINT64_C(1), UINT64_MAX, UINT64_C(0x123456789abcdef)}) {
                auto actual = tc_workload_input(seed), expected = actual;
                const auto sum = tc_workload_oracle(expected.data() + 1, count, rounds, seed);
                if (c_jit(code, actual.data() + 1, count, rounds, seed) != sum || actual != expected) {
                    std::fputs("FAIL: rewritten native dispatch differs from oracle\n", stderr); return 1;
                }
            }
        }
    }
    if (c_free_memory(allocation, size) != 0) return 1;
    void *persistent = c_get_persistent_memory(64);
    if (!persistent || c_get_persistent_memory(64) != persistent) return 1;
    std::puts("PASS: rewritten ARM64 Mach-O fixture -> real framework -> 36 VIXL/oracle calls, offset entries, native ABI and allocator lifecycle");
    return 0;
}
