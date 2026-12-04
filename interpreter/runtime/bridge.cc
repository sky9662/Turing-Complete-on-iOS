#include "bridge.h"
#if defined(TCI_SPARSE_DATA_MEMORY)
#include "sparse_data_memory.h"
#else
#include "data_memory.h"
#endif
#include <cstdlib>
#include <cstdio>
#include <cstring>
#include <memory>
#include <mutex>
#include <string>
#include <unordered_map>
#include <sys/stat.h>
#include <unistd.h>
#include <dlfcn.h>
#include <time.h>
#include <pthread.h>
#include "aarch64/simulator-aarch64.h"
#if defined(__APPLE__)
#include <TargetConditionals.h>
#include <mach-o/dyld.h>
#include "resource_directory.h"
#endif

using namespace vixl::aarch64;
namespace {
constexpr uint64_t max_arena = 128 * 1024 * 1024;
constexpr uint64_t max_total = 256 * 1024 * 1024;
#ifndef TCI_INSTRUCTION_BUDGET
#define TCI_INSTRUCTION_BUDGET UINT64_C(10000000000)
#endif
constexpr uint64_t instruction_budget = TCI_INSTRUCTION_BUDGET;
enum class Phase { Writing, Sealed };
struct Region {
    std::unique_ptr<unsigned char, decltype(&std::free)> data{nullptr, std::free};
    uint64_t size = 0, committed_begin = 0, committed_size = 0;
    Phase phase = Phase::Writing;
};
std::mutex registry_mutex;
std::unordered_map<uintptr_t, Region> regions;
std::unordered_map<uint64_t, uintptr_t> persistent;
uint64_t total = 0;
tci::DataMemory data_memory;

void log(const char *message, uint64_t amount = 0) {
#ifndef TCI_TEST
    const char *home = std::getenv("HOME");
    if (home) {
        const std::string directory = std::string(home) + "/Documents";
        mkdir(directory.c_str(), 0700);
        const std::string path = directory + "/TCI.log";
        if (FILE *file = std::fopen(path.c_str(), "a")) {
            std::fprintf(file, "%s %llu\n", message, static_cast<unsigned long long>(amount));
            std::fflush(file);
            std::fclose(file);
        }
    }
#else
    (void)message; (void)amount;
#endif
}

[[noreturn]] void reject(const char *why) { throw why; }
struct ThreadExit { void *value; };

#if defined(__APPLE__) && TARGET_OS_IPHONE && !defined(TCI_TEST)
__attribute__((constructor)) void prepare_application_resources() {
    char executable[PATH_MAX];
    uint32_t size = sizeof(executable);
    const char *status = _NSGetExecutablePath(executable, &size) == 0
        ? prepare_resource_directory(executable) : "resource_path_too_long";
    log(status);
    std::fprintf(stderr, "TCI startup: %s\n", status);
}
#endif

class CheckedSimulator : public Simulator {
public:
    CheckedSimulator(Decoder *decoder, SimStack::Allocated stack)
        : Simulator(decoder, stdout, std::move(stack)) {}
    VIXL_NO_RETURN void VisitUnallocated(const Instruction *) override { reject("unallocated_instruction"); }
    VIXL_NO_RETURN void VisitUnimplemented(const Instruction *) override { reject("unimplemented_instruction"); }
    void VisitReserved(const Instruction *) override { reject("reserved_instruction"); }
};

class OpcodeGuard : public DecoderVisitorWithDefaults {
public:
    void VisitUnallocated(const Instruction *) override { reject("unallocated_instruction"); }
    void VisitUnimplemented(const Instruction *) override { reject("unimplemented_instruction"); }
    void VisitReserved(const Instruction *) override { reject("reserved_instruction"); }
};

bool handle_sleep_callback(CheckedSimulator &sim, uint32_t previous_word, bool &completed_positive_sleep) {
    completed_positive_sleep = false;
    // Only the observed BLR call to an exact exported wrapper entry qualifies.
    if ((previous_word & 0xfffffc1f) != 0xd63f0000) return false;
    const auto pc = reinterpret_cast<const void *>(sim.ReadPc());
    Dl_info info {};
    if (!dladdr(pc, &info) || info.dli_saddr != pc || !info.dli_sname ||
        std::strcmp(info.dli_sname, "wrap_nanosleep") != 0) return false;
    // The native wrapper truncates both inputs to unsigned 32-bit values,
    // builds a local timespec and makes one nanosleep call with a local remainder.
    const uint32_t seconds = static_cast<uint32_t>(sim.ReadXRegister(0));
    const uint32_t nanoseconds = static_cast<uint32_t>(sim.ReadXRegister(1));
    // A sleeping worker can issue this every millisecond. Record changes only.
    static thread_local uint32_t last_seconds = UINT32_MAX, last_nanoseconds = UINT32_MAX;
    if (seconds != last_seconds || nanoseconds != last_nanoseconds) {
        log("callback_sleep_seconds", seconds);
        log("callback_sleep_nanoseconds", nanoseconds);
        last_seconds = seconds;
        last_nanoseconds = nanoseconds;
    }
    const timespec requested {static_cast<time_t>(seconds), static_cast<long>(nanoseconds)};
    timespec remaining {};
    const int result = nanosleep(&requested, &remaining);
    completed_positive_sleep = result == 0 && (seconds != 0 || nanoseconds != 0);
    sim.WriteWRegister(0, static_cast<uint32_t>(result));
    sim.WritePc(reinterpret_cast<const Instruction *>(sim.ReadXRegister(30)));
    return true;
}

void handle_thread_exit_callback(CheckedSimulator &sim, uint32_t previous_word) {
    if ((previous_word & 0xfffffc1f) != 0xd63f0000) return;
    const auto pc = reinterpret_cast<const void *>(sim.ReadPc());
    Dl_info info {};
    if (!dladdr(pc, &info) || info.dli_saddr != pc || !info.dli_sname ||
        std::strcmp(info.dli_sname, "wrap_pthread_exit") != 0) return;
    // The exact native entry forwards X0 to pthread_exit. Unwind simulator and
    // registry ownership first; pthread_exit must run outside our catch-all.
    log("callback_thread_exit");
    throw ThreadExit{reinterpret_cast<void *>(sim.ReadXRegister(0))};
}

bool handle_clock_callback(CheckedSimulator &sim, uint32_t previous_word) {
    if ((previous_word & 0xfffffc1f) != 0xd63f0000) return false;
    const auto pc = reinterpret_cast<const void *>(sim.ReadPc());
    Dl_info info {};
    if (!dladdr(pc, &info) || info.dli_saddr != pc || !info.dli_sname ||
        std::strcmp(info.dli_sname, "wrap_clock_gettime") != 0) return false;
    // The zero-argument entry reads CLOCK_REALTIME into a local timespec and
    // returns seconds * 1e9 + nanoseconds modulo 2^64. No guest pointer or
    // guest-selected clock ID is passed to the host API.
    timespec value {};
    if (clock_gettime(CLOCK_REALTIME, &value) != 0) reject("realtime_clock_failed");
    const uint64_t nanoseconds = static_cast<uint64_t>(value.tv_sec) * UINT64_C(1000000000)
        + static_cast<uint64_t>(value.tv_nsec);
    sim.WriteXRegister(0, nanoseconds);
    sim.WritePc(reinterpret_cast<const Instruction *>(sim.ReadXRegister(30)));
    static thread_local bool recorded = false;
    if (!recorded) { log("callback_realtime_clock"); recorded = true; }
    return true;
}

Region &containing(uintptr_t address, uint64_t size) {
    if (!size) reject("empty_range");
    for (auto &item : regions) {
        const auto base = item.first;
        auto &region = item.second;
        if (address >= base && address - base <= region.size && size <= region.size - (address - base)) return region;
    }
    reject("unowned_range");
}

uintptr_t allocate(uint64_t size) {
    if (!size || size > max_arena || size > max_total - total) reject("allocation_limit");
    Region region;
    const long page = sysconf(_SC_PAGESIZE);
    if (page < static_cast<long>(sizeof(void *)) || (page & (page - 1))) reject("page_alignment_unavailable");
    void *storage = nullptr;
    if (posix_memalign(&storage, static_cast<size_t>(page), static_cast<size_t>(size)) != 0 || !storage) reject("allocation_failed");
    region.data.reset(static_cast<unsigned char *>(storage));
    std::memset(region.data.get(), 0, static_cast<size_t>(size));
    region.size = size;
    const uintptr_t base = reinterpret_cast<uintptr_t>(region.data.get());
    if (base % 16) reject("allocation_alignment");
    regions.emplace(base, std::move(region));
    total += size;
    log("allocate", size);
    return base;
}

void invoke(TCIFrame &frame) {
    const uintptr_t entry = frame.x[0];
    if (entry % 4) reject("unaligned_entry");
    Region &region = containing(entry, 4);
    const uintptr_t base = reinterpret_cast<uintptr_t>(region.data.get());
    if (region.phase != Phase::Sealed || entry - base < region.committed_begin ||
        entry - base - region.committed_begin > region.committed_size - 4) reject("unsealed_entry");
    auto decoder = std::make_unique<Decoder>();
    OpcodeGuard opcode_guard;
    auto sim = std::make_unique<CheckedSimulator>(decoder.get(), SimStack(64 * 1024).Allocate());
#if defined(TCI_SPARSE_DATA_MEMORY)
    struct DataAccessScope {
        Memory::ExternalDataHook previous;
        ~DataAccessScope() { Memory::SetExternalDataHook(previous); }
    } data_access_scope{Memory::SetExternalDataHook({
        [](void *context,uint64_t address,void *value,size_t size,unsigned mode) {
            return static_cast<tci::DataMemory *>(context)->access(address,value,size,mode);
        }, &data_memory})};
#endif
    decoder->PrependVisitor(&opcode_guard);
    const auto stack = sim->ReadXRegister(31, Reg31IsStackPointer);
    for (unsigned reg = 0; reg < 30; ++reg) sim->WriteXRegister(reg, frame.x[reg]);
    sim->WriteXRegister(30, reinterpret_cast<uintptr_t>(Simulator::kEndOfSimAddress));
    for (unsigned reg = 0; reg < 32; ++reg) {
        Simulator::qreg_t value;
        std::memcpy(&value, frame.q[reg], sizeof(value));
        sim->WriteVRegister(reg, value);
    }
    sim->ReadNzcv().SetRawValue(static_cast<uint32_t>(frame.nzcv));
    sim->ReadFpcr().SetRawValue(static_cast<uint32_t>(frame.fpcr));
    sim->WritePc(reinterpret_cast<const Instruction *>(entry));
    uint64_t steps = 0;
    uint64_t completed_sleeps = 0, last_completed_sleep_step = 0;
    uint32_t previous_word = 0;
    for (; sim->ReadPc() != Simulator::kEndOfSimAddress; ++steps) {
        const uintptr_t pc = reinterpret_cast<uintptr_t>(sim->ReadPc());
        const uintptr_t start = base + region.committed_begin;
        if (steps == instruction_budget) {
            log("instruction_budget_total_steps", steps);
            log("instruction_budget_completed_sleeps", completed_sleeps);
            log("instruction_budget_steps_since_sleep", steps - last_completed_sleep_step);
            reject("instruction_budget");
        }
        if (pc % 4 || pc < start || pc - start > region.committed_size - 4) {
            bool completed_positive_sleep = false;
            if (handle_sleep_callback(*sim, previous_word, completed_positive_sleep)) {
                if (completed_positive_sleep) {
                    ++completed_sleeps;
                    last_completed_sleep_step = steps;
                }
                continue;
            }
            if (handle_clock_callback(*sim, previous_word)) continue;
            handle_thread_exit_callback(*sim, previous_word);
            log("external_transfer_steps", steps);
            if ((previous_word & 0xfffffc1f) == 0xd63f0000)
                log("external_blr_register", (previous_word >> 5) & 31);
            if ((previous_word & 0xfffffc1f) == 0xd61f0000)
                log("external_br_register", (previous_word >> 5) & 31);
            if ((previous_word & 0xfffffc1f) == 0xd65f0000)
                log("external_ret_register", (previous_word >> 5) & 31);
            Dl_info info {};
            if (dladdr(reinterpret_cast<const void *>(pc), &info)) {
                if (info.dli_sname) log(info.dli_sname);
                if (info.dli_fname) {
                    const char *name = std::strrchr(info.dli_fname, '/');
                    log(name ? name + 1 : info.dli_fname);
                }
            }
            for (const auto &item : regions) {
                if (pc >= item.first && pc - item.first < item.second.size)
                    log("external_target_owned_region_sealed", item.second.phase == Phase::Sealed);
            }
            for (unsigned reg = 0; reg <= 30; ++reg)
                if (pc == frame.x[reg]) log("external_target_entry_register", reg);
            reject("external_code_transfer");
        }
        uint32_t word;
        std::memcpy(&word, reinterpret_cast<const void *>(pc), sizeof(word));
        if (word == 0xd4001001u && tci::DataMemory::recognized(sim->ReadXRegister(16))) {
            uint64_t arguments[6];
            for (unsigned r = 0; r < 6; ++r) arguments[r] = sim->ReadXRegister(r);
            const auto number = static_cast<uint64_t>(sim->ReadXRegister(16));
            const auto result = data_memory.call(number, arguments);
            sim->WriteXRegister(0, result.value);
            const uint32_t carry = UINT32_C(1) << 29;
            sim->ReadNzcv().SetRawValue((sim->ReadNzcv().GetRawValue() & ~carry) | (result.error ? carry : 0));
            sim->WritePc(reinterpret_cast<const Instruction *>(pc + 4));
            log(result.error ? "data_memory_errno" : "data_memory_success", result.error ? result.value : number);
            if (result.error) {
                log(result.reason);
                log("data_memory_request_number", number);
                log("data_memory_request_length", arguments[1]);
            }
            if (number == 197 && !result.error) log("data_reserved_bytes", data_memory.reserved_bytes());
            if (number == 74 && !result.error) log("data_accessible_bytes", data_memory.accessible_bytes());
#if defined(TCI_SPARSE_DATA_MEMORY)
            if (number == 74 && !result.error) log("data_backed_bytes", data_memory.backed_bytes());
#endif
            continue;
        }
        // Prevent simulator pseudo-host calls and privileged/system operations.
        // NOP is permitted; other system instructions require explicit review.
        if ((word & 0xff000000u) == 0xd4000000u ||
            ((word & 0xff000000u) == 0xd5000000u && word != 0xd503201fu)) reject("system_instruction");
        previous_word = word;
        sim->ExecuteInstruction();
    }
    if (sim->ReadXRegister(31, Reg31IsStackPointer) != stack) reject("guest_stack_not_restored");
    for (unsigned reg = 18; reg <= 29; ++reg) {
        if (static_cast<uint64_t>(sim->ReadXRegister(reg)) != frame.x[reg]) reject("preserved_register_changed");
    }
    // Caller-saved registers are returned; the host's platform register, LR
    // and stack are preserved. SIMD callee-save checking covers D8-D15.
    for (unsigned reg = 8; reg <= 15; ++reg) {
        const auto value = sim->ReadVRegister<Simulator::qreg_t>(reg);
        if (std::memcmp(&value, frame.q[reg], 8)) reject("preserved_vector_changed");
    }
    for (unsigned reg = 0; reg < 18; ++reg) frame.x[reg] = static_cast<uint64_t>(sim->ReadXRegister(reg));
    for (unsigned reg = 0; reg < 32; ++reg) {
        const auto value = sim->ReadVRegister<Simulator::qreg_t>(reg);
        std::memcpy(frame.q[reg], &value, sizeof(value));
    }
    frame.nzcv = sim->ReadNzcv().GetRawValue();
    frame.fpcr = sim->ReadFpcr().GetRawValue();
    log("invoke_steps", steps);
}
}

extern "C" __attribute__((visibility("default"))) int TCIEnter(TCIFrame *frame, uint32_t operation, uint64_t owner) {
    if (!frame) return 1;
    if (operation == TCIBootstrap) {
        // Normal statically signed app lifecycle, before original main. Do not
        // retain the interpreter registry lock across a UIKit run-loop yield.
        if (!owner || frame->original_sp % 16) return 1;
        auto bootstrap = reinterpret_cast<int (*)()>(dlsym(RTLD_DEFAULT,"TCCloudBootstrap"));
        return bootstrap ? bootstrap() : 1;
    }
    bool thread_exit = false;
    void *thread_exit_value = nullptr;
    try {
        std::lock_guard<std::mutex> lock(registry_mutex);
        switch (operation) {
        case TCIAllocate:
            frame->x[0] = allocate(frame->x[0]);
            break;
        case TCIPersistent: {
            if (!owner) reject("missing_owner");
            const auto existing = persistent.find(owner);
            if (existing != persistent.end()) {
                if (regions.at(existing->second).size != frame->x[0]) reject("persistent_size_changed");
                frame->x[0] = existing->second;
            } else {
                const auto base = allocate(frame->x[0]);
                try { persistent.emplace(owner, base); }
                catch (...) { total -= regions.at(base).size; regions.erase(base); throw; }
                frame->x[0] = base;
            }
            break;
        }
        case TCITransition: {
            const uintptr_t address = frame->x[0];
            const uint64_t size = frame->x[1], sealed = frame->x[2];
            if (sealed > 1) reject("invalid_phase");
            Region &region = containing(address, size);
            if (sealed) {
                if (size < 4 || size % 4 || address % 4) reject("unaligned_code_range");
                region.committed_begin = address - reinterpret_cast<uintptr_t>(region.data.get());
                region.committed_size = size;
                region.phase = Phase::Sealed;
            } else region.phase = Phase::Writing;
            log(sealed ? "seal" : "write", size);
            break;
        }
        case TCIInvoke:
            invoke(*frame);
            break;
        case TCIFree: {
            const auto found = regions.find(frame->x[0]);
            if (found == regions.end() || found->second.size != frame->x[1]) reject("invalid_free");
            for (const auto &item : persistent) if (item.second == found->first) reject("persistent_free");
            total -= found->second.size;
            std::memset(found->second.data.get(), 0, static_cast<size_t>(found->second.size));
            regions.erase(found);
            frame->x[0] = 0;
            log("free");
            break;
        }
        default: reject("unknown_operation");
        }
        return 0;
    } catch (const ThreadExit &request) {
        thread_exit = true;
        thread_exit_value = request.value;
    } catch (const char *why) {
        log(why);
#ifdef TCI_TEST
        std::fprintf(stderr, "Expected/reported bridge rejection: %s\n", why);
#endif
    }
    catch (const std::exception &) { log("bridge_exception"); }
    catch (...) { log("unknown_exception"); }
    if (thread_exit) pthread_exit(thread_exit_value);
    return 1;
}
