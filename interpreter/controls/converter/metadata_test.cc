// SPDX-License-Identifier: GPL-3.0-only
// Copyright 2026 sky9662. Independent metadata fixtures, no commercial input.
#include "TCConverter.h"
#include <cstdlib>
#include <fstream>
#include <filesystem>
#include <iostream>
#include <string>
#include <vector>
using Bytes=std::vector<uint8_t>;
static void check(bool ok) { if(!ok)std::abort(); }
int main(int argc,char** argv) {
  check(argc==4 || argc==8);
  const std::string mode=argv[1];check(mode=="audio" || mode=="imgui" || mode=="retag" || mode=="report" || mode=="exports");
  check((mode!="retag")== (argc==4));
  const auto size=std::filesystem::file_size(argv[2]);check(size<=128*1024*1024);
  Bytes input(size);std::ifstream source(argv[2],std::ios::binary);
  source.read(reinterpret_cast<char*>(input.data()),input.size());check(bool(source));const auto original=input;
  const char* destination=argv[argc-1];check(!std::filesystem::exists(destination));
  std::vector<std::pair<std::string,std::string>> paths;
  std::vector<TCPathMapping> mappings;
  if(mode=="retag") {
    std::ifstream file(argv[3]);check(bool(file));std::string line;
    while(std::getline(file,line)) {
      const auto tab=line.find('\t');check(tab!=std::string::npos);
      paths.emplace_back(line.substr(0,tab),line.substr(tab+1));
    }
    for(const auto& p:paths)mappings.push_back({p.first.c_str(),p.second.c_str()});
  }
  auto optional=[](const char* s)->const char* {return std::string(s)=="-" ? nullptr : s;};
  auto call=[&](const uint8_t* bytes,size_t length,uint8_t** out,size_t* n) {
    if(mode=="audio")return TCRetargetAudio(bytes,length,out,n);
    if(mode=="imgui")return TCRetargetImGui(bytes,length,out,n);
    if(mode=="report" || mode=="exports")return TCMachOReport(bytes,length,mode=="exports",out,n);
    return TCRetagMachO(bytes,length,mappings.data(),mappings.size(),optional(argv[4]),optional(argv[5]),optional(argv[6]),out,n);
  };
  for(const auto n:{size_t(0),size_t(31),size_t(128*1024*1024+1)}) {
    uint8_t* out=reinterpret_cast<uint8_t*>(uintptr_t(1));size_t length=42;
    check(call(input.data(),n,&out,&length)!=0 && !out && !length);
  }
  uint8_t* out=reinterpret_cast<uint8_t*>(uintptr_t(1));size_t length=42;
  check(call(nullptr,32,&out,&length)!=0 && !out && !length);
  check(call(input.data(),input.size(),nullptr,&length)!=0 && !length);
  check(call(input.data(),input.size(),&out,nullptr)!=0 && !out);
  const auto rc=call(input.data(),input.size(),&out,&length);check(input==original);
  if(rc) {check(!out && !length);return 10;}
  check(out && length>0 && length<=128*1024*1024);
  std::ofstream file(destination,std::ios::binary);file.write(reinterpret_cast<const char*>(out),length);check(bool(file));
  TCConverterFree(out);TCConverterFree(nullptr);
  std::cout<<"PASS: bounded unsigned metadata C API, unchanged input and allocation ownership\n";
}
