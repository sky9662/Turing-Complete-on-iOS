#include "bridge.h"
#include "../dispatch_fixture.h"
#include "../workload_fixture.h"
#include <cstdio>
#include <cstring>
#include <stdexcept>
#include <unistd.h>
#include <time.h>
#include <pthread.h>

extern "C" __attribute__((noinline, visibility("default"), noreturn))
void wrap_pthread_exit(void *value) { pthread_exit(value); }
extern "C" __attribute__((noinline, visibility("default")))
uint64_t wrap_clock_gettime() {
    timespec value{};
    if (clock_gettime(CLOCK_REALTIME, &value) != 0) std::abort();
    return static_cast<uint64_t>(value.tv_sec) * UINT64_C(1000000000) + value.tv_nsec;
}

extern "C" __attribute__((noinline, visibility("default")))
int wrap_nanosleep(uint32_t seconds, uint32_t nanoseconds) {
    const timespec requested {static_cast<time_t>(seconds), static_cast<long>(nanoseconds)};
    timespec remaining {};
    return nanosleep(&requested, &remaining);
}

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
        // Independently assembled A64: save FP/LR, zero seconds, BLR x4,
        // restore FP/LR and return. The target is static native code.
        const uint32_t sleep_words[] = {
            0xa9bf7bfdu, 0x910003fdu, 0x52800000u,
            0xd63f0080u, 0xa8c17bfdu, 0xd65f03c0u
        };
        const auto sleep_code = allocate(sizeof(sleep_words));
        std::memcpy(reinterpret_cast<void *>(sleep_code), sleep_words, sizeof(sleep_words));
        check(transition(sleep_code, sizeof(sleep_words), true), "sleep fixture seal");
        for (uint32_t nanoseconds : {0u, 1u, 1000000000u}) {
            const int expected = wrap_nanosleep(0, nanoseconds);
            TCIFrame callback{};
            callback.x[0] = sleep_code;
            callback.x[1] = nanoseconds;
            callback.x[4] = reinterpret_cast<uintptr_t>(&wrap_nanosleep);
            check(TCIEnter(&callback, TCIInvoke, 0) == 0, "known sleep callback rejected");
            check(static_cast<uint32_t>(callback.x[0]) == static_cast<uint32_t>(expected), "sleep callback result differs");
        }
        check(release(sleep_code, sizeof(sleep_words)), "sleep fixture free");
        std::puts("PASS: known BLR sleep callback, native result and invalid timespec");
        // Independent guest forwards its input to the exact native exit entry.
        // pthread_join must observe that value, and another bridge operation
        // after joining proves that the registry mutex was released.
        const uint32_t exit_words[] = {0xaa0103e0u, 0xd63f0080u, 0xd4400000u};
        const auto exit_code = allocate(sizeof(exit_words));
        std::memcpy(reinterpret_cast<void *>(exit_code), exit_words, sizeof(exit_words));
        check(transition(exit_code, sizeof(exit_words), true), "exit fixture seal");
        struct ExitContext { uintptr_t entry; bool returned = false; } context{exit_code};
        pthread_t worker;
        check(pthread_create(&worker, nullptr, [](void *argument) -> void * {
            auto &context = *static_cast<ExitContext *>(argument);
            TCIFrame frame{}; frame.x[0] = context.entry; frame.x[1] = 0x1234;
            frame.x[4] = reinterpret_cast<uintptr_t>(&wrap_pthread_exit);
            TCIEnter(&frame, TCIInvoke, 0);
            context.returned = true;
            return nullptr;
        }, &context) == 0, "exit worker create");
        void *exit_value = nullptr;
        check(pthread_join(worker, &exit_value) == 0, "exit worker join");
        check(exit_value == reinterpret_cast<void *>(0x1234) && !context.returned,
              "guest thread exit did not preserve value or returned");
        check(release(exit_code, sizeof(exit_words)), "thread exit retained registry lock/region");
        std::puts("PASS: known thread exit preserves join value, never returns, releases simulator and registry");
        const uint32_t clock_words[] = {0xa9bf7bfdu,0x910003fdu,0xd63f0080u,0xa8c17bfdu,0xd65f03c0u};
        const auto clock_code = allocate(sizeof(clock_words));
        std::memcpy(reinterpret_cast<void *>(clock_code), clock_words, sizeof(clock_words));
        check(transition(clock_code,sizeof(clock_words),true), "clock fixture seal");
        TCIFrame clock_frame{};clock_frame.x[0]=clock_code;
        clock_frame.x[4]=reinterpret_cast<uintptr_t>(&wrap_clock_gettime);
        const uint64_t before=wrap_clock_gettime();
        check(TCIEnter(&clock_frame,TCIInvoke,0)==0,"known realtime clock callback rejected");
        const uint64_t after=wrap_clock_gettime();
        check(clock_frame.x[0]>=before && clock_frame.x[0]<=after,"clock value/unit outside native realtime interval");
        clock_frame={};clock_frame.x[0]=clock_code;clock_frame.x[4]=reinterpret_cast<uintptr_t>(&wrap_clock_gettime)+4;
        check(TCIEnter(&clock_frame,TCIInvoke,0)!=0,"interior clock entry accepted");
        check(transition(clock_code,sizeof(clock_words),false),"clock branch fixture write");
        const uint32_t branch=0xd61f0080u;
        std::memcpy(reinterpret_cast<void *>(clock_code+8),&branch,sizeof(branch));
        check(transition(clock_code,sizeof(clock_words),true),"clock branch fixture seal");
        clock_frame={};clock_frame.x[0]=clock_code;clock_frame.x[4]=reinterpret_cast<uintptr_t>(&wrap_clock_gettime);
        check(TCIEnter(&clock_frame,TCIInvoke,0)!=0,"non-call clock transfer accepted");
        check(release(clock_code,sizeof(clock_words)),"clock fixture free");
        std::puts("PASS: realtime clock nanoseconds match native interval; interior entry and non-BLR rejected");
        // Independent A64: MOV x0,x7; SVC #128; RET. No game instruction input.
        const uint32_t memory_words[]={0xaa0703e0u,0xd4001001u,0xd65f03c0u};
        const auto memory_code=allocate(sizeof(memory_words));
        std::memcpy(reinterpret_cast<void *>(memory_code),memory_words,sizeof(memory_words));
        check(transition(memory_code,sizeof(memory_words),true),"memory fixture seal");
        auto memory_call=[&](uint64_t number,uint64_t address,uint64_t size,uint64_t prot,uint64_t flags=0,uint64_t fd=0) {
            TCIFrame f{};f.x[0]=memory_code;f.x[7]=address;f.x[1]=size;f.x[2]=prot;f.x[3]=flags;f.x[4]=fd;f.x[16]=number;
            f.nzcv=0x90000000;
            check(TCIEnter(&f,TCIInvoke,0)==0,"memory syscall fixture rejected");
            check((f.nzcv & ~UINT64_C(0x20000000))==0x90000000,"syscall changed N/Z/V flags");return f;
        };
        const auto page=static_cast<uint64_t>(sysconf(_SC_PAGESIZE));
        auto mf=memory_call(197,0,page,0,0x1002,UINT64_MAX);
        check(!(mf.nzcv&0x20000000) && mf.x[0]%page==0,"guest mmap result/carry");
        const auto data_base=mf.x[0];
        mf=memory_call(74,data_base,page,3);check(!mf.x[0] && !(mf.nzcv&0x20000000),"guest RW transition");
        // Independent STR X2,[X1]; LDR X0,[X1]; RET, plus a read-only entry.
        // Access through the actual simulator works for native and logical data.
        const uint32_t data_words[]={0xf9000022u,0xf9400020u,0xd65f03c0u};
        const auto data_code=allocate(sizeof(data_words));
        std::memcpy(reinterpret_cast<void *>(data_code),data_words,sizeof(data_words));
        check(transition(data_code,sizeof(data_words),true),"data access fixture seal");
        auto access_data=[&](bool write,uint64_t value) {
            TCIFrame f{};f.x[0]=data_code+(write?0:4);f.x[1]=data_base;f.x[2]=value;
            check(TCIEnter(&f,TCIInvoke,0)==0,"simulated data access rejected");return f.x[0];
        };
        check(access_data(false,0)==0,"guest map not zeroed");
        check(access_data(true,UINT64_C(0x123456789abcdef0))==UINT64_C(0x123456789abcdef0),"guest store/load");
        mf=memory_call(74,data_base,page,1);check(!mf.x[0] && access_data(false,0)==UINT64_C(0x123456789abcdef0),"guest read/data preservation");
#if defined(TCI_SPARSE_DATA_MEMORY)
        TCIFrame forbidden{};forbidden.x[0]=data_code;forbidden.x[1]=data_base;forbidden.x[2]=0;
        check(TCIEnter(&forbidden,TCIInvoke,0)!=0,"sparse write to read-only page accepted");
        check(access_data(false,0)==UINT64_C(0x123456789abcdef0),"sparse denied write changed data");
#endif
        mf=memory_call(74,data_base,page,7);check(mf.x[0]==13 && (mf.nzcv&0x20000000),"guest executable request errno/carry");
        mf=memory_call(74,memory_code,page,3);check(mf.x[0]!=0 && (mf.nzcv&0x20000000),"guest code mapping protection allowed");
        mf=memory_call(73,data_base,page,0);check(!mf.x[0] && !(mf.nzcv&0x20000000),"guest munmap");
        mf=memory_call(73,data_base,page,0);check(mf.x[0]==14 && (mf.nzcv&0x20000000),"guest stale range accepted");
#if defined(TCI_SPARSE_DATA_MEMORY)
        TCIFrame stale{};stale.x[0]=data_code+4;stale.x[1]=data_base;
        check(TCIEnter(&stale,TCIInvoke,0)!=0,"sparse stale read accepted");
        uint64_t native_value=0;
        TCIFrame native{};native.x[0]=data_code;native.x[1]=reinterpret_cast<uintptr_t>(&native_value);native.x[2]=23;
        check(TCIEnter(&native,TCIInvoke,0)==0 && native_value==23 && native.x[0]==23,"native memory fallback after sparse fault failed");
#endif
        check(release(data_code,sizeof(data_words)),"data access fixture code free");
        TCIFrame unknown{};unknown.x[0]=memory_code;unknown.x[16]=42;
        check(TCIEnter(&unknown,TCIInvoke,0)!=0,"arbitrary SVC accepted");
        check(release(memory_code,sizeof(memory_words)),"memory fixture code free");
        std::puts("PASS: interpreted Darwin data-memory results, error carry/NZV, real contents, permissions and unknown SVC rejection");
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
