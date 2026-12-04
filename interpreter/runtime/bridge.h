#ifndef TCI_BRIDGE_H
#define TCI_BRIDGE_H
#include <stddef.h>
#include <stdint.h>

// Saved native entry state. The statically linked adapter preserves the host
// stack/LR while VIXL uses its own guest stack and return sentinel.
typedef struct {
    uint64_t x[31];
    uint64_t nzcv;
    unsigned char q[32][16];
    uint64_t fpcr, fpsr, original_sp, reserved;
} TCIFrame;

enum TCIOperation { TCIAllocate, TCIPersistent, TCITransition, TCIInvoke, TCIFree, TCIBootstrap };
#ifdef __cplusplus
extern "C" {
#endif
// Trusted application-generated code only. No guest-memory sandbox is implied.
// On error, the native adapter terminates rather than returning partial state.
int TCIEnter(TCIFrame *frame, uint32_t operation, uint64_t owner);
#ifdef __cplusplus
}
static_assert(sizeof(TCIFrame) == 800, "adapter frame size");
static_assert(offsetof(TCIFrame, nzcv) == 248 && offsetof(TCIFrame, q) == 256, "adapter offsets");
static_assert(offsetof(TCIFrame, original_sp) == 784, "adapter SP offset");
#endif
#endif
