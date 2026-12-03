#include "sparse_data_memory.h"
#include <array>
#include <cstdio>
#include <stdexcept>
#include <vector>
static void check(bool b,const char *s){if(!b)throw std::runtime_error(s);}
int main(){try{
 const auto page=tci::DataMemory::page_size();tci::DataMemory m(page*12);
 auto call=[&](uint64_t n,uint64_t a,uint64_t size,uint64_t prot=0){
  const uint64_t x[6]={a,size,prot,n==197?UINT64_C(0x1002):0,UINT64_MAX,0};return m.call(n,x);
 };
 std::vector<uint64_t> bases;
 for(unsigned i=0;i<6;++i){
  auto r=call(197,0,UINT64_C(8)<<30);check(!r.error,"logical sparse reserve");bases.push_back(r.value);
  check(!call(74,r.value,page,3).error,"first page permission");uint64_t value=0;
  check(m.access(r.value,&value,8,0)==1 && value==0,"anonymous zero data");value=i+71;
  check(m.access(r.value,&value,8,1)==1,"write first page");
 }
 check(m.reserved_bytes()==(UINT64_C(48)<<30) && m.backed_bytes()==6*page && m.accessible_bytes()==6*page,"virtual and backing accounting");
 for(unsigned i=0;i<6;++i){uint64_t value=0;check(m.access(bases[i],&value,8,0)==1 && value==i+71,"distinct logical regions alias");}
 const auto far=bases[0]+(UINT64_C(4)<<30);check(!call(74,far,page,3).error,"distant logical page");
 uint64_t marker=UINT64_C(0x9182736455aabbcc),value=0;
 check(m.access(far,&marker,8,1)==1 && m.access(far,&value,8,0)==1 && value==marker,"distant page data");
 check(!call(74,bases[0]+page,page,3).error,"cross-page second page");
 check(m.access(bases[0]+page-4,&marker,8,1)==1 && m.access(bases[0]+page-4,&value,8,0)==1 && value==marker,"cross-page 64-bit transfer");
 check(!call(74,bases[0]+page,page,1).error,"read-only second page");
 const auto original=marker;marker=0;
 check(m.access(bases[0]+page-4,&marker,8,1)==-1,"partial write allowed before permission fault");
 check(m.access(bases[0]+page-4,&value,8,0)==1 && value==original,"fault partially changed data");
 check(m.access(far,nullptr,8,2)==1 && m.access(far+page,nullptr,8,2)==-1,"fault-tolerant read probe");
 check(!call(74,far,page,0).error && m.access(far,&value,8,0)==-1,"NONE permission");
 check(!call(74,far,page,3).error && m.access(far,&value,8,0)==1 && value==original,"permission restoration loses data");
 const auto backing=m.backed_bytes();check(call(74,bases[1]+page,page*12,3).value==12 && m.backed_bytes()==backing,"backing cap/atomic failure");
 check(call(74,bases[0],page,7).value==13 && call(197,0,page,4).value==13,"executable protection accepted");
 check(call(74,bases[0]+1,page,3).value==22,"unaligned protection accepted");
 check(m.access(bases[0]+(UINT64_C(8)<<30),&value,8,0)==-1,"reservation boundary/guard ignored");
 check(m.access(reinterpret_cast<uintptr_t>(&value),&marker,8,0)==0,"native memory fallback lost");
 for(auto b:bases)check(!call(73,b,UINT64_C(8)<<30).error,"unmap logical reservation");
 check(!m.reserved_bytes() && !m.backed_bytes() && !m.accessible_bytes(),"sparse release leaked accounting");
 check(m.access(bases[0],&value,8,0)==-1,"stale logical pointer fell through to native memory");
 bases.clear();
 for(unsigned i=0;i<16;++i){auto r=call(197,0,UINT64_C(16)<<30);check(!r.error,"maximum logical reservations");bases.push_back(r.value);}
 check(m.reserved_bytes()==(UINT64_C(256)<<30) && !m.backed_bytes(),"empty reservations allocated host backing");
 check(call(197,0,page).value==12,"reservation count cap");
 for(auto b:bases)check(!call(73,b,UINT64_C(16)<<30).error,"maximum logical unmap");
 check(!m.reserved_bytes() && !m.backed_bytes(),"maximum reservation leak");
 std::puts("PASS: sparse guest reservations, six independent pages, distant/cross-page data, read/write/NONE, probes, atomic faults, stale pointers, backing cap and 256-GiB logical reservation with zero host backing");return 0;
}catch(const std::exception &e){std::fprintf(stderr,"FAIL: %s\n",e.what());return 1;}}
