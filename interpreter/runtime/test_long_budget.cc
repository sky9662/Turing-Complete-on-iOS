// Independently authored finite workload. No game code, inputs or callbacks.
#include "bridge.h"
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <stdexcept>

static void check(bool ok,const char *message) {
    if(!ok)throw std::runtime_error(message);
}
int main() {
    // mov x1,0; movz/movk x2,40000000; add x1,1; subs x2,1;
    // b.ne back two words; mov x0,x1; ret. Exactly 120000005 dispatches.
    // All words are verified from the accompanying independent assembly in CI.
    constexpr uint32_t words[]={0xd2800001,0xd28b4002,0xf2a04c42,0x91000421,
                               0xf1000442,0x54ffffc1,0xaa0103e0,0xd65f03c0};
    TCIFrame allocated{};allocated.x[0]=sizeof(words);
    check(TCIEnter(&allocated,TCIAllocate,0)==0,"allocate finite fixture");
    const auto address=allocated.x[0];
    std::memcpy(reinterpret_cast<void *>(address),words,sizeof(words));
    TCIFrame sealed{};sealed.x[0]=address;sealed.x[1]=sizeof(words);sealed.x[2]=1;
    check(TCIEnter(&sealed,TCITransition,0)==0,"seal finite fixture");
    TCIFrame run{};run.x[0]=address;
    check(TCIEnter(&run,TCIInvoke,0)==0,"finite 120M-dispatch fixture rejected");
    check(run.x[0]==UINT64_C(40000000),"finite counter differs from arithmetic oracle");
    TCIFrame freed{};freed.x[0]=address;freed.x[1]=sizeof(words);
    check(TCIEnter(&freed,TCIFree,0)==0,"free finite fixture");
    std::puts("PASS: finite 120000005-dispatch production-budget workload returns 40000000; original small-budget infinite-loop test remains separate");
}
