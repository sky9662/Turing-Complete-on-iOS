#ifndef TCI_DATA_MEMORY_H
#define TCI_DATA_MEMORY_H
#include <algorithm>
#include <cerrno>
#include <cstdint>
#include <map>
#include <vector>
#include <sys/mman.h>
#include <unistd.h>

// A deliberately narrow Darwin data-memory ABI. Never forward syscall(),
// guest flags, file descriptors, fixed addresses or executable permissions.
// The caller serializes access; VIXL and these trusted fixtures are not a sandbox.
namespace tci {
struct MemoryResult { uint64_t value; bool error; const char *reason = nullptr; };
class DataMemory {
    struct Span { uint64_t begin, end; };
    struct Reservation { uint64_t size; std::vector<Span> accessible; };
    std::map<uintptr_t, Reservation> owned;
    uint64_t reserved = 0, accessible = 0;
    static constexpr uint64_t reserve_limit = UINT64_C(256) << 30;
    static constexpr uint64_t single_limit = UINT64_C(16) << 30;
    static constexpr uint64_t access_limit = UINT64_C(256) << 20;
    static MemoryResult failure(int e, const char *reason = "data_memory_invalid_request") {
        // Explicit Darwin errno values, independent of the host ABI.
#if defined(__APPLE__)
        const uint64_t value = e > 0 ? static_cast<uint64_t>(e) : 5;
#else
        const uint64_t value = e == ENOMEM ? 12 : e == EACCES ? 13 :
            e == EFAULT ? 14 : e == EBADF ? 9 : e == EINVAL ? 22 :
            e == EPERM ? 1 : e == EAGAIN ? 35 : e == ENOSPC ? 28 : 5;
#endif
        return {value, true, reason};
    }
    static bool protection(uint64_t p) { return p <= 3; } // NONE, READ, WRITE, RW
    static int native_protection(uint64_t p) {
        return ((p & 1) ? PROT_READ : 0) | ((p & 2) ? PROT_WRITE : 0);
    }
    static uint64_t amount(const std::vector<Span> &spans) {
        uint64_t result = 0;
        for (auto s : spans) result += s.end - s.begin;
        return result;
    }
    static std::vector<Span> changed(const std::vector<Span> &old, Span range, bool enable) {
        std::vector<Span> result;
        for (auto s : old) {
            if (s.end <= range.begin || s.begin >= range.end) result.push_back(s);
            else {
                if (s.begin < range.begin) result.push_back({s.begin, range.begin});
                if (s.end > range.end) result.push_back({range.end, s.end});
            }
        }
        if (enable) result.push_back(range);
        std::sort(result.begin(), result.end(), [](Span a, Span b) { return a.begin < b.begin; });
        std::vector<Span> merged;
        for (auto s : result) {
            if (!merged.empty() && s.begin <= merged.back().end)
                merged.back().end = std::max(merged.back().end, s.end);
            else merged.push_back(s);
        }
        return merged;
    }
public:
    DataMemory() = default;
    DataMemory(const DataMemory &) = delete;
    DataMemory &operator=(const DataMemory &) = delete;
    ~DataMemory() { for (auto &r : owned) ::munmap(reinterpret_cast<void *>(r.first), r.second.size); }
    static bool recognized(uint64_t number) { return number == 197 || number == 74 || number == 73; }
    static uint64_t page_size() {
        const long page = sysconf(_SC_PAGESIZE);
        return page > 0 && !(page & (page - 1)) ? static_cast<uint64_t>(page) : 0;
    }
    uint64_t reserved_bytes() const { return reserved; }
    uint64_t accessible_bytes() const { return accessible; }
    MemoryResult call(uint64_t number, const uint64_t *x) {
        const auto page = page_size();
        const uint64_t address = x[0], length = x[1];
        if (!page || !length || length > UINT64_MAX - (page - 1)) return failure(EINVAL);
        const uint64_t rounded = (length + page - 1) & ~(page - 1);
        if (number == 197) {
            // Darwin MAP_PRIVATE | MAP_ANON, fd -1, zero hint and file offset.
            if (address || x[3] != 0x1002 || (x[4] != UINT64_MAX && x[4] != UINT32_MAX) || x[5])
                return failure(EINVAL);
            if (!protection(x[2])) return failure(EACCES);
            if (owned.size() >= 16 || rounded > single_limit || rounded > reserve_limit - reserved)
                return failure(ENOMEM, "data_memory_reservation_limit");
            if (x[2] && rounded > access_limit - accessible)
                return failure(ENOMEM, "data_memory_accessible_limit");
            Reservation record{rounded, {}};
            if (x[2]) record.accessible.push_back({0, rounded});
            void *p = ::mmap(nullptr, rounded, native_protection(x[2]), MAP_PRIVATE | MAP_ANON, -1, 0);
            if (p == MAP_FAILED) return failure(errno, "data_memory_native_mmap_failed");
            const auto base = reinterpret_cast<uintptr_t>(p);
            try { owned.emplace(base, std::move(record)); }
            catch (...) { ::munmap(p, rounded); throw; }
            reserved += rounded;
            if (x[2]) accessible += rounded;
            return {base, false};
        }
        if (address % page || address > UINTPTR_MAX - rounded) return failure(EINVAL);
        auto found = owned.upper_bound(address);
        if (found == owned.begin()) return failure(EFAULT);
        --found;
        const auto base = found->first;
        auto &record = found->second;
        if (address < base || address - base > record.size || rounded > record.size - (address - base))
            return failure(EFAULT);
        if (number == 74) {
            if (!protection(x[2])) return failure(EACCES);
            auto next = changed(record.accessible, {address - base, address - base + rounded}, x[2] != 0);
            const auto old_count = amount(record.accessible), next_count = amount(next);
            if (next_count > access_limit - (accessible - old_count))
                return failure(ENOMEM, "data_memory_accessible_limit");
            if (::mprotect(reinterpret_cast<void *>(address), rounded, native_protection(x[2])) != 0)
                return failure(errno, "data_memory_native_mprotect_failed");
            accessible = accessible - old_count + next_count;
            record.accessible.swap(next);
            return {0, false};
        }
        if (number == 73) {
            // Partial unmapping is outside this initial ABI; no neighboring mapping is touched.
            if (address != base || rounded != record.size) return failure(EINVAL);
            if (::munmap(reinterpret_cast<void *>(base), record.size) != 0)
                return failure(errno, "data_memory_native_munmap_failed");
            reserved -= record.size; accessible -= amount(record.accessible); owned.erase(found);
            return {0, false};
        }
        return failure(EINVAL);
    }
};
}
#endif
