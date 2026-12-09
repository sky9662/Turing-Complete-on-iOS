# Bounded ARM64 interpreter feasibility (historical research)

These notes describe earlier feasibility stages, not the current public setup app. The current JIT-free runtime is documented in [runtime/README.md](runtime/README.md).

This is an independently written experimental subset, not a replacement for the game's JIT or a complete AArch64 engine. It interprets immutable 32-bit A64 instruction words as data, with 31 64-bit guest registers (W writes zero-extend), a separate bounded little-endian guest data buffer, and a finite instruction budget. It accepts LSL-shifted 32/64-bit AND/ORR/EOR, immediate 32/64-bit ADD/SUB with or without NZCV flags, unsigned-offset 8/16/32/64-bit LDR/STR, 32/64-bit CBZ/CBNZ, B.cond (EQ through LE), MOVZ/MOVN/MOVK, B, and a synthetic RET boundary. All other opcodes, stack-pointer usage, indirect host calls and out-of-range guest accesses are rejected. No executable allocation or host memory alias is used. On error, discard the partial guest state.

Tests compare an independently authored full-adder fixture (all eight inputs) and memory-update loop (64 cases) against native ARM64 assembly on macOS; Linux runs the same expected outputs with sanitizers. iOS compile checks are not device runtime tests. No game content, disassembly, offsets or private records are committed. No third-party code is included. Historical reference design context: UTM SE and iSH ARM64; the retired JIT integration research is preserved in [Git history](https://github.com/sky9662/Turing-Complete-on-iOS/blob/f2bf838e1067599cb14e6f5b1f38e24196688a6f/jit/SOURCE-INTEGRATION.md).

The local audit suggests a candidate generated-code boundary; it does not establish ABI, all indirect paths, emitted opcode coverage, callbacks, complete flag semantics, stack, memory ownership, real-game performance or a lawful integration interface. This subset deliberately has none of those integrations. A broader engine should be evaluated against the real requirements before expanding this prototype. The existing packaging/JIT gate remains unchanged.

## Second feasibility round

First run 45979232930 passed both jobs (portable sanitizer tests and native ARM64 comparison / iOS compilation). Extend the isolated register model to 64-bit and all four unsigned-offset load/store widths. Test upper-half values, W zero-extension, 64-bit conditional branches, overflow and guest memory bounds. Add 1,024 wide-operation and 256 memory-width cases with independent native assembly comparisons, plus an optimized host-only timed loop comparison. The timing is a synthetic workload, not a device or game benchmark. No host pointers, executable allocations, callback integration or packaging gate changes. Instruction coverage is still deliberately small.

## Third feasibility round

Run 46121584053 passed both jobs; recorded synthetic CPU times 0.491416 s interpreted vs 0.013617 s native for 12,800,000 loop iterations. These are host-only measurements; not game or device speed. Add immediate flag-setting ADD/SUB (including CMP), integer NZCV and conditional branches EQ through LE, and MOVZ/MOVN/MOVK constants. Extend native comparison fixtures and arithmetic edge tests. The original no-SP, isolated-memory and no-host-callback constraints remain. No game ABI or code emission coverage has been established; do not claim this is a playable game.

## Fourth feasibility round: established simulator reference

Third round 46123752074 passed both existing CI jobs. Evaluate VIXL as a reference engine before further expanding our instruction subset. Upstream documentation: https://github.com/Linaro/vixl (historical mirror now redirects development to Arm GitLab); https://android.git.googlesource.com/platform/external/vixl/+/HEAD/doc/aarch64/getting-started-aarch64.md . The Linux-only test uses Ubuntu's signed libvixl-dev distribution package in the 5.1.0 series, records the exact package version and installed copyright, and fails on a different upstream series. No upstream code is copied or redistributed, and no library is packaged for iOS. This is a test dependency, not a pinned production runtime.

VIXL is designed to simulate generated A64 instructions; it is not an isolation boundary. The fixed trusted fixtures accept no external code, addresses or input files, invoke no host callbacks, and have a process timeout. Compare 2,056 shared cases against the bounded subset and test 128 MUL cases deliberately unsupported by our subset. This is a coverage feasibility check on Linux, not VIXL iOS compatibility, performance or a game integration. Before choosing a runtime, evaluate guest memory confinement, source provenance and licensing, iOS compilation and real workload needs. Retain the existing packer gate and no-host-pointer subset. No game-specific data is committed.

## Fifth feasibility round: Apple target compilation

Run 46124574967 passed all three jobs. Exact installed Linux reference was Ubuntu libvixl-dev 5.1.0-3; log confirmed 2,056 common and 128 additional MUL cases. The next CI obtains that exact source revision through signed Ubuntu source metadata, logs archive hashes, transfers only src and LICENCE through a one-day CI artifact with a SHA-256 transport check, and builds static libraries and the same trusted test executable for macOS and iOS ARM64. No executable is published. The direct compiler settings follow the distribution's build configuration (https://sources.debian.org/src/vixl/5.1.0-3/meson.build/ and meson_options.txt): explicitly enable A64 and its simulator on ARM64, select the malloc code buffer allocator. Source version is fixed; the distribution source index authenticates the archive. This is not a production dependency approval.

Run fixed fixtures on the Mac and link-only on iOS; inspect Mach-O platform and JIT-related imports. General VM imports need manual review; lack of a JIT symbol is not evidence of confinement. VIXL is not a guest-memory sandbox and must not be given arbitrary guest code or pointers. No game code, runtime integration, device test, entitlement or packaging change.

## Sixth feasibility round: fixed-call device diagnostic
Run 46125714577 passed all five jobs. Expose the existing trusted fixed fixtures through a C-callable entry point and add 10,000 checked multiply calls timed with steady_clock. Package a separate unsigned UIKit diagnostic IPA as a CI artifact, with VIXL license and checksum. No external instruction input, guest memory pointers, JIT request, game files or packaging gate change. The app uses a new diagnostic bundle identifier; existing Mesa identity is untouched. This is a fixed-call interface test, not a general guest ABI or memory sandbox. Memory confinement, stack/callback semantics and authorized game integration remain unresolved. Physical device execution and timing are not established by CI.

## Seventh round: reuse registered diagnostic identity

Run 46135440499 built the standalone VIXL device probe. At the user's request, reuse the existing TC Mesa diagnostic app identifier com.sky9662.tcmesadiagnostics for the VIXL probe to avoid needing a new registration. This is an alternate build of the same diagnostic app slot; the two IPAs cannot be installed side by side with that identifier. Sign with the same team and identifier, without a signer-generated suffix. The original Mesa IPA and framework identifiers are unchanged. Verify the final Info.plist identifier in CI. Existing provisioning availability and device installation are not established by this change. No changes to the interpreter or game integration.

## Eighth round: UIKit-first diagnostics

Run 46150400949 produced the registered-identity IPA and the user installed it. The process exited immediately on open. The previous app dispatched both the correctness fixtures and benchmark on launch, and checked results with abort(). No device crash report identifies the failing operation.

The app opens a UIKit scene and waits for a stage selection. Use **Run a stage** in order from Decoder to Benchmark. Each stage uses fresh state. The journal in Application Support saves START and checkpoints before risky operations, followed by END with the status and timing when applicable. After a crash, reopen the app, use **Copy log**, and include the last checkpoint in a device report. Event times are UTC. If the app exits before the journal appears, collect the iOS crash report to investigate startup outside the manual stages.

The probe explicitly allocates the default-sized 8 KiB simulated stack with VIXL's ordinary heap allocator and existing guard regions. It checks stack layout and 16-byte alignment, constructs the simulator object on the heap, and verifies the initial simulated SP. The single fixture interprets immutable MUL/RET words before the larger correctness and timing stages. A fixture mismatch reports FAIL. A termination inside the library leaves the last persisted checkpoint. The malloc code-buffer build setting stays enabled and the device probe requests no JIT, callbacks, permissions or executable mappings. VIXL 5.1.0 references: [simulated stack](https://github.com/Linaro/vixl/blob/5.1.0/src/aarch64/simulator-aarch64.h) and [constructor](https://github.com/Linaro/vixl/blob/5.1.0/src/aarch64/simulator-aarch64.cc).

For Turing Complete, treat the device probe as a feasibility test for interpreting generated instructions. A supported no-JIT game build or a documented code-emission and dispatch interface would allow a more direct integration test. Keep the existing game-packaging gate and the already validated Mesa renderer path. The fixed fixtures establish neither game coverage nor real workload performance.

## Build 3 physical-device result, 2026-12-01

User-reported iPhone Duo / iOS 27.2 journal, diagnostic v1.1 Build 3,
commit bcd3bd776ababd4226511637fdee7457009ac131,
[Actions run 46161194472](https://github.com/sky9662/macos-on-ios-build/actions/runs/46161194472):
all six stages PASS without enabling JIT. Decoder, 8 KiB simulated stack,
simulator construction and single MUL/RET passed; all 2,184 correctness cases
passed; 10,000 checked MUL/RET calls took 0.001549 s. This establishes the
fixed-fixture device path only. Build 2's supplied crash report concerned UIKit
Scene Lifecycle; Build 3 includes the scene delegate and requires no repeat of
that resolved startup investigation.

## Build 4: synthetic circuit-state workload

Keep stages 1-6 and the persistent journal. Add manual stages 7 (80 workload
cases) and 8 (three timed samples), diagnostic v1.2 Build 4, same bundle ID
`com.sky9662.tcmesadiagnostics`. Existing journal history is retained; START
entries carry the actual build number. On device, select stages 7 and 8 and
copy the journal. Baseline stages need repeating only for a regression.

`workload.s` is independently authored, with 21 fixed A64 words checked against
`workload_fixture.h` by `verify_workload.py`. The kernel updates 64-bit cells
over multiple rounds using loads/stores, XOR, shift, multiplication, ADDS carry,
conditional/unconditional branches and SUBS loop flags. A separate unsigned
C++ oracle defines modulo-2^64 behavior. Cases cover 0/1/7/64/256 cells,
0/1/2/17 rounds and four seeds including zero and UINT64_MAX. The first active
cell forces the carry path; other cells exercise the non-carry path. Check the
returned checksum, entire buffer (including untouched suffix and two guards),
SP and x19-x29. macOS additionally executes the assembly natively against the
same oracle. Guard checks detect fixture regressions; they are not memory
access enforcement. No arbitrary instruction input is accepted.

Stage 8 warms the simulator, then runs 16 calls x 256 cells x 64 rounds =
262,144 cell updates per sample, three samples, validating every output after
timing. Logs show each sample's seconds, updates/s and ns/update; the final
duration is the arithmetic mean of the three sample durations. Timing includes
register setup, simulator dispatch and checksum collection, excludes input
generation, reference computation, output validation and journal I/O. This is a
synthetic state-mixing workload, not an extracted game kernel or a measurement
of playable circuit speed. VIXL directly accesses the fixture-owned host
buffers; it remains unsuitable as a sandbox for untrusted guest instructions.

Windows local preflight used WSL Ubuntu 24.04 and libvixl-dev 5.1.0-3:
all eight stages passed, including 80 workload cases and three checked samples.
One host run measured 0.178533 / 0.190981 / 0.192326 s (mean 0.187280 s),
roughly 1.36-1.47 million cell updates/s. These are x86-64 host measurements;
Build 4 physical-device performance remains pending. The original bounded
subset also passed ASan/UBSan. macOS native comparison and iOS compilation are
delegated to the existing standard-runner workflow after local preflight.

Local regression found Windows CRLF checkout endings prevented Bash syntax
checks. `.gitattributes` now requires LF for shell scripts. No Mesa, GLES,
allocator, entitlement or game packaging gate changes are part of this round.

## Windows integration review, 2026-12-01

Repeated the existing read-only bundle and JIT inventory on the user's local
macOS ARM64 installation. Reports remain outside the repository. No game
executables, assets, disassembly, hashes, addresses or private records are
included in this change. The existing macOS-only JIT import gate still applies;
static wrapper names and an indirect dispatch candidate do not establish a
supported API or a callable ABI.

Before an integration can receive generated bytes, obtain a documented or
developer-supported contract for emitted instruction coverage and code length,
entry/exit register and stack conventions, data ownership and pointer lifetimes,
callbacks/indirect calls, thread behavior and code invalidation/reuse. Both
producer and dispatch sites must participate. No packaged development headers
or supported interpreter contract were identified in this local review; this
does not prove that the developer has no such interface. A developer-supported
non-JIT build or licensed source/allocator interface remains the direct route.
An independently authored backend is useful for evaluating requirements but
does not itself connect the commercial binary. Remote execution on a supported
desktop is an alternative if native integration remains unavailable.

The [official player-projects page](https://turingcomplete.game/player_projects)
documents leaderboard HTTP/CSV APIs, not an allocator or machine-code dispatch
contract. The [official contact page](https://turingcomplete.game/contact) is a
route to request a supported integration; no message was sent by this work.

Build 3 establishes VIXL execution of trusted fixed instructions on stock iOS.
Build 4's synthetic memory/flags/branch workload measures a wider independent
kernel. Neither authorizes binary patching, replacing protection APIs, Steam
changes, nor passing arbitrary game code or host pointers to VIXL. Preserve the
validated Mesa 25.0.7 / Zink / MoltenVK 1.4.2 / Metal path and GLES fallback.

## Build 4 CI correction: Apple Bash arrays

[Run 46602686247](https://github.com/sky9662/macos-on-ios-build/actions/runs/46602686247)
passed portable, Apple subset and Linux VIXL checks. The VIXL Apple job verified
all 21 instruction words and passed the macOS native/VIXL workload comparison,
then failed while linking the iOS reference with `native[@]: unbound variable`.
Apple runner Bash 3.2 treats an empty array as unset under `set -u`; Linux Bash
preflight did not expose this behavior. Keep the required subset object in the
link-input array for both SDKs and append the native assembly object/define only
on macOS. Retain strict mode. The existing two-SDK build is the regression:
macOS executes the native comparison and iOS must complete reference linking
before packaging. No change to target, dependency version or executable-memory
policy is needed.

## Build 5 source dispatch and owned code regions

Build 4 physical-device validation is recorded in
[the device results](../docs/BUILD4-DEVICE-RESULTS.md): all eight stages passed,
including the 80 workload cases and mean 0.044888 s for 262,144 updates.

Continue integration research with conservative local argument provenance
(`abi_audit.py`) and a source-only dispatch prototype, rather than waiting for
complete vendor documentation before doing more static work. The audit follows
straight-line wrapper prefixes, AAPCS64 register arguments/call clobbers and
bounded stack saves. It stops at unsupported instructions, control flow or
memory references. It reports API argument provenance and named direct-versus-
stub call counts without instructions, addresses or unrelated function names.
Reports must be outside both the repository and game input directory; output
is create-only, and input hashes are compared before/after. Ten synthetic
parser regressions include branch/unknown-operation stops, caller clobbers,
partial-width stack overlap, missing labels and changed input. Static evidence
does not recover a full C signature or a supported game interface.

The local wrapper evidence identifies a code-pointer-first transfer with no
integer argument reshuffle. Some relevant calls are direct within an image;
exported names do not automatically make those calls replaceable by a dynamic
library. Allocation/protection evidence can be investigated without importing
game code, but the persistent allocation path and the generated kernel's
actual state layout, callbacks and coverage remain unresolved. Private reports
and commercial instruction streams stay outside this repository.

Stage 9 in v1.3 Build 5 tests an independently authored source contract with
x0=code identity, x1=fixture buffer, x2=count, x3=rounds and x4=seed. Only the
first-argument dispatch shape is motivated by the wrapper evidence; the other
fixture arguments are our test design, not a recovered game signature.
The 32 fixed A64 words include ADR code-identity validation, guest stack
save/restore, a local BL/RET helper, memory updates, flags and branches.
Reassembly checks both fixtures and rejects unresolved text relocations.
On macOS, a separately assembled native tail-dispatch entry executes the same
source kernel and is checked against VIXL and the unsigned C++ oracle.

`TCDispatchRegion` owns ordinary heap data and accepts only slices of the
compiled-in fixture, never external bytes or files. Its write/seal/dispatch/
retire phases reject incomplete code, invalid ranges, foreign/expired/stale
entries, writes or retirement during dispatch, and recursive dispatch. A lease
keeps storage alive, scope cleanup restores the phase after exceptions, and
retirement clears the code words. This is a single-thread prototype; no thread
safety or sandbox for arbitrary machine code is asserted. Thirty-six fixture
calls check full buffers/guards, checksum, SP and x19-x29; a wrong code identity
must return the fixture's failure value without touching data.

Local WSL Ubuntu 24.04 / libvixl-dev 5.1.0-3 passes the ninth stage and existing
stages; the harness is also checked with ASan/UBSan (distribution VIXL itself is
not instrumented). CI additionally requires native ARM64 comparison, iOS
linking, and the existing IPA platform/import/identity checks. Physical-device
stage 9 is pending. Keep `com.sky9662.tcmesadiagnostics` and the existing journal;
only stage 9 needs a new device run in the absence of a regression. This does
not alter the game, its import gate, platform protections or Mesa/GLES paths.

ABI reference: [Arm AAPCS64](https://github.com/ARM-software/abi-aa/blob/main/aapcs64/aapcs64.rst).
