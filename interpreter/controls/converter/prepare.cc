// SPDX-License-Identifier: GPL-3.0-only
// Copyright 2026 sky9662. Port of the public runtime/prepare_copy.py algorithm.
#include "TCConverter.h"
#include <cstdlib>
#include <cstring>
#include <new>
// Emits unsigned file data. No execution, signing, DRM or JIT changes.
#include <LIEF/MachO.hpp>
#include <LIEF/ELF.hpp>
#include <LIEF/logging.hpp>
#include <algorithm>
#include <map>
#include <set>
#include <sstream>
#include <stdexcept>
#include <tuple>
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
// Read both on-disk tables, rather than LIEF Symbol::library(). The latter
// associates one library with a symbol name even when a rename creates a
// duplicate name. Keep ordinal, weakness and table origin in the comparison.
using Imports=std::set<std::tuple<std::string,std::string,int,bool,int>>;
static Imports imports(const Bytes& b,bool rename=false,bool legacyAllowed=false) {
  require(b.size()>=32 && word(b,0)==0xfeedfacf && word(b,4)==0x0100000c);
  const auto count=word(b,16),length=word(b,20);require(count<=2048 && length<=b.size()-32);
  auto string=[&](uint64_t start,uint64_t end) {
    require(start<end && end<=b.size());const auto first=b.begin()+start;
    const auto last=std::find(first,b.begin()+end,0);require(last!=b.begin()+end);
    return std::string(first,last);
  };
  std::vector<std::string> libs;std::vector<uint64_t> segmentSizes;size_t p=32,sym=0,fix=0,dyld=0;
  const std::set<uint32_t> loads={0xc,0x80000018,0x8000001f,0x20,0x80000023};
  for(uint32_t i=0;i<count;i++) {
    require(p<=32+length && 32+length-p>=8);const auto kind=word(b,p),size=word(b,p+4);
    require(size>=8 && size%8==0 && size<=32+length-p);
    if(loads.count(kind)) {require(size>=24);const auto off=word(b,p+8);require(off>=24 && off<size);libs.push_back(string(p+off,p+size));}
    if(kind==2) {require(!sym && size==24);sym=p;}
    if(kind==0x80000034) {require(!fix && size==16);fix=p;}
    if(kind==0x22 || kind==0x80000022) {require(!dyld && size==48);dyld=p;}
    if(kind==0x19) {require(size>=72);segmentSizes.push_back(wide(b,p+32));}
    p+=size;
  }
  require(p==32+length && sym && (fix || (legacyAllowed && dyld)) && libs.size()<=240);Imports result;
  auto add=[&](std::string name,int ordinal,bool weak,int source) {
    require(!name.empty());if(rename && name=="_pthread_jit_write_protect_np")name="_dlsym";
    result.emplace(name,ordinal>0 && size_t(ordinal)<=libs.size() ? libs[ordinal-1] : "",ordinal,weak,source);
  };
  const uint64_t symoff=word(b,sym+8),nsyms=word(b,sym+12),stroff=word(b,sym+16),strsize=word(b,sym+20);
  require(symoff<=b.size() && nsyms<=(b.size()-symoff)/16 && stroff<=b.size() && strsize<=b.size()-stroff);
  for(uint64_t i=0;i<nsyms;i++) {
    const auto pos=symoff+i*16,index=uint64_t(word(b,pos));const auto kind=b[pos+4];
    if((kind&0xe0) || !(kind&1) || (kind&0xe) || wide(b,pos+8) || index>=strsize)continue;
    const uint16_t desc=uint16_t(b[pos+6])|uint16_t(b[pos+7])<<8;
    const auto ordinal=desc>>8;require(ordinal<=int(libs.size()) || ordinal==0xfe || ordinal==0xff);
    add(string(stroff+index,stroff+strsize),desc>>8,(desc&0x40)!=0,0);
  }
  if(!fix) {
    // Legacy dyld bind/lazy/weak streams are data, never executed. Decode the
    // bounded opcode state directly so no Symbol::library name association or
    // permissive third-party-parser recovery can hide an unresolved binding.
    uint64_t operations=0,binds=0;
    for(const auto field:{16u,24u,32u}) {
      uint64_t cursor=word(b,dyld+field),size=word(b,dyld+field+4);
      require(cursor<=b.size() && size<=b.size()-cursor);if(!size)continue;
      const uint64_t end=cursor+size;const bool lazy=field==32,weakStream=field==24;
      int ordinal=weakStream ? -3 : 0;uint64_t address=0,segment=UINT64_MAX;unsigned type=1,flags=0;
      std::string symbol;bool done=false;
      auto byte=[&]() {require(cursor<end && ++operations<=1000000);return b[cursor++];};
      auto uleb=[&]() {
        uint64_t value=0;for(unsigned shift=0;shift<70;shift+=7) {
          const auto x=byte();require(shift<63 || (x&0x7f)<=1);
          value|=uint64_t(x&0x7f)<<shift;if(!(x&0x80))return value;
        }require(false);return uint64_t(0);
      };
      auto sleb=[&]() {
        for(unsigned i=0;i<10;i++) {const auto x=byte();if(i==9)require(x==0 || x==0x7f);if(!(x&0x80))return;}
        require(false);
      };
      auto advance=[&](uint64_t delta) {
        // Older linkers also encode a backward delta as a 64-bit ULEB value.
        // Its modular destination must stay in the selected guest segment.
        const uint64_t next=address+delta;
        if(delta>UINT64_MAX-address)require(segment<segmentSizes.size() && next<=segmentSizes[segment]);
        address=next;
      };
      auto bind=[&]() {
        require(++binds<=250000 && !symbol.empty() && segment<segmentSizes.size());
        const uint64_t width=type==1 ? 8 : 4;
        require(address<=segmentSizes[segment] && width<=segmentSizes[segment]-address);
        require(ordinal>=-3 && ordinal<=int(libs.size()));
        add(symbol,ordinal,(flags&1)!=0,2);
      };
      while(cursor<end) {
        const auto value=byte();const unsigned opcode=value&0xf0,immediate=value&0xf;
        if(opcode==0) {
          require(immediate==0);done=true;
          if(!lazy) {while(cursor<end)require(byte()==0);break;}
          ordinal=0;address=0;segment=UINT64_MAX;type=1;flags=0;symbol.clear();continue;
        }
        done=false;
        switch(opcode) {
          case 0x10: ordinal=immediate;require(ordinal<=int(libs.size()));break;
          case 0x20: {const auto n=uleb();require(n<=libs.size());ordinal=int(n);break;}
          case 0x30: ordinal=immediate ? int(immediate)-16 : 0;require(ordinal>=-3);break;
          case 0x40: {
            require((immediate&~9u)==0);flags=immediate;symbol=string(cursor,end);
            require(symbol.size()<=4096);cursor+=symbol.size()+1;break;
          }
          case 0x50: require(immediate>=1 && immediate<=3);type=immediate;break;
          case 0x60: require(immediate==0);sleb();break;
          case 0x70: segment=immediate;require(segment<segmentSizes.size());address=uleb();break;
          case 0x80: require(immediate==0);advance(uleb());break;
          case 0x90: require(immediate==0);bind();advance(8);break;
          case 0xa0: {require(immediate==0);bind();advance(8);advance(uleb());break;}
          case 0xb0: bind();advance(8+uint64_t(immediate)*8);break;
          case 0xc0: {
            require(immediate==0);const auto n=uleb(),skip=uleb();require(n<=250000-binds);
            for(uint64_t i=0;i<n;i++){bind();advance(8);advance(skip);}break;
          }
          default: require(false); // Threaded/unknown bind programs are unsupported.
        }
      }
      require(done);
    }
    return result;
  }
  if(dyld)for(const auto field:{16u,24u,32u})require(word(b,dyld+field+4)==0);
  const uint64_t offset=word(b,fix+8),size=word(b,fix+12);
  require(size>=28 && offset<=b.size() && size<=b.size()-offset);
  const uint64_t entries=word(b,offset+8),names=word(b,offset+12),n=word(b,offset+16);
  const auto format=word(b,offset+20);require(word(b,offset)==0 && word(b,offset+24)==0 && format>=1 && format<=3);
  const uint64_t stride=format==3 ? 16 : format==2 ? 8 : 4;
  require(entries>=28 && entries<=names && names<=size && n<=(names-entries)/stride);
  for(uint64_t i=0;i<n;i++) {
    const auto pos=offset+entries+i*stride;const uint64_t value=format==3 ? wide(b,pos) : word(b,pos);
    int ordinal=int(value&(format==3 ? 0xffff : 0xff));
    if(ordinal>(format==3 ? 0xfff0 : 0xf0))ordinal-=format==3 ? 0x10000 : 0x100;
    require(ordinal>=-3 && ordinal<=int(libs.size()));const uint64_t name=format==3 ? value>>32 : value>>9;
    require(name<size-names);add(string(offset+names+name,offset+size),ordinal,(value&(format==3 ? 0x10000 : 0x100))!=0,1);
  }
  return result;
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
  const auto beforeStubs=content(b->get_section("__stubs"));const auto expectedImports=imports(raw,true);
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
  for(const auto& suffix:{std::string(""),std::string("_resolve"),std::string("_exit"),std::string("_displaced"),std::string("_continue")}) {
    auto* s=elf->get_symbol("_tci_bootstrap"+suffix);require(s && s->value()%4==0 && code.size()>=4 && s->value()<=code.size()-4);offsets["bootstrap"+suffix]=s->value();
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
  if(b->header().file_type()==M::Header::FILE_TYPE::EXECUTE) {
    auto* main=b->get_symbol("_main");auto* textSegment=b->get_segment("__TEXT");
    require(main && textSegment && textSegment->file_offset()==0 && b->has_main_command() && main->value()==textSegment->virtual_address()+b->main_command()->entrypoint());
    const auto address=main->value();require(address>=originalText->virtual_address() && address%4==0);
    const auto offset=address-originalText->virtual_address();require(offset<=before.size() && before.size()-offset>=4);
    for(const auto& [symbol,name]:hooks){(void)name;require(b->get_symbol(symbol)->value()!=address);}
    const auto displaced=word(before,offset);bool safe=false;
    if((displaced&0xffc003ff)==0xd10003ff) {const auto amount=(displaced>>10)&0xfff;safe=amount>0 && amount%16==0;}
    if((displaced&0xffc003e0)==0xa98003e0) {int immediate=(displaced>>15)&127;if(immediate&64)immediate-=128;safe=immediate<0 && (immediate*8)%16==0;}
    require(safe);
    const auto patch=branch(address,added->virtual_address()+offsets.at("bootstrap"));b->patch_address(address,patch);std::copy(patch.begin(),patch.end(),expectedText.begin()+offset);
    for(const auto& [suffix,target]:std::map<std::string,uint64_t>{{"_resolve",legacy},{"_exit",exit},{"_continue",address+4}}) {
      const auto pos=offsets.at("bootstrap"+suffix);const auto call=branch(added->virtual_address()+pos,target,suffix!="_continue");
      b->patch_address(added->virtual_address()+pos,call);std::copy(call.begin(),call.end(),expectedCode.begin()+pos);
    }
    const auto pos=offsets.at("bootstrap_displaced");Bytes original(4);put(original,0,displaced,4);
    b->patch_address(added->virtual_address()+pos,original);std::copy(original.begin(),original.end(),expectedCode.begin()+pos);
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
  require(content(adapter->get_section("__tci"))==expectedCode && content(out->get_section("__text"))==expectedText && content(out->get_section("__stubs"))==beforeStubs && imports(output)==expectedImports);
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

namespace TCRetagDetail {
struct Command { uint32_t kind; Bytes bytes; };
static std::vector<Command> parseCommands(const Bytes& b) {
  require(b.size()>=32 && word(b,0)==0xfeedfacf && word(b,4)==0x0100000c && word(b,8)==0);
  require(word(b,12)==2 || word(b,12)==6);
  const auto count=word(b,16),size=word(b,20);require(count<=2048 && size<=b.size()-32);
  std::vector<Command> result;size_t p=32;
  for(uint32_t i=0;i<count;i++) {
    auto kind=word(b,p),n=word(b,p+4);require(n>=8 && n%8==0 && p<=32+size && n<=32+size-p);
    result.push_back({kind,Bytes(b.begin()+p,b.begin()+p+n)});p+=n;
  }require(p==32+size);return result;
}
static std::string stringAt(const Bytes& b,size_t p) {
  require(p<b.size());auto first=b.begin()+p,last=std::find(first,b.end(),0);require(last!=b.end());return {first,last};
}
static Bytes renameCommand(const Bytes& old,const std::string& name,size_t head) {
  require(head<=old.size() && !name.empty() && name.size()<=4096 && name.find('\0')==std::string::npos);
  const auto size=(head+name.size()+1+7)/8*8;Bytes out(size,0);
  std::copy_n(old.begin(),head,out.begin());std::copy(name.begin(),name.end(),out.begin()+head);
  put(out,4,size,4);put(out,8,head,4);return out;
}
static void trimSignatureAlignment(Bytes& b) {
  // Only after removing a trailing 16-byte-aligned code signature. Preserve
  // every referenced LINKEDIT atom; remove at most15 known zero padding bytes.
  const auto cs=parseCommands(b);size_t p=32,link=0;uint64_t start=0,last=0;
  for(const auto& c:cs) {
    if(c.kind==0x19) {
      std::string name(reinterpret_cast<const char*>(c.bytes.data()+8),16);name=name.substr(0,name.find('\0'));
      if(name=="__LINKEDIT") {require(!link && word(c.bytes,64)==0);link=p;start=wide(c.bytes,40);require(wide(c.bytes,48)==b.size()-start);last=start;}
    }p+=c.bytes.size();
  }
  require(link && start<b.size());size_t ranges=0;
  auto range=[&](uint64_t off,uint64_t size) {if(!size)return;require(off>=start && off<=b.size() && size<=b.size()-off);last=std::max(last,off+size);ranges++;};
  const std::set<uint32_t> atoms={0x1e,0x26,0x29,0x2b,0x2e,0x80000033,0x80000034,0x36,0x37,0x38};
  for(const auto& c:cs) {
    const auto& d=c.bytes;
    if(c.kind==2) {require(d.size()==24);range(word(d,8),uint64_t(word(d,12))*16);range(word(d,16),word(d,20));}
    else if(c.kind==0xb) {
      require(d.size()==80);for(const auto& [i,n]:std::map<size_t,uint64_t>{{32,8},{40,56},{48,4},{56,4},{64,8},{72,8}})range(word(d,i),uint64_t(word(d,i+4))*n);
    }else if(c.kind==0x22 || c.kind==0x80000022) {
      require(d.size()==48);for(size_t i=8;i<48;i+=8)range(word(d,i),word(d,i+4));
    }else if(atoms.count(c.kind)) {require(d.size()==16);range(word(d,8),word(d,12));}
    else if(c.kind==0x16) {require(d.size()==16);range(word(d,8),uint64_t(word(d,12))*4);}
    else if(c.kind==0x31) {require(d.size()==40);const auto off=wide(d,24),size=wide(d,32);if(off>=start)range(off,size);}
  }
  require(ranges>0 && last<=b.size());if(last==b.size())return;
  require(b.size()%16==0 && last%8==0 && b.size()-last<=15 && std::all_of(b.begin()+last,b.end(),[](uint8_t x){return x==0;}));
  b.resize(last);put(b,link+48,last-start,8);
}
static Bytes retag(Bytes b,const std::map<std::string,std::string>& mapping,
                   const std::string& id,const std::string& rpath,const std::string& dependency) {
  auto commands=parseCommands(b);const auto oldend=32+word(b,20);
  size_t boundary=b.size(),signatures=0,signature=0,link=0,links=0;
  for(size_t i=0;i<commands.size();i++) {
    const auto& c=commands[i];const auto& d=c.bytes;
    if(c.kind==0x21 || c.kind==0x2c) require(word(d,16)==0);
    if(c.kind==0x1d) { require(d.size()==16);signatures++;signature=i; }
    if(c.kind!=0x19) continue;
    require(d.size()>=72);const uint64_t n=word(d,64);require(n*80<=d.size()-72);
    std::string name(reinterpret_cast<const char*>(d.data()+8),16);name=name.substr(0,name.find('\0'));
    if(name=="__LINKEDIT") { link=i;links++; }
    for(uint64_t j=0;j<n;j++) { const auto off=word(d,72+j*80+48);if(off) boundary=std::min(boundary,size_t(off)); }
  }
  require(boundary>=oldend && boundary<b.size() && signatures<=1);
  if(signatures) {
    const auto off=word(commands[signature].bytes,8),size=word(commands[signature].bytes,12);
    require(uint64_t(off)+size==b.size() && links==1);
    auto& d=commands[link].bytes;const auto start=wide(d,40),length=wide(d,48);
    require(start<=off && start<=b.size() && length==b.size()-start);
    put(d,48,off-start,8);b.resize(off);
  }
  const std::set<uint32_t> loads={0xc,0x80000018,0x8000001f,0x20,0x80000023};
  size_t platforms=0,depCount=0;std::vector<Command> result;
  for(auto c:commands) {
    auto& d=c.bytes;if(c.kind==0x1d)continue;
    if(c.kind==0x32) {
      require(d.size()>=24 && word(d,8)==1);put(d,8,2,4);put(d,12,0x110000,4);put(d,16,0x1b0100,4);platforms++;
    }
    if(loads.count(c.kind)) {
      require(d.size()>=24);const auto old=stringAt(d,word(d,8));
      if(auto it=mapping.find(old);it!=mapping.end()) d=renameCommand(d,it->second,24);
      if(!dependency.empty() && stringAt(d,word(d,8))==dependency)depCount++;
    }
    if(c.kind==0xd && !id.empty())d=renameCommand(d,id,24);
    if(c.kind==0x8000001c && !rpath.empty())d=renameCommand(d,rpath,12);
    result.push_back(std::move(c));
  }
  require(platforms==1 && depCount<=1);
  if(!dependency.empty() && depCount==0) {
    Bytes command(24,0);put(command,0,0xc,4);
    result.push_back({0xc,renameCommand(command,dependency,24)});
  }
  Bytes payload;for(const auto& c:result)payload.insert(payload.end(),c.bytes.begin(),c.bytes.end());
  const auto end=32+payload.size();require(end<=boundary && std::max(size_t(oldend),end)<=b.size());
  if(end>oldend)require(std::all_of(b.begin()+oldend,b.begin()+end,[](uint8_t v){return v==0;}));
  std::fill(b.begin()+32,b.begin()+std::max(size_t(oldend),end),0);std::copy(payload.begin(),payload.end(),b.begin()+32);
  put(b,16,result.size(),4);put(b,20,payload.size(),4);
  if(signatures)trimSignatureAlignment(b);
  auto output=normalize(std::move(b));auto check=M::Parser::parse(output);require(check && check->size()==1 && M::check_layout(*check));return output;
}

}

static std::string tcPathString(const char* value,bool optional=false) {
  if(!value) { require(optional);return {}; }
  const auto length=strnlen(value,4097);require(length>0 && length<=4096);
  return std::string(value,length);
}
extern "C" int TCRetagMachO(const uint8_t* input,size_t inputSize,const TCPathMapping* entries,size_t count,
    const char* installID,const char* rpath,const char* dependency,uint8_t** output,size_t* outputSize) {
  if(output) *output=nullptr;
  if(outputSize) *outputSize=0;
  if(!output || !outputSize || !input || inputSize<32 || inputSize>128*1024*1024 || count>256 || (count && !entries))return 1;
  try {
    LIEF::logging::disable();
    std::map<std::string,std::string> mapping;
    for(size_t i=0;i<count;i++)require(mapping.emplace(tcPathString(entries[i].source),tcPathString(entries[i].destination)).second);
    auto data=TCRetagDetail::retag(Bytes(input,input+inputSize),mapping,tcPathString(installID,true),tcPathString(rpath,true),tcPathString(dependency,true));
    require(!data.empty() && data.size()<=128*1024*1024);
    auto* result=static_cast<uint8_t*>(std::malloc(data.size()));if(!result)return 2;
    std::memcpy(result,data.data(),data.size());*output=result;*outputSize=data.size();return 0;
  }catch(const std::bad_alloc&) {return 2;}catch(...) {return 1;}
}

static Bytes retargetImports(const Bytes& raw,const std::string& provider,const std::set<std::string>& namesToMove) {
  require(!namesToMove.empty() && namesToMove.size()<=16);
  const auto cs=TCRetagDetail::parseCommands(raw);
  require((word(raw,24)&0x80)!=0 && (word(raw,24)&0x100)==0);
  const std::set<uint32_t> loads={0xc,0x80000018,0x8000001f,0x20,0x80000023};
  size_t ordinal=0,old=0,next=0,platforms=0;Bytes fixups,symbols;
  for(const auto& c:cs) {
    const auto& d=c.bytes;
    if(loads.count(c.kind)) {
      require(d.size()>=24);ordinal++;
      const auto name=TCRetagDetail::stringAt(d,word(d,8));
      if(name==provider) {require(!old);old=ordinal;}
      if(name=="@executable_path/Frameworks/TCEvents.framework/TCEvents") {require(!next);next=ordinal;}
    }
    if(c.kind==0x32) {require(d.size()>=24 && word(d,8)==2);platforms++;}
    if(c.kind==0x21 || c.kind==0x2c) require(word(d,16)==0);
    // An output from retag is unsigned, so changing its import tables cannot
    // silently invalidate an existing signature.
    require(c.kind!=0x1d);
    if(c.kind==0x22 || c.kind==0x80000022) {
      require(d.size()==48);for(size_t p:{size_t(20),size_t(28),size_t(36)}) require(word(d,p)==0);
    }
    if(c.kind==0x80000034) {require(fixups.empty() && d.size()==16);fixups=d;}
    if(c.kind==2) {require(symbols.empty() && d.size()==24);symbols=d;}
  }
  require(platforms==1 && old>0 && old<0xf0 && next>0 && next<0xf0 && old!=next && !fixups.empty() && !symbols.empty());
  const uint64_t offset=word(fixups,8),size=word(fixups,12);
  require(size>=28 && offset<=raw.size() && size<=raw.size()-offset);
  const uint64_t imports=word(raw,offset+8),names=word(raw,offset+12),count=word(raw,offset+16);
  const auto format=word(raw,offset+20);
  require(word(raw,offset)==0 && word(raw,offset+24)==0 && format>=1 && format<=3);
  const uint64_t stride=format==3 ? 16 : format==2 ? 8 : 4;
  require(imports>=28 && imports<=names && names<=size && count<=(names-imports)/stride);
  auto string=[&](uint64_t start,uint64_t end) {
    require(start<end && end<=raw.size());const auto first=raw.begin()+start;
    const auto last=std::find(first,raw.begin()+end,0);require(last!=raw.begin()+end);
    return std::string(first,last);
  };
  Bytes output=raw;std::map<std::string,size_t> chainedCount,symbolCount;
  for(uint64_t i=0;i<count;i++) {
    const auto pos=offset+imports+i*stride;
    const uint64_t value=format==3 ? wide(raw,pos) : word(raw,pos);
    const uint64_t name=format==3 ? value>>32 : value>>9;
    require(name<size-names);
    const auto symbolName=string(offset+names+name,offset+size);
    if(!namesToMove.count(symbolName))continue;
    const uint64_t mask=format==3 ? 0xffff : 0xff,weak=format==3 ? 0x10000 : 0x100;
    require((value&mask)==old && (value&weak)==0);
    put(output,pos,(value&~mask)|next,format==3 ? 8 : 4);chainedCount[symbolName]++;
  }
  const uint64_t symoff=word(symbols,8),nsyms=word(symbols,12),stroff=word(symbols,16),strsize=word(symbols,20);
  require(symoff<=raw.size() && nsyms<=(raw.size()-symoff)/16 && stroff<=raw.size() && strsize<=raw.size()-stroff);
  for(uint64_t i=0;i<nsyms;i++) {
    const auto pos=symoff+16*i;const auto index=word(raw,pos);const auto kind=raw[pos+4];
    const uint16_t desc=uint16_t(raw[pos+6])|uint16_t(raw[pos+7])<<8;
    if((kind&0xe0) || (kind&0xe) || !(kind&1) || wide(raw,pos+8) || index>=strsize)continue;
    const auto symbolName=string(stroff+index,stroff+strsize);
    if(!namesToMove.count(symbolName))continue;
    require((desc&0x40)==0 && (desc>>8)==old);
    put(output,pos+6,(desc&0xff)|(next<<8),2);symbolCount[symbolName]++;
  }
  for(const auto& name:namesToMove)require(chainedCount[name]==1 && symbolCount[name]==1);
  return output;
}

extern "C" int TCRetargetAudio(const uint8_t* input,size_t inputSize,uint8_t** output,size_t* outputSize) {
  if(output) *output=nullptr;
  if(outputSize) *outputSize=0;
  if(!output || !outputSize || !input || inputSize<32 || inputSize>128*1024*1024)return 1;
  try {
    const auto data=retargetImports(Bytes(input,input+inputSize),"/System/Library/Frameworks/OpenAL.framework/OpenAL",{"_alBufferData"});
    auto* result=static_cast<uint8_t*>(std::malloc(data.size()));if(!result)return 2;
    std::memcpy(result,data.data(),data.size());*output=result;*outputSize=data.size();return 0;
  }catch(const std::bad_alloc&) {return 2;}catch(...) {return 1;}
}

extern "C" int TCRetargetImGui(const uint8_t* input,size_t inputSize,uint8_t** output,size_t* outputSize) {
  if(output) *output=nullptr;
  if(outputSize) *outputSize=0;
  if(!output || !outputSize || !input || inputSize<32 || inputSize>128*1024*1024)return 1;
  try {
    const auto data=retargetImports(Bytes(input,input+inputSize),"@executable_path/Frameworks/game_engine.dylib",
                                   {"_igBegin","_igBeginPopupModal","_igSetNextWindowPos"});
    auto* result=static_cast<uint8_t*>(std::malloc(data.size()));if(!result)return 2;
    std::memcpy(result,data.data(),data.size());*output=result;*outputSize=data.size();return 0;
  }catch(const std::bad_alloc&) {return 2;}catch(...) {return 1;}
}

static std::string jsonString(const std::string& value) {
  require(value.size()<=4096);std::string result="\"";const char* hex="0123456789abcdef";
  for(unsigned char c:value) {
    if(c=='"' || c=='\\') {result+='\\';result+=char(c);}
    else if(c<32) {result+="\\u00";result+=hex[c>>4];result+=hex[c&15];}
    else result+=char(c);
  }
  return result+'"';
}
extern "C" int TCMachOReport(const uint8_t* input,size_t inputSize,int exportsOnly,uint8_t** output,size_t* outputSize) {
  if(output) *output=nullptr;
  if(outputSize) *outputSize=0;
  if(!output || !outputSize || !input || inputSize<32 || inputSize>128*1024*1024 || (exportsOnly!=0 && exportsOnly!=1))return 1;
  try {
    LIEF::logging::disable();const Bytes raw(input,input+inputSize);
    const auto cs=TCRetagDetail::parseCommands(raw);size_t platforms=0;
    std::vector<std::string> libraries;const std::set<uint32_t> loads={0xc,0x80000018,0x8000001f,0x20,0x80000023};
    for(const auto& c:cs) {
      if(c.kind==0x32) {require(c.bytes.size()>=24 && word(c.bytes,8)==2);platforms++;}
      if(c.kind==0x21 || c.kind==0x2c)require(word(c.bytes,16)==0);
      if(loads.count(c.kind)) {require(c.bytes.size()>=24);libraries.push_back(TCRetagDetail::stringAt(c.bytes,word(c.bytes,8)));}
    }
    require(platforms==1);
    auto owner=M::Parser::parse(raw);require(owner && owner->size()==1 && M::check_layout(*owner));
    const auto rows=exportsOnly ? Imports{} : imports(raw,false,true);
    std::set<std::string> exports;
    for(const auto& s:owner->at(0)->exported_symbols()) {require(s.has_export_info());exports.insert(s.name());}
    require(rows.size()<=250000 && exports.size()<=250000);
    std::string json="{\"schema\":1,\"two_level\":"+std::string((word(raw,24)&0x80) ? "true" : "false")+",\"dependencies\":[";bool first=true;
    for(const auto& path:libraries) {if(!first)json+=',';first=false;json+=jsonString(path);}
    json+="],\"exports\":[";first=true;
    for(const auto& name:exports) {if(!first)json+=',';first=false;json+=jsonString(name);require(json.size()<=16*1024*1024);}
    json+="],\"imports\":[";first=true;
    for(const auto& [name,library,ordinal,weak,table]:rows) {
      if(!first)json+=',';first=false;
      json+="{\"name\":"+jsonString(name)+",\"library\":"+jsonString(library)+",\"ordinal\":"+std::to_string(ordinal)+
        ",\"weak\":"+(weak ? "true" : "false")+",\"table\":"+std::to_string(table)+"}";
      require(json.size()<=16*1024*1024);
    }
    json+="]}";auto* result=static_cast<uint8_t*>(std::malloc(json.size()));if(!result)return 2;
    std::memcpy(result,json.data(),json.size());*output=result;*outputSize=json.size();return 0;
  }catch(const std::bad_alloc&) {return 2;}catch(...) {return 1;}
}
