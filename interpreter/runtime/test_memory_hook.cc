#include "sparse_data_memory.h"
#include "aarch64/simulator-aarch64.h"
#include <cstdio>
#include <stdexcept>
#include <thread>
using namespace vixl::aarch64;
static void check(bool v,const char *s){if(!v)throw std::runtime_error(s);}
static int access(void *p,uint64_t a,void *v,size_t n,unsigned mode){return static_cast<tci::DataMemory *>(p)->access(a,v,n,mode);}
int main(){try{
 tci::DataMemory first,second;
 const auto page=first.page_size();const uint64_t request[6]={0,page,3,0x1002,UINT64_MAX,0};
 auto a=first.call(197,request),b=second.call(197,request);check(!a.error && !b.error && a.value==b.value,"independent logical spaces");
 uint64_t value=31;check(first.access(a.value,&value,8,1)==1,"first value");value=79;check(second.access(b.value,&value,8,1)==1,"second value");
 Memory memory(SimStack(8192).Allocate());uint64_t native=123;
 check(memory.Read<uint64_t>(&native)==123,"default native fallback");
 auto old=Memory::SetExternalDataHook({access,&first});check(old.callback==nullptr,"unexpected initial hook");
 check(memory.Read<uint64_t>(a.value)==31,"actual VIXL logical read");
 memory.Write(a.value,UINT64_C(43));check(memory.Read<uint64_t>(a.value)==43,"actual VIXL logical write");
 auto previous=Memory::SetExternalDataHook({access,&second});check(memory.Read<uint64_t>(b.value)==79,"nested hook context");
 Memory::SetExternalDataHook(previous);check(memory.Read<uint64_t>(a.value)==43,"nested hook restore");
 check(memory.ExternalDataAccess(a.value,nullptr,8,2)==1 && memory.ExternalDataAccess(a.value+page,nullptr,8,2)==-1,"actual VIXL probe interface");
 bool child_ok=false;
 std::thread child([&]{
  Memory local(SimStack(8192).Allocate());auto prior=Memory::SetExternalDataHook({access,&second});
  child_ok=prior.callback==nullptr && local.Read<uint64_t>(b.value)==79;
  Memory::SetExternalDataHook(prior);
 });child.join();check(child_ok && memory.Read<uint64_t>(a.value)==43,"hook leaked across threads");
 const uint64_t none[6]={a.value,page,0,0,0,0};check(!first.call(74,none).error,"protect NONE");
 bool rejected=false;try{(void)memory.Read<uint64_t>(a.value);}catch(const char *){rejected=true;}check(rejected,"VIXL did not reject protected logical read");
 check(memory.Read<uint64_t>(&native)==123,"native read after logical fault");
 Memory::SetExternalDataHook(old);check(memory.Read<uint64_t>(&native)==123,"hook removal changed native memory");
 std::puts("PASS: actual VIXL data hook read/write/probe/fault, native fallback, nested context restoration and thread isolation");return 0;
}catch(const std::exception &e){std::fprintf(stderr,"FAIL: %s\n",e.what());return 1;}}
