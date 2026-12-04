// SPDX-License-Identifier: GPL-3.0-only
// Copyright 2026 sky9662. Independent fixtures only; never game input in CI.
#include "TCConverter.h"
#include <cstdio>
#include <cstdlib>
#include <cstdint>
#include <fstream>
#include <iostream>
#include <vector>
#include <filesystem>
#include <sys/stat.h>
using Bytes=std::vector<uint8_t>;
static void check(bool v) { if(!v) std::abort(); }
static Bytes read(const char* path) {
  auto n=std::filesystem::file_size(path);check(n>0 && n<=64*1024*1024);
  Bytes b(n);std::ifstream s(path,std::ios::binary);s.read(reinterpret_cast<char*>(b.data()),b.size());check(bool(s));return b;
}
int main(int argc,char** argv) {
  check(argc==4 || argc==5);
  auto input=read(argv[1]),adapter=read(argv[2]);const auto original=input,originalAdapter=adapter;
  uint8_t* output=nullptr;size_t length=0;
  check(TCPrepareMachO(input.data(),input.size(),adapter.data(),adapter.size(),&output,&length)==0 && output && length>0);
  Bytes converted(output,output+length);TCConverterFree(output);
  check(input==original && adapter==originalAdapter);
  if(argc==5) check(converted==read(argv[4]));
  auto reject=[&](const uint8_t* data,size_t size,const uint8_t* object,size_t objectSize) {
    output=reinterpret_cast<uint8_t*>(uintptr_t(1));length=42;
    check(TCPrepareMachO(data,size,object,objectSize,&output,&length)!=0 && output==nullptr && length==0);
  };
  reject(nullptr,32,adapter.data(),adapter.size());
  reject(input.data(),64*1024*1024+1,adapter.data(),adapter.size());
  reject(input.data(),31,adapter.data(),adapter.size());
  reject(input.data(),input.size(),nullptr,adapter.size());
  reject(input.data(),input.size(),adapter.data(),63);
  reject(input.data(),input.size(),adapter.data(),128*1024+1);
  for(size_t n:{size_t(32),size_t(64),size_t(128)}) if(n<input.size()) reject(input.data(),n,adapter.data(),adapter.size());
  auto invalid=input;invalid[0]^=0xff;reject(invalid.data(),invalid.size(),adapter.data(),adapter.size());
  invalid=input;invalid[8]=2;reject(invalid.data(),invalid.size(),adapter.data(),adapter.size());
  // Independent executable: unknown/PC-relative first-main instructions and
  // a mismatched LC_MAIN stop conversion, preserving the input.
  auto le32=[&](size_t p){check(p+4<=input.size());return uint32_t(input[p])|uint32_t(input[p+1])<<8|uint32_t(input[p+2])<<16|uint32_t(input[p+3])<<24;};
  size_t command=32;bool mainTested=false;
  for(uint32_t i=0;i<le32(16);i++) {
    const auto kind=le32(command),size=le32(command+4);check(size>=8 && command+size<=input.size());
    if(kind==0x80000028) {
      const uint64_t entry=uint64_t(le32(command+8))|uint64_t(le32(command+12))<<32;check(entry+4<=input.size());
      for(uint32_t op:{0x14000000u,0x10000000u,0xd503237fu,0xd503245fu}) {
        invalid=input;for(size_t j=0;j<4;j++)invalid[entry+j]=uint8_t(op>>(j*8));
        reject(invalid.data(),invalid.size(),adapter.data(),adapter.size());
      }
      invalid=input;invalid[command+8]^=4;reject(invalid.data(),invalid.size(),adapter.data(),adapter.size());mainTested=true;
    }
    command+=size;
  }
  check(mainTested);
  auto badAdapter=adapter;badAdapter[0]^=0xff;reject(input.data(),input.size(),badAdapter.data(),badAdapter.size());
  // Own ELF fixture: corrupt a symbol value to UINT64_MAX. It must be rejected
  // before any range arithmetic or indexing of the adapter bytes.
  auto u64=[&](size_t p) { check(p+8<=badAdapter.size());uint64_t n=0;for(size_t i=0;i<8;i++) n|=uint64_t(badAdapter[p+i])<<(8*i);return n; };
  badAdapter=adapter;const auto table=u64(40);
  const auto count=uint32_t(badAdapter[60])|uint32_t(badAdapter[61])<<8;
  bool changed=false;
  for(uint32_t i=0;i<count;i++) {
    const auto p=table+uint64_t(i)*64;check(p+64<=badAdapter.size());
    if(badAdapter[p+4]!=2 || badAdapter[p+5]!=0) continue;
    const auto start=u64(p+24),size=u64(p+32);check(start<=badAdapter.size() && size<=badAdapter.size()-start && size%24==0);
    for(uint64_t k=24;k<size;k+=24) {
      const auto sym=start+k;
      if(badAdapter[sym+6]==0 && badAdapter[sym+7]==0) continue;
      for(size_t j=0;j<8;j++) badAdapter[sym+8+j]=0xff;
      changed=true;
    }
  }
  check(changed);reject(input.data(),input.size(),badAdapter.data(),badAdapter.size());
  TCConverterFree(nullptr);
  check(!std::filesystem::exists(argv[3]));
  std::ofstream file(argv[3],std::ios::binary);file.write(reinterpret_cast<const char*>(converted.data()),converted.size());check(bool(file));file.close();
  struct stat source{};check(stat(argv[1],&source)==0 && chmod(argv[3],source.st_mode&0777)==0);
  std::cout<<"PASS: memory-only converter, unchanged inputs, C-ABI ownership, bounds, malformed input and adapter symbol overflow rejection";
  if(argc==5) std::cout<<", byte-identical Python oracle";
  std::cout<<"\n";
}
