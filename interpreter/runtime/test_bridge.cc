#include "bridge.h"
#include "../dispatch_fixture.h"
#include "../workload_fixture.h"
#include <cstdio>
#include <cstring>
#include <stdexcept>
#include <unistd.h>

static void check(bool value, const char *message) { if (!value) throw std::runtime_error(message); }
static uintptr_t allocate(size_t size, uint32_t op = TCIAllocate, uint64_t owner = 0) {
    TCIFrame frame{}; frame.x[0] = size;
    check(TCIEnter(&frame, op, owner) == 0, "allocate");
    return frame.x[0];
}
static bool transition(uintptr_t address, size_t size, bool sealed) {
    TCIFrame frame{}; frame.x[0] = address; frame.x[1] = size; frame.x[2] = sealed;
    return TCIEnter(&frame, TCITransition, 0) == 0;
}
static bool release(uintptr_t address, size_t size) {
    TCIFrame frame{}; frame.x[0] = address; frame.x[1] = size;
    return TCIEnter(&frame, TCIFree, 0) == 0;
}
int main() {
    try {
        constexpr size_t prefix = 16, bytes = sizeof(tc_dispatch_words), size = prefix + bytes;
        const auto base = allocate(size), code = base + prefix;
        check(base % static_cast<uintptr_t>(sysconf(_SC_PAGESIZE)) == 0, "mmap-style page alignment missing");
        std::memcpy(reinterpret_cast<void *>(code), tc_dispatch_words, bytes);
        TCIFrame invalid{}; invalid.x[0] = code;
        check(TCIEnter(&invalid, TCIInvoke, 0) != 0, "unsealed invoke accepted");
        check(!transition(code, 3, true) && !transition(base + size, 4, true), "bad range accepted");
        check(transition(code, bytes, true), "seal");
        for (size_t count : {size_t(0), size_t(1), tc_workload_cells}) {
            for (uint64_t rounds : {UINT64_C(0), UINT64_C(1), UINT64_C(17)}) {
                for (uint64_t seed : {UINT64_C(0), UINT64_C(1), UINT64_MAX, UINT64_C(0x123456789abcdef)}) {
                    auto data = tc_workload_input(seed), expected = data;
                    const auto sum = tc_workload_oracle(expected.data() + 1, count, rounds, seed);
                    TCIFrame frame{};
                    frame.x[0] = code; frame.x[1] = reinterpret_cast<uintptr_t>(data.data() + 1);
                    frame.x[2] = count; frame.x[3] = rounds; frame.x[4] = seed;
                    for (unsigned reg = 18; reg < 31; ++reg) frame.x[reg] = 0x98760000 + reg;
                    std::memset(frame.q, 0x3c, sizeof(frame.q));
                    frame.original_sp = 0x100000;
                    check(TCIEnter(&frame, TCIInvoke, 0) == 0, "invoke");
                    check(frame.x[0] == sum && data == expected, "oracle mismatch");
                    check(frame.x[30] == 0x9876001e && frame.original_sp == 0x100000, "host LR/SP changed");
                    for (unsigned reg = 18; reg < 30; ++reg) check(frame.x[reg] == 0x98760000 + reg, "callee register changed");
                    for (const auto &q : frame.q) for (auto byte : q) check(byte == 0x3c, "vector register changed");
                }
            }
        }
        check(transition(code, bytes, false), "write transition");
        invalid = {}; invalid.x[0] = code;
        check(TCIEnter(&invalid, TCIInvoke, 0) != 0, "writing arena invoked");
        check(!release(base, size - 1) && release(base, size), "free size validation");
        check(TCIEnter(&invalid, TCIInvoke, 0) != 0 && !release(base, size), "freed arena accepted");
        const auto tests = allocate(8);
        std::puts("PASS: 36 runtime offset-entry oracle calls and normal region lifecycle");
        std::fflush(stdout);
        for (uint32_t word : {0xd61f0020u, 0xd4400000u, 0x00000000u, 0xd2800013u, 0x14000000u}) {
            std::printf("Checking independent negative fixture %08x\n", word);
            std::fflush(stdout);
            uint32_t words[2] = {word, 0xd65f03c0u};
            check(transition(tests, 8, false), "invalid fixture write");
            std::memcpy(reinterpret_cast<void *>(tests), words, sizeof(words));
            check(transition(tests, 8, true), "invalid fixture seal");
            TCIFrame frame{}; frame.x[0] = tests; frame.x[1] = 0x1000; frame.x[19] = 9;
            check(TCIEnter(&frame, TCIInvoke, 0) != 0, "external/system/unknown/callee/budget failure accepted");
        }
        check(release(tests, 8), "negative fixture free");
        const auto p = allocate(64, TCIPersistent, 1);
        check(allocate(64, TCIPersistent, 1) == p, "persistent identity changed");
        check(allocate(64, TCIPersistent, 2) != p && !release(p, 64), "persistent owner/lifetime");
        TCIFrame frame{}; frame.x[0] = 32;
        check(TCIEnter(&frame, TCIPersistent, 1) != 0, "persistent size change accepted");
        frame = {}; frame.x[0] = UINT64_MAX;
        check(TCIEnter(&frame, TCIAllocate, 0) != 0, "allocation overflow accepted");
        frame = {};
        check(TCIEnter(&frame, TCIAllocate, 0) != 0 && TCIEnter(&frame, 99, 0) != 0 && TCIEnter(nullptr, 0, 0) != 0, "invalid request accepted");
        std::puts("PASS: runtime bridge 36 offset-entry oracle cases, register/vector/LR/SP state, lifecycle, ownership, external/system/unknown transfers and instruction budget");
        return 0;
    } catch (const std::exception &error) { std::fprintf(stderr, "FAIL: %s\n", error.what()); return 1; }
}
