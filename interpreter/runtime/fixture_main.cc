#include "../dispatch_fixture.h"
#include "../workload_fixture.h"
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <pthread.h>
#include <time.h>
#include <dlfcn.h>

extern "C" {
void *c_get_memory(size_t);
void *c_get_persistent_memory(size_t);
void c_set_protection(void *, size_t, int);
uint64_t c_jit(const void *, uint64_t *, uint64_t, uint64_t, uint64_t);
int c_free_memory(void *, size_t);
int fixture_stack_size(pthread_attr_t *);
}
extern "C" __attribute__((noinline, visibility("default"), noreturn))
void wrap_pthread_exit(void *value) { pthread_exit(value); }
extern "C" __attribute__((noinline, visibility("default")))
uint64_t wrap_clock_gettime() {
    timespec value{};
    if (clock_gettime(CLOCK_REALTIME,&value)!=0) std::abort();
    return static_cast<uint64_t>(value.tv_sec)*UINT64_C(1000000000)+value.tv_nsec;
}
static unsigned bootCalls;
static bool mainEntered;
extern "C" __attribute__((visibility("default"))) int TCCloudBootstrap() {
    if(mainEntered || bootCalls) std::abort();
    if(std::getenv("TC_BOOTSTRAP_REJECT"))return 1;
    bootCalls++;return 0;
}
int main(int argc,char **argv,char **envp) {
    if(bootCalls!=1 || mainEntered || argc<1 || !argv || !argv[0] || !envp) return 1;
    mainEntered=true;
    std::puts("PASS: statically signed bootstrap precedes original main and preserves its argument ABI");
    // A real pre-existing dlsym import exercises the adapter rename collision.
    // Both the original import and renamed legacy slot must remain valid.
    if (dlsym(RTLD_DEFAULT,"TCIEnter")==nullptr) return 1;
    pthread_attr_t attributes;
    size_t stack_size = 0;
    if (pthread_attr_init(&attributes) != 0) return 1;
    const int status = fixture_stack_size(&attributes);
    const int query = pthread_attr_getstacksize(&attributes, &stack_size);
    pthread_attr_destroy(&attributes);
    if (status != 0 || query != 0 || stack_size != 0x200000) {
        std::fputs("FAIL: page-aligned native thread stack request\n", stderr); return 1;
    }
    std::puts("PASS: page-aligned native thread stack request");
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
    const uint32_t clock_words[] = {0xa9bf7bfdu,0x910003fdu,0xd63f0080u,0xa8c17bfdu,0xd65f03c0u};
    void *clock_code = c_get_memory(sizeof(clock_words));
    if (!clock_code) return 1;
    std::memcpy(clock_code,clock_words,sizeof(clock_words));
    c_set_protection(clock_code,sizeof(clock_words),1);
    const uint64_t before = wrap_clock_gettime();
    const uint64_t observed = c_jit(clock_code,nullptr,0,0,reinterpret_cast<uintptr_t>(&wrap_clock_gettime));
    const uint64_t after = wrap_clock_gettime();
    if (observed<before || observed>after || c_free_memory(clock_code,sizeof(clock_words))!=0) return 1;
    std::puts("PASS: rewritten static adapter -> realtime clock nanoseconds match native interval");
    const uint32_t exit_words[] = {0xaa0103e0u, 0xd63f0080u, 0xd4400000u};
    void *exit_code = c_get_memory(sizeof(exit_words));
    if (!exit_code) return 1;
    std::memcpy(exit_code, exit_words, sizeof(exit_words));
    c_set_protection(exit_code, sizeof(exit_words), 1);
    struct ExitContext { const void *code; bool returned = false; } context{exit_code};
    pthread_t worker;
    if (pthread_create(&worker, nullptr, [](void *argument) -> void * {
        auto &context = *static_cast<ExitContext *>(argument);
        c_jit(context.code, reinterpret_cast<uint64_t *>(0x5678), 0, 0,
              reinterpret_cast<uintptr_t>(&wrap_pthread_exit));
        context.returned = true;
        return nullptr;
    }, &context) != 0) return 1;
    void *exit_value = nullptr;
    if (pthread_join(worker, &exit_value) != 0 || context.returned ||
        exit_value != reinterpret_cast<void *>(0x5678) ||
        c_free_memory(exit_code, sizeof(exit_words)) != 0) return 1;
    std::puts("PASS: rewritten static adapter -> framework -> pthread_exit, join value and registry cleanup");
    void *persistent = c_get_persistent_memory(64);
    if (!persistent || c_get_persistent_memory(64) != persistent) return 1;
    std::puts("PASS: rewritten ARM64 Mach-O fixture -> real framework -> 36 VIXL/oracle calls, offset entries, native ABI and allocator lifecycle");
    return 0;
}
