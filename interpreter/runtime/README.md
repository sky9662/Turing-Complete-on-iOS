# Interpreter runtime bridge

This source-only experimental runtime connects explicit allocator, phase and
dispatch operations to VIXL 5.1.0 using ordinary heap data. It contains no game
content. Local modifications to independently owned copies require the user's
authorization; the current project session has authorized local copies only,
with original files retained and no DRM, Steam or platform-security changes.

## Runtime behavior

On iOS the runtime sets the initial working directory to the main executable's
parent before application threads start, after checking that the packaged
campaign, asset and translations directories exist there. The macOS-specific
startup path does not recognize an iOS app layout, so relative resource lookups
otherwise fail. Startup status is recorded in Documents/TCI.log and stderr.
The native bootstrap test covers missing directories, spaces in the app path
and a relative campaign-directory lookup.

`TCIEnter` receives an 800-byte native register frame and an operation selector.
Allocation returns host-page-aligned zeroed data, with 128 MiB per arena and 256 MiB total
limits. Persistent allocations are keyed by the calling adapter's identity.
The phase transition records a writable or sealed code range. Invocation
requires a registered, aligned entry inside that range, including interior
entries in a larger allocation. Retirement checks the original base and size.

VIXL uses a separate 64 KiB guest stack. Integer/vector entry state and NZCV/FPCR
are transferred; native SP, LR, platform register and callee-saved registers
are preserved or checked. The initial implementation preserves native FPSR;
full floating-point exception status compatibility is not established.
Execution is stepped with a fixed instruction budget. Code transfers outside
the committed range, exception/system instructions (except NOP), reserved,
unallocated and unimplemented decoder categories are rejected. The native
adapter terminates on an error instead of returning partially updated state.
Other unsupported VIXL behavior may still terminate the process.

This interprets trusted application-generated instructions, not arbitrary
downloaded code. PC bounds and phase checks do not confine data memory accesses
or prevent writes through a retained native alias. Callbacks into host code,
cross-arena branches, arbitrary threading, FPSR behavior and complete emitted
instruction coverage remain to be validated. Failures are journaled in the
app's Documents/TCI.log without instruction bytes or raw pointers.

## Static native adapters

`trampoline.s` saves native integer/vector/system state, resolves the real
`TCIEnter` export through dlsym, calls the bridge, and restores the resulting
frame. It is installed as static signed executable content, never host JIT.
The original platform JIT import slot is repurposed for real two-argument dlsym
resolution after all five relevant wrappers are redirected. No dummy JIT
export, permission-changing API, pairing record or entitlement is supplied.

`prepare_copy.py` uses LIEF 1.0.0 to add a static section and a dependency on
TCI.framework, rebuild chained fixups and redirect five entry instructions.
It refuses encrypted input and existing output paths. Source hashes must remain
unchanged, original text must match except for the five four-byte entry patches,
original import stubs must be unchanged, and the import set may only replace
the legacy JIT import with dlsym. Reports and modified binaries stay outside
the source repository. Outputs are unsigned and require valid local signing.
This is an experimental local conversion tool, not evidence of game execution.

## Validation

The runtime kit also builds HIToolboxShim from the existing virtual ANSI
keyboard implementation plus its LMGetKbdType export. GLFW requires that
function during TIS initialization. The native test uses actual CFBundle
function and data lookup for all required symbols and checks lower-case and
shifted ANSI translation through the loaded framework.
The host translation symbol is named TCTestUCKeyTranslate to avoid conflicting
with macOS Foundation's Carbon declaration. The iOS symbol remains UCKeyTranslate.

TCEvents supplies the application-defined event factory used by GLFW and an
NSApplication run/stop loop backed by the existing event-polling implementation.
Finished-launching state follows the actual application launch notification.
It is an optional dependency for the owned local app copy.
View backing-coordinate conversion uses the attached window's display scale,
falling back to the UIKit screen's actual scale before attachment.
Frame and bounds queries read the live UIKit host view. Before root-view layout,
the root content view uses the window's content area or actual screen area.
This avoids reporting an empty cached AppKit frame during GLFW initialization.
Mouse position outside the event stream reads the existing event source and
uses the window's screen-coordinate conversion. View hover tests use the real
rectangle with an exclusive upper edge.

The optional development control path is compiled with `TCI_LOCAL_CONTROL=1`
and activates only when the signed app is launched with the environment value
`TCI_LOCAL_CONTROL=1`. It accepts one bounded text command from the app's own
Documents/TCI-control.in and atomically writes an acknowledgement to
TCI-control.out. Transfer files using the already paired development Documents
service. There is no network listener, system-wide input, arbitrary selector,
shell command or instruction upload. Leave the variable unset for ordinary use.

The format is `sequence action x y`, with a strictly increasing unsigned
sequence, `status`, `move`, `down`, `up`, `right_down` or `right_up`, and finite normalized coordinates
in [0,1] measured from the screenshot's top-left. The existing application
event queue receives normal mouse events. Send move/down/up separately and
allow rendered frames between them. A `queued` acknowledgement means the event
was queued, not that the game completed an action. A later `status` reply and
fresh screenshot verify progress; no reply can indicate a blocked event loop.
Restarting without the environment variable disables the command path.
Moves with a held button generate the corresponding left/right drag event.
Right-button events are routed to the actual hit-tested content view; the
existing window implementation continues handling other event types. Opt-in
automation disables the foreground app's UIKit idle timer for continuous tests.

The observed BLR transfer to an exact exported wrap_nanosleep entry is handled
as a POSIX sleep operation with two unsigned 32-bit arguments and a local
timespec/remainder. The result is returned through W0 and execution resumes
at guest LR. No arbitrary native target is called. Native comparison covers
zero/short sleeps and an invalid timespec.
Repeated identical sleep arguments are logged once per native thread rather
than producing a growing journal entry for every sleeping-worker iteration.

An exact exported wrap_pthread_exit entry reached through BLR forwards the
guest X0 value to POSIX thread termination. A dedicated internal unwind first
destroys simulator state and releases the registry lock. The actual pthread_exit
call is outside the bridge's exception handlers so platform thread unwinding
is not swallowed by a catch-all. The native test joins a real thread, verifies
its exit value and non-return behavior, then retires the arena to check cleanup.

An exact exported wrap_clock_gettime entry reached by BLR reads CLOCK_REALTIME
with a local timespec and returns unsigned nanoseconds through X0. No guest
arguments or pointer are forwarded to clock_gettime. Native comparison checks
the result against a bracketing realtime interval and rejects both an interior
symbol address and a non-call branch to the same entry.

The production allowance is 10,000,000,000 dispatches per invocation, including
callbacks. It stays finite and is never reset by sleep or clock callbacks.
Exhaustive finite workloads can exceed the former 100,000,000-dispatch allowance.
An independent 120,000,005-dispatch loop now checks the production configuration
against a 40,000,000 arithmetic result; the original core tests retain a separate
1,000,000-dispatch override and still reject infinite loops. No additional
external target, executable mapping or data-memory permission is admitted.

At the instruction limit, the local journal records total dispatches,
successful positive-duration sleeps and dispatches since the last such sleep.
These counters distinguish waiting workers from uninterrupted computation;
the counters do not reset the instruction budget or admit another callback.

Other external interpreted transfers remain rejected. Diagnostics record the previous
branch category and register, entry-register matches and a resolved native
symbol/image name when available. They contain no generated instruction bytes
or raw addresses and must stay local with other device records.

The local conversion recognizes a fixed 0x1ff000 native thread-stack request
immediately before a direct call or tail branch to pthread_attr_setstacksize.
It rounds that request up to 0x200000 for the Apple ARM64 page size. Other
instructions and native import stubs are verified against the original.
The Apple fixture assembles the same request independently and checks the
actual pthread attribute value after conversion.

The portable core test compares 36 independently authored offset-entry calls
against a C++ oracle, checks native frame preservation and exercises invalid
lifecycle requests, external/system/reserved transfers, changed callee state
and an infinite loop bounded by the instruction budget. A reserved instruction
initially reached VIXL's abort path; the regression now requires an earlier
decoder guard to reject that category.

The Apple build must also rewrite an independently authored ARM64 Mach-O
fixture, sign it with a development ad hoc signature on the Mac runner, execute
it through the real framework and verify 36 oracle results. No commercial input
is provided to CI. The iOS framework is compiled and inspected but cannot be
executed on Windows. Runtime-kit success alone does not validate a game.

The first runtime CI run 46614237662 compiled both frameworks, passed the core
tests and rewrote/signed the native fixture, then failed because the fresh LIEF
output lacked the source executable's permission bits. Preserve ordinary source
permissions (never setuid/setgid) and require `test -x` before native execution.
The actual rewritten-fixture run remains mandatory; signing alone cannot pass
this regression.

Sources: [VIXL 5.1.0](https://github.com/Linaro/vixl/tree/5.1.0),
[Arm AAPCS64](https://github.com/ARM-software/abi-aa/blob/main/aapcs64/aapcs64.rst),
[LIEF Mach-O modification](https://lief.re/doc/stable/tutorials/11_macho_modification.html),
[Apple dlsym](https://developer.apple.com/library/archive/documentation/System/Conceptual/ManPages_iPhoneOS/man3/dlsym.3.html).

## Sparse guest data memory

The default runtime uses `TCI_SPARSE_DATA_MEMORY`. It recognizes exactly Darwin
`SVC #128` with X16 equal to 197 (mmap), 74 (mprotect) or 73 (munmap), from
[Apple's call table](https://github.com/apple-oss-distributions/xnu/blob/main/bsd/kern/syscalls.master).
It implements an owned logical address space instead of asking the device to
reserve each large region as native virtual memory. Only pages made accessible
receive zeroed heap backing. Guest addresses are not native pointers and must
be used through the interpreter; native game-interface compatibility requires
separate local-device verification.

Anonymous private reservations require zero address hint/offset, fd -1 and
exact Darwin `MAP_PRIVATE | MAP_ANON` flags. Protect accepts only NONE/READ/WRITE
inside an owned region; unmap initially requires the entire reservation.
Executable, JIT, fixed-address, file and unknown requests remain rejected.
X0 and the Darwin carry/error convention are preserved. Logical reservations
are bounded at 16 GiB each, 16 regions and 256 GiB total. Accessible and retained
backing data are each capped at 256 MiB; NONE preserves old bytes but retains
its backing charge until unmap. Code-arena limits (128/256 MiB), native stack
checks remain in place; the finite production instruction allowance is documented above. This remains trusted-code
interpretation, not a general memory sandbox.

`patch_vixl_memory.py` verifies exact normalized SHA-256 hashes for the two
Ubuntu 5.1.0-3 source files before adding an optional thread-local data hook.
The original upstream license is retained. Default/no-hook native access is
unchanged. The bridge scopes the hook to one invocation and restores it during
normal return, rejection and thread-exit unwinding. Logical reads/writes check
all pages before copying, including cross-page values; inaccessible or stale
logical addresses are rejected. Fault-tolerant read probes use the same page
permissions. Ordinary native buffers retain VIXL's existing path and stack
checks. No guest data is passed to a native mmap/protect syscall, and no new
executable mapping, JIT permission or entitlement is introduced.

Independent tests cover six large logical regions backed by six distinct pages,
distant and cross-page access, read-only/NONE changes, atomic faults, stale
pointers, caps and complete cleanup. They also reserve 256 GiB logically with
zero data backing. Actual VIXL tests verify hook reads/writes/probes, native
fallback, nested context restoration and thread isolation. The bridge tests
execute independently authored A64 load/store and syscall fixtures, including
faults and unchanged native ABI/oracles. The full native ARM64 build is required.
These tests do not establish compatibility with any commercial game.

`data_memory.h` retains the earlier native POSIX backend for host comparison
fixtures. It is not selected for the default framework. Its native permission
operations never accept executable flags; the sparse framework's import audit
also rejects mprotect, Mach protection and JIT-write APIs.

## Static application bootstrap before original main

The executable converter requires `_main` to match LC_MAIN and recognizes only
an ordinary, non-PC-relative SP subtraction or pre-indexed integer stack-pair
store as its first instruction. It redirects that instruction to a preassembled
entry in the existing signed adapter, saves the complete native entry frame,
calls the normal `TCCloudBootstrap` lifecycle entry through `TCIEnter`, restores
the frame, executes the displaced stack instruction and branches to main + 4.
Unknown instructions, PAC/BTI prologues, mismatched entries and missing lifecycle
callbacks are rejected. The original LC_MAIN and all remaining main instructions
stay unchanged. Dylib wrappers do not receive a main hook.

The callback runs after normal image initialization and before original main,
with no interpreter registry lock held across UIKit's existing fiber/run loop.
No code is generated or modified at runtime, downloaded code is not dlopened,
and normal signing remains mandatory. The independent native fixture requires
the callback before main, checks main arguments and normal return, compares both
converters byte for byte, and requires exit 70 when bootstrap refuses to resume.
