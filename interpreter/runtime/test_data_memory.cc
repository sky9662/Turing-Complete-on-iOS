#include "data_memory.h"
#include <array>
#include <cstdio>
#include <stdexcept>
#include <cstring>
static void check(bool v, const char *why) { if (!v) throw std::runtime_error(why); }
int main() {
 try {
    tci::DataMemory m;
    const uint64_t page = m.page_size(); check(page, "page size");
    std::array<uint64_t, 6> a{0, page * 4 - 1, 0, 0x1002, UINT64_MAX, 0};
    auto r=m.call(197,a.data()); check(!r.error, "reserve anonymous none");
    const uint64_t base=r.value; check(base % page == 0 && m.reserved_bytes()==page*4, "reservation alignment/rounding");
    auto protect=[&](uint64_t offset,uint64_t size,uint64_t prot) {
      std::array<uint64_t,6> b{base+offset,size,prot,0,0,0};return m.call(74,b.data());
    };
    check(!protect(page,page*2,3).error && m.accessible_bytes()==page*2,"interior RW");
    auto *bytes=reinterpret_cast<unsigned char *>(base+page);
    for (uint64_t i=0;i<page*2;++i) check(bytes[i]==0,"anonymous data not zeroed");
    std::memset(bytes,0xa5,page*2);
    check(!protect(page*2,page,1).error && m.accessible_bytes()==page*2,"overlap READ accounting");
    check(bytes[page]==0xa5,"permission change lost data");
    check(!protect(page,page,0).error && m.accessible_bytes()==page,"split NONE");
    check(!protect(page,page,3).error && m.accessible_bytes()==page*2,"restore RW");
    check(bytes[0]==0xa5,"NONE transition lost data");
    check(protect(page,page,4).error && protect(page,page,7).error,"executable protection allowed");
    check(protect(1,page,3).value==22 && protect(page*4,page,3).value==14,"alignment/bounds");
    check(protect(0,UINT64_MAX,3).error,"length overflow");
    std::array<uint64_t,6> free{base,page,0,0,0,0};
    check(m.call(73,free.data()).value==22,"partial unmap accepted");
    free[1]=page*4;check(!m.call(73,free.data()).error,"whole unmap");
    check(m.reserved_bytes()==0 && m.accessible_bytes()==0 && m.call(73,free.data()).error,"free ownership/accounting");
    check(m.call(74,free.data()).error,"unowned protect");
    for (unsigned field : {0u,3u,4u,5u}) {
      auto bad=a;bad[field]=field==3 ? 0x1012 : field==4 ? 0 : 1;
      check(m.call(197,bad.data()).error,"fixed/file/offset mapping allowed");
    }
    auto bad=a;bad[2]=4;check(m.call(197,bad.data()).value==13,"executable mmap allowed");
    bad=a;bad[1]=0;check(m.call(197,bad.data()).value==22,"empty map");
    bad=a;bad[1]=UINT64_MAX;check(m.call(197,bad.data()).value==22,"map overflow");
    bad=a;bad[1]=UINT64_C(17)<<30;check(m.call(197,bad.data()).value==12,"single reservation cap");
    bad=a;bad[1]=UINT64_C(257)<<20;bad[2]=3;check(m.call(197,bad.data()).value==12,"accessible cap");
    // Large virtual reservation, never read/touched. It is not physical RAM.
    a[1]=UINT64_C(8)<<30;r=m.call(197,a.data());check(!r.error,"large NONE reservation");
    const auto large=r.value;
    std::array<uint64_t,6> writable{large,UINT64_C(256)<<20,3,0,0,0};
    check(!m.call(74,writable.data()).error,"bounded accessible range");
    writable[0]+=page;check(m.call(74,writable.data()).value==12,"union accessible cap");
    writable={large,UINT64_C(8)<<30,0,0,0,0};check(!m.call(74,writable.data()).error && m.accessible_bytes()==0,"release accessible accounting");
    check(!m.call(73,writable.data()).error,"large whole unmap");
    check(!m.reserved_bytes(),"reservation leak");
    std::vector<uint64_t> parallel;
    for (unsigned i=0;i<6;++i) {
      auto reserve=m.call(197,a.data());check(!reserve.error,"concurrent sparse reserve");parallel.push_back(reserve.value);
      std::array<uint64_t,6> one{reserve.value,page,3,0,0,0};
      check(!m.call(74,one.data()).error,"concurrent page protection");
      *reinterpret_cast<uint64_t *>(reserve.value)=i+17;
    }
    check(m.reserved_bytes()==(UINT64_C(48)<<30) && m.accessible_bytes()==6*page,"virtual/access accounting mixed");
    for (unsigned i=0;i<parallel.size();++i) {
      check(*reinterpret_cast<uint64_t *>(parallel[i])==i+17,"concurrent reservations alias");
      std::array<uint64_t,6> drop{parallel[i],a[1],0,0,0,0};check(!m.call(73,drop.data()).error,"concurrent unmap");
    }
    parallel.clear();a[1]=page;
    for(unsigned i=0;i<16;++i) {r=m.call(197,a.data());check(!r.error,"small reservation count");parallel.push_back(r.value);}
    r=m.call(197,a.data());check(r.error && r.value==12 && std::strcmp(r.reason,"data_memory_reservation_limit")==0,"reservation count limit/reason");
    for(auto address:parallel) {std::array<uint64_t,6> drop{address,page,0,0,0,0};check(!m.call(73,drop.data()).error,"small reservation release");}
    check(m.reserved_bytes()==0 && m.accessible_bytes()==0,"concurrent accounting leak");
    for (uint64_t flags : {UINT64_C(0x1012),UINT64_C(0x1802)}) {bad=a;bad[3]=flags;check(m.call(197,bad.data()).error,"FIXED/JIT flags accepted");}
    std::puts("PASS: data-only mmap/protect/unmap, zeroed bytes, permissions, overlaps, ownership, errno, limits and 8-GiB untouched reservation");
    std::puts("PASS: six independent sparse reservations (48 GiB virtual, six accessible pages), no alias/leak, 16-map cap and truthful failure source");
    return 0;
 } catch(const std::exception &e) { std::fprintf(stderr,"FAIL: %s\n",e.what());return 1; }
}
