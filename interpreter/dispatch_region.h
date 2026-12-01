#ifndef TC_DISPATCH_REGION_H
#define TC_DISPATCH_REGION_H

#include <algorithm>
#include <array>
#include <cstddef>
#include <cstdint>
#include <iterator>
#include <memory>
#include "dispatch_fixture.h"

// Single-thread source-integration prototype for our trusted fixture only.
// No external byte input, executable allocation or platform protection API.
class TCDispatchRegion {
    enum class Phase { Empty, Writing, Ready, Running, Retired };
    struct Storage {
        std::array<uint32_t, std::size(tc_dispatch_words)> words{};
        size_t written = 0;
        uint64_t generation = 0;
        Phase phase = Phase::Empty;
    };
    std::shared_ptr<Storage> storage_ = std::make_shared<Storage>();
public:
    struct Entry {
    private:
        friend class TCDispatchRegion;
        std::weak_ptr<Storage> owner;
        uint64_t generation = 0;
    };
    TCDispatchRegion() = default;
    TCDispatchRegion(const TCDispatchRegion &) = delete;
    TCDispatchRegion &operator=(const TCDispatchRegion &) = delete;

    bool begin() {
        auto &s = *storage_;
        if ((s.phase != Phase::Empty && s.phase != Phase::Retired) || s.generation == UINT64_MAX) return false;
        s.words.fill(0);
        s.written = 0;
        ++s.generation;
        s.phase = Phase::Writing;
        return true;
    }
    bool append_fixture(size_t offset, size_t count) {
        auto &s = *storage_;
        if (s.phase != Phase::Writing || offset != s.written || count == 0 || count > s.words.size() - s.written) return false;
        std::copy_n(tc_dispatch_words + offset, count, s.words.begin() + offset);
        s.written += count;
        return true;
    }
    bool seal(Entry *entry) {
        auto &s = *storage_;
        if (!entry || s.phase != Phase::Writing || s.written != s.words.size()) return false;
        s.phase = Phase::Ready;
        entry->owner = storage_;
        entry->generation = s.generation;
        return true;
    }
    template <typename Visitor>
    bool visit(const Entry &entry, Visitor visitor) {
        // A lease keeps storage alive for the entire simulated call.
        auto lease = storage_;
        if (lease->phase != Phase::Ready || entry.owner.lock() != lease || entry.generation != lease->generation) return false;
        lease->phase = Phase::Running;
        struct Finish {
            Storage &s;
            ~Finish() { s.phase = Phase::Ready; }
        } finish{*lease};
        visitor(static_cast<const uint32_t *>(lease->words.data()));
        return true;
    }
    bool retire() {
        auto &s = *storage_;
        if (s.phase != Phase::Writing && s.phase != Phase::Ready) return false;
        s.words.fill(0);
        s.written = 0;
        s.phase = Phase::Retired;
        return true;
    }
    bool cleared() const {
        return std::all_of(storage_->words.begin(), storage_->words.end(), [](uint32_t word) { return word == 0; });
    }
};
#endif
