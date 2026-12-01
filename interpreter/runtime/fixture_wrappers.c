#include <stddef.h>
#include <stdint.h>
#include <pthread.h>
#include <stdlib.h>

// Independently authored link/rewriter fixture. Never used as a platform API
// shim: the patched executable must call the real interpreter bridge.
__attribute__((noinline)) void *c_get_memory(size_t n) { if (!n) exit(77); return 0; }
__attribute__((noinline)) void *c_get_persistent_memory(size_t n) { (void)n; return 0; }
__attribute__((noinline)) void c_set_protection(void *p, size_t n, int sealed) {
    (void)p; (void)n; pthread_jit_write_protect_np(sealed);
}
__attribute__((noinline)) uint64_t c_jit(const void *p, uint64_t *data, uint64_t n, uint64_t rounds, uint64_t seed) {
    (void)p; (void)data; (void)n; (void)rounds; (void)seed; return 0;
}
__attribute__((noinline)) int c_free_memory(void *p, size_t n) { (void)p; (void)n; return -1; }
