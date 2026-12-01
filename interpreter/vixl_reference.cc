// Fixed, independently authored fixtures only. VIXL is an instruction
// simulator, not a sandbox for untrusted guest code. Never accept an input file.
#include "device_probe.h"
#include "workload_fixture.h"

#include <chrono>
#include <cstdint>
#include <cstdio>
#include <memory>
#include <new>
#include <utility>

#include "aarch64/simulator-aarch64.h"
extern "C" {
#include "arm64_subset.h"
}
using namespace vixl::aarch64;

alignas(4) static constexpr uint32_t adder[] = {
    0x4a010003, 0x0a010004, 0x0a020065, 0x2a050081, 0x4a020060, 0x2a010400, 0xd65f03c0};
alignas(4) static constexpr uint32_t cmp[] = {
    0xf100141f, 0x54000062, 0xd2800020, 0xd65f03c0, 0xd2800040, 0xd65f03c0};
alignas(4) static constexpr uint32_t wide[] = {0xca010000, 0x91000400, 0xaa00fc00, 0xd65f03c0};
alignas(4) static constexpr uint32_t multiply[] = {0x9b017c00, 0xd65f03c0};

const char *tc_vixl_stage_title(TCProbeStage stage) {
    switch (stage) {
        case TCProbeDecoder: return "Decoder";
        case TCProbeStack: return "Simulated stack allocation";
        case TCProbeSimulator: return "Simulator construction";
        case TCProbeSingleInstruction: return "Single MUL + RET";
        case TCProbeFixtures: return "Correctness fixtures";
        case TCProbeBenchmark: return "10,000-call benchmark";
        case TCProbeWorkload: return "Circuit-state workload correctness";
        case TCProbeWorkloadBenchmark: return "262,144 cell-update benchmark";
        default: return "Unknown stage";
    }
}

template <size_t N>
static bool compare(Simulator &sim, const uint32_t (&words)[N],
                    uint64_t a, uint64_t b, uint64_t c, uint64_t expected) {
    TCRegisters state = {};
    state.x[0] = a;
    state.x[1] = b;
    state.x[2] = c;
    if (tc_interpret(words, N, &state, nullptr, 0, 32) != TC_OK ||
        state.x[0] != expected) {
        return false;
    }
    sim.WriteXRegister(0, a);
    sim.WriteXRegister(1, b);
    sim.WriteXRegister(2, c);
    sim.RunFrom(reinterpret_cast<const Instruction *>(words));
    return static_cast<uint64_t>(sim.ReadXRegister(0)) == expected;
}

static bool check_multiply(Simulator &sim, uint64_t input) {
    sim.WriteXRegister(0, input);
    sim.WriteXRegister(1, 19);
    sim.RunFrom(reinterpret_cast<const Instruction *>(multiply));
    return static_cast<uint64_t>(sim.ReadXRegister(0)) == input * 19;
}

static const char *run_fixtures(Simulator &sim, TCProbeCheckpoint checkpoint, void *context) {
    if (!checkpoint(context, "Running 8 full-adder cases")) return "Log write failed";
    for (uint64_t bits = 0; bits < 8; ++bits) {
        uint64_t a = bits & 1, b = (bits >> 1) & 1, c = bits >> 2;
        if (!compare(sim, adder, a, b, c, a + b + c)) return "Full-adder mismatch";
    }
    if (!checkpoint(context, "Running 1,024 branch and 1,024 wide arithmetic cases")) {
        return "Log write failed";
    }
    for (uint64_t i = 0; i < 1024; ++i) {
        if (!compare(sim, cmp, i, 0, 0, i >= 5 ? 2 : 1)) return "Branch mismatch";
        const uint64_t a = UINT64_C(0x1234567800000000) + i;
        const uint64_t b = UINT64_C(0x23456789abcdef00) - i;
        const uint64_t expected = (a ^ b) + 1;
        if (!compare(sim, wide, a, b, 0, expected | (expected << 63))) {
            return "Wide arithmetic mismatch";
        }
    }
    if (!checkpoint(context, "Running 128 MUL cases")) return "Log write failed";
    for (uint64_t i = 0; i < 128; ++i) {
        TCRegisters state = {};
        state.x[0] = i;
        state.x[1] = 19;
        if (tc_interpret(multiply, 2, &state, nullptr, 0, 16) != TC_UNSUPPORTED) {
            return "Bounded subset did not reject MUL";
        }
        if (!check_multiply(sim, i)) return "MUL mismatch";
    }
    return nullptr;
}

#ifdef TC_NATIVE_WORKLOAD
extern "C" uint64_t tc_workload(uint64_t *, uint64_t, uint64_t, uint64_t);
#endif

static uint64_t run_workload(Simulator &sim, TCWorkloadData &data,
                             size_t count, uint64_t rounds, uint64_t seed) {
    // VIXL directly accesses host data here. Only our fixed trusted kernel
    // receives a pointer to its own live buffer; this is not guest confinement.
    sim.WriteXRegister(0, reinterpret_cast<uintptr_t>(data.data() + 1));
    sim.WriteXRegister(1, count);
    sim.WriteXRegister(2, rounds);
    sim.WriteXRegister(3, seed);
    sim.RunFrom(reinterpret_cast<const Instruction *>(tc_workload_words));
    return static_cast<uint64_t>(sim.ReadXRegister(0));
}

static const char *check_workload(Simulator &sim, TCProbeCheckpoint checkpoint,
                                 void *context) {
    if (!checkpoint(context, "Checking 80 workload cases: full buffers, guards, checksum, preserved registers/SP")) {
        return "Log write failed";
    }
    const auto sp = sim.ReadXRegister(31, Reg31IsStackPointer);
    for (const size_t count : {size_t(0), size_t(1), size_t(7), size_t(64), tc_workload_cells}) {
        for (const uint64_t rounds : {UINT64_C(0), UINT64_C(1), UINT64_C(2), UINT64_C(17)}) {
            for (const uint64_t seed : {UINT64_C(0), UINT64_C(1), UINT64_MAX, UINT64_C(0x123456789abcdef)}) {
                auto actual = tc_workload_input(seed);
                auto expected = actual;
                const auto sum = tc_workload_oracle(expected.data() + 1, count, rounds, seed);
                for (int reg = 19; reg <= 29; ++reg) sim.WriteXRegister(reg, 0x12340000 + reg);
                if (run_workload(sim, actual, count, rounds, seed) != sum || actual != expected) {
                    return "Workload memory, guard or checksum mismatch";
                }
                if (sim.ReadXRegister(31, Reg31IsStackPointer) != sp) return "Workload changed SP";
                for (int reg = 19; reg <= 29; ++reg) {
                    if (sim.ReadXRegister(reg) != 0x12340000 + reg) return "Workload changed a preserved register";
                }
#ifdef TC_NATIVE_WORKLOAD
                auto native = tc_workload_input(seed);
                if (tc_workload(native.data() + 1, count, rounds, seed) != sum || native != expected) {
                    return "Native ARM64 workload disagrees with oracle";
                }
#endif
            }
        }
    }
    return nullptr;
}

static const char *benchmark_workload(Simulator &sim, TCProbeCheckpoint checkpoint,
                                     void *context, double *seconds) {
    // Prepare all input and expected state outside the timed interval. Check
    // every byte after timing. Report all samples instead of selecting the best.
    if (const char *failure = check_workload(sim, checkpoint, context)) return failure;
    if (!checkpoint(context, "Warm-up: 256 cells x 64 rounds; timing 16 calls/sample, 3 samples; setup/oracle/checks excluded")) {
        return "Log write failed";
    }
    auto warmup = tc_workload_input(1);
    run_workload(sim, warmup, tc_workload_cells, tc_workload_rounds, 1);
    double total = 0;
    for (size_t sample = 0; sample < 3; ++sample) {
        using Batch = std::array<TCWorkloadData, tc_workload_calls>;
        auto actual = std::make_unique<Batch>();
        auto expected = std::make_unique<Batch>();
        std::array<uint64_t, tc_workload_calls> sums{}, results{};
        for (size_t call = 0; call < tc_workload_calls; ++call) {
            const uint64_t seed = 1 + 2 * (call + sample * tc_workload_calls);
            (*actual)[call] = tc_workload_input(seed);
            (*expected)[call] = (*actual)[call];
            sums[call] = tc_workload_oracle((*expected)[call].data() + 1,
                tc_workload_cells, tc_workload_rounds, seed);
        }
        const auto start = std::chrono::steady_clock::now();
        for (size_t call = 0; call < tc_workload_calls; ++call) {
            results[call] = run_workload(sim, (*actual)[call], tc_workload_cells,
                tc_workload_rounds, 1 + 2 * (call + sample * tc_workload_calls));
        }
        const double elapsed = std::chrono::duration<double>(std::chrono::steady_clock::now() - start).count();
        if (*actual != *expected || results != sums) return "Timed workload mismatch";
        if (elapsed <= 0) return "Workload timer did not advance";
        total += elapsed;
        char message[256];
        constexpr uint64_t updates = tc_workload_cells * tc_workload_rounds * tc_workload_calls;
        std::snprintf(message, sizeof(message), "Sample %zu: %llu cell updates in %.6f s; %.0f updates/s; %.1f ns/update; all buffers/guards PASS",
            sample + 1, static_cast<unsigned long long>(updates), elapsed,
            updates / elapsed, elapsed * 1e9 / updates);
        if (!checkpoint(context, message)) return "Log write failed";
    }
    *seconds = total / 3;
    return nullptr;
}

const char *tc_vixl_run_stage(TCProbeStage stage, TCProbeCheckpoint checkpoint,
                              void *context, double *seconds) {
    if (stage < TCProbeDecoder || stage >= TCProbeStageCount) return "Unknown stage";
    *seconds = 0;
    try {
        // Keep the simulated stack in ordinary heap data, and keep the
        // simulator object off the dispatch worker's native thread stack.
        std::unique_ptr<Decoder> decoder;
        if (stage != TCProbeStack) {
            if (!checkpoint(context, "Constructing VIXL decoder")) return "Log write failed";
            decoder = std::make_unique<Decoder>();
            if (stage == TCProbeDecoder) {
                if (!checkpoint(context, "Destroying VIXL decoder")) return "Log write failed";
                decoder.reset();
                return nullptr;
            }
        }

        constexpr size_t stack_size = 8 * 1024;
        if (!checkpoint(context, "Allocating 8 KiB simulated stack plus VIXL guard regions")) {
            return "Log write failed";
        }
        auto stack = SimStack(stack_size).Allocate();
        const auto base = reinterpret_cast<uintptr_t>(stack.GetBase());
        const auto limit = reinterpret_cast<uintptr_t>(stack.GetLimit());
        if (base <= limit || base - limit != stack_size + 1 || base % 16 != 0) {
            return "Unexpected simulated stack bounds or alignment";
        }
        if (stage == TCProbeStack) {
            return checkpoint(context, "Releasing simulated stack") ? nullptr : "Log write failed";
        }

        if (!checkpoint(context, "Stack bounds passed. Constructing VIXL simulator on heap")) {
            return "Log write failed";
        }
        auto sim = std::make_unique<Simulator>(decoder.get(), stdout, std::move(stack));
        if (!checkpoint(context, "Simulator constructed. Checking initial guest SP")) {
            return "Log write failed";
        }
        const char *failure = nullptr;
        if (static_cast<uintptr_t>(sim->ReadXRegister(31, Reg31IsStackPointer)) != base) {
            failure = "Initial guest SP did not match the simulated stack base";
        } else if (stage == TCProbeSingleInstruction) {
            if (!checkpoint(context, "Interpreting MUL + RET (7 × 19)")) return "Log write failed";
            if (!check_multiply(*sim, 7)) failure = "MUL result did not equal 133";
        } else if (stage == TCProbeFixtures) {
            failure = run_fixtures(*sim, checkpoint, context);
        } else if (stage == TCProbeBenchmark) {
            if (!checkpoint(context, "Timing 10,000 checked MUL + RET calls")) return "Log write failed";
            const auto start = std::chrono::steady_clock::now();
            for (uint64_t i = 0; i < 10000; ++i) {
                if (!check_multiply(*sim, i)) {
                    failure = "MUL mismatch during benchmark";
                    break;
                }
            }
            *seconds = std::chrono::duration<double>(std::chrono::steady_clock::now() - start).count();
        } else if (stage == TCProbeWorkload) {
            failure = check_workload(*sim, checkpoint, context);
        } else if (stage == TCProbeWorkloadBenchmark) {
            failure = benchmark_workload(*sim, checkpoint, context, seconds);
        }
        if (failure && !checkpoint(context, failure)) return "Log write failed";
        if (!checkpoint(context, "Destroying VIXL simulator")) return "Log write failed";
        sim.reset();
        if (!checkpoint(context, "Simulator destroyed. Destroying decoder")) return "Log write failed";
        decoder.reset();
        return failure;
    } catch (const std::bad_alloc &) {
        return "VIXL allocation failed";
    }
}

#ifndef TC_DEVICE_PROBE
static int print_checkpoint(void *, const char *message) {
    std::puts(message);
    return 1;
}

int main() {
    for (int stage = 0; stage < TCProbeStageCount; ++stage) {
        const auto current = static_cast<TCProbeStage>(stage);
        double seconds = 0;
        const char *failure = tc_vixl_run_stage(current, print_checkpoint, nullptr, &seconds);
        if (failure) {
            std::fprintf(stderr, "FAIL: %s: %s\n", tc_vixl_stage_title(current), failure);
            return 1;
        }
        std::printf("PASS: %s\n", tc_vixl_stage_title(current));
        if (current == TCProbeBenchmark) std::printf("10000 fixed calls: %.6f s\n", seconds);
        if (current == TCProbeWorkloadBenchmark) std::printf("262144 cell updates/sample, mean of 3: %.6f s\n", seconds);
    }
    return 0;
}
#endif
