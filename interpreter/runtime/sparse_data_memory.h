#ifndef TCI_SPARSE_DATA_MEMORY_H
#define TCI_SPARSE_DATA_MEMORY_H
#include <algorithm>
#include <cstdint>
#include <cstring>
#include <map>
#include <memory>
#include <new>
#include <unistd.h>

// Logical guest data, never a native/executable address. The interpreter must
// route every guest access through access(); native pointers retain their old
// path. This is an experimental backend, not a general native-pointer adapter.
namespace tci {
struct MemoryResult { uint64_t value; bool error; const char *reason = nullptr; };
class DataMemory {
    struct Page {
        std::unique_ptr<unsigned char[]> bytes;
        unsigned protection;
        Page(size_t size,unsigned p):bytes(new unsigned char[size]{}),protection(p) {}
    };
    struct Reservation { uint64_t size; std::map<uint64_t,Page> pages; };
    std::map<uint64_t,Reservation> owned;
    uint64_t reserved=0,accessible=0,backed=0;
    static constexpr uint64_t reserve_limit=UINT64_C(256)<<30;
    static constexpr uint64_t single_limit=UINT64_C(16)<<30;
    static constexpr uint64_t access_limit=UINT64_C(256)<<20;
    static constexpr uint64_t logical_base=UINT64_C(1)<<53;
    static constexpr uint64_t logical_end=logical_base+(UINT64_C(512)<<30);
    uint64_t backing_limit;
    static MemoryResult error(uint64_t e,const char *why="data_memory_invalid_request") {return {e,true,why};}
    static bool protection(uint64_t p) {return p<=3;}
    MemoryResult call_checked(uint64_t number,const uint64_t *x) {
        const auto page=page_size();const auto address=x[0],length=x[1];
        if(!page || !length || length>UINT64_MAX-(page-1))return error(22);
        const auto rounded=(length+page-1)&~(page-1);
        if(number==197) {
            if(address || x[3]!=0x1002 || (x[4]!=UINT64_MAX && x[4]!=UINT32_MAX) || x[5])return error(22);
            if(!protection(x[2]))return error(13);
            if(owned.size()>=16 || rounded>single_limit || rounded>reserve_limit-reserved)
                return error(12,"data_memory_reservation_limit");
            if(x[2] && (rounded>access_limit-accessible || rounded>backing_limit-backed))
                return error(12,"data_memory_sparse_backing_limit");
            uint64_t candidate=logical_base;
            for(const auto &item:owned) {
                if(item.first>=candidate && rounded+page<=item.first-candidate)break;
                candidate=std::max(candidate,item.first+item.second.size+page);
            }
            if(candidate>logical_end-rounded-page)return error(12,"data_memory_logical_address_limit");
            Reservation record{rounded,{}};
            if(x[2])for(uint64_t index=0;index<rounded/page;++index)
                record.pages.emplace(index,Page(page,static_cast<unsigned>(x[2])));
            owned.emplace(candidate,std::move(record));
            reserved+=rounded;
            if(x[2]){accessible+=rounded;backed+=rounded;}
            return {candidate,false};
        }
        if(address%page || address>UINT64_MAX-rounded)return error(22);
        auto found=owned.upper_bound(address);if(found==owned.begin())return error(14);--found;
        const auto base=found->first;auto &record=found->second;
        if(address<base || address-base>record.size || rounded>record.size-(address-base))return error(14);
        if(number==74) {
            if(!protection(x[2]))return error(13);
            const auto begin=(address-base)/page,end=begin+rounded/page;
            uint64_t old_active=0,existing=0;
            for(auto i=record.pages.lower_bound(begin);i!=record.pages.end() && i->first<end;++i) {
                ++existing;if(i->second.protection)old_active+=page;
            }
            const auto next_active=x[2]?rounded:0;
            const auto added=x[2]?rounded-existing*page:0;
            if(next_active>access_limit-(accessible-old_active) || added>backing_limit-backed)
                return error(12,"data_memory_sparse_backing_limit");
            std::map<uint64_t,Page> staged;
            if(x[2])for(uint64_t index=begin;index<end;++index)
                if(!record.pages.count(index))staged.emplace(index,Page(page,static_cast<unsigned>(x[2])));
            // New nodes are allocated before any existing permission is changed.
            record.pages.merge(staged);
            for(auto i=record.pages.lower_bound(begin);i!=record.pages.end() && i->first<end;++i)
                i->second.protection=static_cast<unsigned>(x[2]);
            backed+=added;accessible=accessible-old_active+next_active;
            return {0,false};
        }
        if(number==73) {
            if(address!=base || rounded!=record.size)return error(22);
            for(const auto &p:record.pages)if(p.second.protection)accessible-=page;
            backed-=record.pages.size()*page;reserved-=record.size;owned.erase(found);return {0,false};
        }
        return error(22);
    }
public:
    explicit DataMemory(uint64_t budget=access_limit):backing_limit(std::min(budget,access_limit)) {}
    DataMemory(const DataMemory &)=delete;
    DataMemory &operator=(const DataMemory &)=delete;
    static bool recognized(uint64_t n) {return n==197 || n==74 || n==73;}
    static uint64_t page_size() {
        const long p=sysconf(_SC_PAGESIZE);return p>0 && !(p&(p-1))?static_cast<uint64_t>(p):0;
    }
    uint64_t reserved_bytes()const{return reserved;}
    uint64_t accessible_bytes()const{return accessible;}
    uint64_t backed_bytes()const{return backed;}
    MemoryResult call(uint64_t number,const uint64_t *x) {
        try{return call_checked(number,x);}
        catch(const std::bad_alloc &){return error(12,"data_memory_sparse_allocation_failed");}
    }
    // Return 0 for native addresses, 1 for handled logical data, -1 for a fault.
    // A probe (mode 2) checks permissions without touching or allocating pages.
    int access(uint64_t address,void *value,size_t size,unsigned mode) {
        if(address<logical_base || address>=logical_end)return 0;
        if(!size || mode>2 || (mode!=2 && (!value || size>16)) || size>access_limit)return -1;
        auto found=owned.upper_bound(address);if(found==owned.begin())return -1;--found;
        const auto base=found->first;auto &record=found->second;
        if(address<base || address-base>record.size || size>record.size-(address-base))return -1;
        const auto page=page_size(),offset=address-base;
        const unsigned need=mode==1?2:1;
        for(uint64_t cursor=offset;cursor<offset+size;) {
            auto p=record.pages.find(cursor/page);
            if(p==record.pages.end() || !(p->second.protection&need))return -1;
            cursor=std::min<uint64_t>(offset+size,(cursor/page+1)*page);
        }
        if(mode==2)return 1;
        auto *bytes=static_cast<unsigned char *>(value);
        for(uint64_t done=0;done<size;) {
            const auto cursor=offset+done,within=cursor%page;
            const auto count=std::min<uint64_t>(size-done,page-within);
            auto *storage=record.pages.find(cursor/page)->second.bytes.get()+within;
            if(mode==1)std::memcpy(storage,bytes+done,count);else std::memcpy(bytes+done,storage,count);
            done+=count;
        }
        return 1;
    }
};
}
#endif
