// SPDX-License-Identifier: GPL-3.0-only
// Copyright 2026 sky9662. Port of the public runtime/prepare_copy.py algorithm.
#include "TCConverter.h"
#include <cstdlib>
#include <cstring>
#include <new>
// Independent local prototype of the public prepare_copy.py algorithm.
// Emits an unsigned file as data. No execution, signing, DRM or JIT changes.
// Not yet integrated with the app or a production converter.
#include <LIEF/MachO.hpp>
#include <LIEF/ELF.hpp>
#include <LIEF/logging.hpp>
#include <algorithm>
#include <map>
#include <set>
#include <sstream>
#include <stdexcept>
using Bytes=std::vector<uint8_t>;
namespace M=LIEF::MachO;
static void require(bool v) { if(!v) throw std::runtime_error("unsupported input/verification"); }
static Bytes content(const M::Section* s) { require(s!=nullptr);return {s->content().begin(),s->content().end()}; }
static uint32_t word(const Bytes& b,size_t p) { require(p<=b.size() && b.size()-p>=4);return uint32_t(b[p])|uint32_t(b[p+1])<<8|uint32_t(b[p+2])<<16|uint32_t(b[p+3])<<24; }
static uint64_t wide(const Bytes& b,size_t p) { return uint64_t(word(b,p))|uint64_t(word(b,p+4))<<32; }
static void put(Bytes& b,size_t p,uint64_t value,size_t size) {
  require(p<=b.size() && size<=b.size()-p);for(size_t i=0;i<size;i++) b[p+i]=uint8_t(value>>(i*8));
}
static Bytes normalize(Bytes b) {
  require(b.size()>=32 && word(b,0)==0xfeedfacf && word(b,4)==0x0100000c);
  const auto count=word(b,16),length=word(b,20);require(count<=2048 && length<=b.size()-32);
  std::vector<std::pair<uint32_t,size_t>> commands;size_t p=32,sym=0,link=0;bool signedImage=false;
  for(uint32_t i=0;i<count;i++) {
    const auto type=word(b,p),size=word(b,p+4);require(size>=8 && size%8==0 && p<=32+length && size<=32+length-p);
    commands.emplace_back(type,p);
    if(type==2) { require(sym==0 && size==24);sym=p; }
    if(type==0x19) {
      require(size>=72);std::string name(reinterpret_cast<const char*>(b.data()+p+8),16);
      name=name.substr(0,name.find('\0'));
      if(name=="__LINKEDIT") { require(link==0);link=p; }
    }
    signedImage|=type==0x1d;p+=size;
  }
  require(p==32+length);if(!sym) return b;
  const uint64_t offset=word(b,sym+8),symbols=word(b,sym+12),start=word(b,sym+16),size=word(b,sym+20);
  require(start+size<=b.size() && offset+symbols*16<=start);
  if(start%8==0) return b;
  require(!signedImage && link!=0);
  const auto vmsize=wide(b,link+32),fileoff=wide(b,link+40),filesize=wide(b,link+48);
  require(word(b,link+64)==0 && fileoff<=b.size() && filesize==b.size()-fileoff && fileoff>=p &&
          fileoff<=offset && offset<=start && start+size==b.size());
  auto range=[&](uint64_t begin,uint64_t amount) { if(amount) require(begin>=fileoff && begin<=start && amount<=start-begin); };
  const std::set<uint32_t> dataCommands={0x1e,0x26,0x29,0x2b,0x2e,0x80000033,0x80000034};
  for(const auto& [type,pos]:commands) {
    if(dataCommands.count(type)) { require(word(b,pos+4)==16);range(word(b,pos+8),word(b,pos+12)); }
    else if(type==0x22 || type==0x80000022) {
      require(word(b,pos+4)==48);for(size_t i=8;i<48;i+=8) range(word(b,pos+i),word(b,pos+i+4));
    } else if(type==0xb) {
      require(word(b,pos+4)==80);
      for(const auto& [i,stride]:std::map<size_t,uint64_t>{{32,8},{40,56},{48,4},{56,4},{64,8},{72,8}})
        range(word(b,pos+i),uint64_t(word(b,pos+i+4))*stride);
    }
  }
  const auto padding=8-start%8;require(filesize<=vmsize && padding<=vmsize-filesize);
  b.insert(b.begin()+start,padding,0);put(b,sym+16,start+padding,4);put(b,link+48,filesize+padding,8);return b;
}
static Bytes branch(uint64_t from,uint64_t to,bool link=false) {
  require(from<=INT64_MAX && to<=INT64_MAX && from%4==0 && to%4==0);
  const int64_t d=int64_t(to)-int64_t(from);require(d>=-(1ll<<27) && d<(1ll<<27));
  const uint32_t op=(link ? 0x94000000u : 0x14000000u)|(uint32_t(d/4)&0x3ffffff);
  return {uint8_t(op),uint8_t(op>>8),uint8_t(op>>16),uint8_t(op>>24)};
}
static uint64_t stub(M::Binary& b,const std::string& name) {
  auto* dynamic=b.dynamic_symbol_command();require(dynamic!=nullptr);
  std::vector<const M::Symbol*> symbols;for(const auto& s:dynamic->indirect_symbols()) symbols.push_back(&s);
  size_t matches=0;uint64_t result=0;
  for(const auto& s:b.sections()) {
    if(s.type()!=M::Section::TYPE::SYMBOL_STUBS) continue;
    const auto stride=s.reserved2();require(stride>0 && s.size()%stride==0);
    const auto count=s.size()/stride;
    require(s.reserved1()<=symbols.size() && count<=symbols.size()-s.reserved1());
    for(uint64_t i=0;i<count;i++) if(symbols[s.reserved1()+i]->name()==name) { result=s.virtual_address()+i*stride;matches++; }
  }
  require(matches==1);return result;
}
using Imports=std::set<std::pair<std::string,std::string>>;
static Imports imports(const M::Binary& b,bool rename=false) {
  Imports result;for(const auto& s:b.imported_symbols()) {
    const auto name=rename && s.name()=="_pthread_jit_write_protect_np" ? "_dlsym" : s.name();
    result.emplace(name,s.library() ? s.library()->name() : "");
  }return result;
}
static Bytes prepare(const Bytes& raw,const Bytes& object) {
  require(raw.size()>=32 && word(raw,0)==0xfeedfacf && (word(raw,8)&0xff)==0);
  auto owner=M::Parser::parse(raw);require(owner && owner->size()==1);
  auto* b=owner->at(0);require(b && uint32_t(b->header().cpu_type())==0x0100000c && !b->has_dyld_info() && b->has_dyld_chained_fixups());
  require(!b->has_encryption_info() || b->encryption_info()->crypt_id()==0);
  require(b->get_symbol("_pthread_jit_write_protect_np")!=nullptr && !b->get_segment("__TCI"));
  const std::map<std::string,std::string> hooks={{"_c_get_memory","allocate"},{"_c_get_persistent_memory","persistent"},{"_c_set_protection","transition"},{"_c_jit","invoke"},{"_c_free_memory","free"}};
  for(const auto& [symbol,name]:hooks) { (void)name;auto* s=b->get_symbol(symbol);require(s && s->value()>0 && s->value()%4==0); }
  const auto before=content(b->get_section("__text"));auto expectedText=before;
  const auto beforeStubs=content(b->get_section("__stubs"));const auto expectedImports=imports(*b,true);
  auto elf=LIEF::ELF::Parser::parse(object);require(elf && elf->relocations().empty());
  auto* text=elf->get_section(".text");require(text && text->size()>0 && text->size()<=65536);
  Bytes code(text->content().begin(),text->content().end()),expectedCode=code;
  std::map<std::string,uint64_t> offsets;
  for(const auto& [symbol,name]:hooks) {
    (void)symbol;
    for(const auto& suffix:{std::string(""),std::string("_resolve"),std::string("_exit")}) {
      auto* s=elf->get_symbol("_tci_"+name+suffix);require(s && s->value()%4==0 && code.size()>=4 && s->value()<=code.size()-4);offsets[name+suffix]=s->value();
    }
  }
  b->remove_signature();
  auto sec=M::Section::create("__tci",code);sec->alignment(2);
  sec->add(M::Section::FLAGS::SOME_INSTRUCTIONS);sec->add(M::Section::FLAGS::PURE_INSTRUCTIONS);
  M::SegmentCommand segment("__TCI");segment.init_protection(5);segment.max_protection(5);segment.add_section(*sec);
  require(b->add(segment)!=nullptr && b->add_library("@executable_path/Frameworks/TCI.framework/TCI")!=nullptr);
  auto* added=b->get_segment("__TCI")->get_section("__tci");require(added!=nullptr);
  auto* originalText=b->get_section("__text");require(content(originalText)==before);
  require(added->virtual_address()<=uint64_t(INT64_MAX)-code.size() && originalText->virtual_address()<=uint64_t(INT64_MAX)-before.size());
  const auto legacy=stub(*b,"_pthread_jit_write_protect_np"),exit=stub(*b,"_exit");
  for(const auto& [symbol,name]:hooks) {
    const auto address=b->get_symbol(symbol)->value();require(address>=originalText->virtual_address());
    const auto offset=address-originalText->virtual_address();require(offset<=expectedText.size() && expectedText.size()-offset>=4);
    const auto patch=branch(address,added->virtual_address()+offsets.at(name));b->patch_address(address,patch);
    std::copy(patch.begin(),patch.end(),expectedText.begin()+offset);
    for(const auto& [suffix,target]:std::map<std::string,uint64_t>{{"_resolve",legacy},{"_exit",exit}}) {
      const auto pos=offsets.at(name+suffix);const auto call=branch(added->virtual_address()+pos,target,true);
      b->patch_address(added->virtual_address()+pos,call);std::copy(call.begin(),call.end(),expectedCode.begin()+pos);
    }
  }
  if(b->get_symbol("_pthread_attr_setstacksize")) {
    const auto target=stub(*b,"_pthread_attr_setstacksize");size_t count=0;
    for(size_t p=4;p+4<=expectedText.size();p+=4) {
      const auto previous=word(expectedText,p-4),op=word(expectedText,p);
      if(previous!=0x321423e1 || (op&0x7c000000)!=0x14000000) continue;
      int64_t immediate=op&0x3ffffff;if(immediate&0x2000000) immediate-=0x4000000;
      if(int64_t(originalText->virtual_address()+p)+immediate*4!=int64_t(target)) continue;
      const Bytes aligned={0x01,0x04,0xa0,0x52};b->patch_address(originalText->virtual_address()+p-4,aligned);
      std::copy(aligned.begin(),aligned.end(),expectedText.begin()+p-4);count++;
    }require(count>0);
  }
  b->get_symbol("_pthread_jit_write_protect_np")->name("_dlsym");
  std::ostringstream stream(std::ios::binary);b->write(stream);const auto result=stream.str();Bytes output=normalize(Bytes(result.begin(),result.end()));
  auto check=M::Parser::parse(output);require(check && check->size()==1);auto* out=check->at(0);
  require(M::check_layout(*out));auto* adapter=out->get_segment("__TCI");require(adapter && adapter->init_protection()==5 && adapter->max_protection()==5);
  require(content(adapter->get_section("__tci"))==expectedCode && content(out->get_section("__text"))==expectedText && content(out->get_section("__stubs"))==beforeStubs && imports(*out)==expectedImports);
  return output;
}

extern "C" int TCPrepareMachO(const uint8_t* input,size_t inputSize,const uint8_t* adapter,size_t adapterSize,uint8_t** output,size_t* outputSize) {
  if(output) *output=nullptr;
  if(outputSize) *outputSize=0;
  if(!output || !outputSize || !input || !adapter || inputSize<32 || inputSize>64*1024*1024 || adapterSize<64 || adapterSize>128*1024) return 1;
  try {
    LIEF::logging::disable();
    const auto bytes=prepare(Bytes(input,input+inputSize),Bytes(adapter,adapter+adapterSize));
    if(bytes.empty() || bytes.size()>128*1024*1024) return 1;
    auto* result=static_cast<uint8_t*>(std::malloc(bytes.size()));if(!result) return 2;
    std::memcpy(result,bytes.data(),bytes.size());*output=result;*outputSize=bytes.size();return 0;
  } catch(const std::bad_alloc&) { return 2; }
    catch(...) { return 1; }
}
extern "C" void TCConverterFree(void* value) { std::free(value); }
