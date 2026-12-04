# Data-only static adapter conversion

The metadata report supports chained imports and bounded legacy dyld
bind/lazy/weak opcode streams, and records the image's two-level or flat
namespace. Weak coalescing is represented as weak lookup with the actual symbol
import flag retained. Unknown/threaded programs, truncated operands, invalid
ordinals, guest segment bounds and excessive repeat/operation counts are
rejected. Backward 64-bit ULEB deltas are accepted only with a destination in
the selected segment. No bind destination is accessed as a host address.
Independent linked legacy fixtures compare against LIEF binding metadata;
malformed and backward-delta fixtures run under ASan/UBSan. These reports do
not execute the reported image or replace normal loader/signature checks.

The preflight distinguishes the legacy linker-generated dyld_stub_binder from
ordinary C APIs. Darwin dlsym adds a C underscore prefix, while this loader name
has none. It is recognized only in legacy nlist/bind records with the fixed
libSystem provider, which must actually open. No export, shim function, return
value or address is fabricated; normal signing and the OS loader still bind the
image. Other strong symbols retain their existing namespace/export checks.
References: [Apple dlsym implementation](https://github.com/apple-oss-distributions/dyld/blob/main/dyld/DyldAPIs.cpp)
and [LLVM lazy-binding linker helper](https://github.com/llvm/llvm-project/blob/main/lld/MachO/SyntheticSections.cpp).

The C API ports the public runtime/prepare_copy.py algorithm to a statically
compiled library. It rewrites a known unencrypted thin ARM64 chained-fixup image
and the independently assembled bundled trampoline into unsigned bytes. It
never loads or executes the downloaded image, signs, modifies DRM/Steam checks,
requests JIT or changes platform security. Ordinary signing and installation
remain separate. This component alone does not convert/package a playable app.

The metadata C API also ports tc_windows.py's bounded macOS-to-iOS platform,
dependency, ID and rpath conversion. It removes a trailing signature as data;
the result still requires ordinary signing. It preserves section content and
addresses, existing dependency ordinals and protections. Adding the event
adapter appends a dependency instead of renumbering existing imports. Strict
LIEF layout verification remains enabled. At most15 unreferenced zero bytes
between the last referenced LINKEDIT atom and a16-aligned trailing signature
may be removed; nonzero data and larger gaps are rejected.

The audio API matches retarget_audio.py for chained import formats1/2/3 and
the matching undefined nlist symbol. Exactly one native OpenAL _alBufferData
binding in both tables is required. Only its two library ordinal fields change;
instructions, dependencies, other bindings and audio error handling are retained.
Signed inputs, repeated conversion, compressed names, missing adapters, weak
bindings and disagreeing symbol metadata are rejected.

The opt-in phone diagnostic prepares both interpreter clients and converts four
images from one completed, SHA-1-verified download receipt into a fresh job
folder. It preserves previous conversions and publishes a final images receipt
only after all four succeed. This is unsigned image data: dependency resolution,
resources, IPA packaging and playability of that newly converted app remain
separate checks. No downloaded image is loaded into the running process.

LIEF 1.0.0 official static SDKs and exact corresponding source are pinned by
size and SHA-256 in prepare_lief.py. Runtime and assembler SDK support must be
disabled. The framework contains the exact source archive, SDK provenance and
upstream notices, including vendored dependency notices omitted by the binary
SDK. Apache-2.0 and upstream component licenses are retained. No game or account
data belongs in the repository, dependency archives or CI.

The SDK's original iOS default logger tries /tmp/lief.log even when the first
operation is disable()/set_logger(). That default sink aborts on a stock device's
denied file access. patch_logging.py rebuilds only the exact upstream logging
translation unit, using the pinned spdlog headers and original compile options,
with a null default sink on all platforms. Explicit set_path is unchanged.
The archive replacement is selected by its defined symbol, not its potentially
duplicated member name; every other SDK object must remain byte-identical.
The generated source and original/patched hashes are included in the framework.
No filesystem permission or platform security behavior is altered.

Inputs and outputs are bounded; output ownership is explicit and errors clear
the result. Load-command/section protections, hook alignment and static branch
ranges are checked, with unchanged original text except the planned entries and
stack-size fix, unchanged import stubs and the expected import rename. LINKEDIT
alignment uses the same bounded trailing-pool algorithm as tc_windows.py.
The file/parser is a trusted fixed-version conversion component, not an
isolation boundary for arbitrary hostile native executables.

Independent native fixtures compare output bytes to the Python algorithm and
exercise null/oversize/truncated input, a corrupted adapter symbol offset and
C-ABI allocation/free ownership. The ARM64 native rewritten fixture must execute
against the actual interpreter runtime after ordinary ad-hoc signing on macOS.
iOS compilation or host success alone does not establish phone conversion or
playability from a freshly downloaded depot.

Import preservation reads both nlist and chained-import tables directly from
bounded file bytes, including library ordinal, weak flag and table origin.
The Symbol::library view can be ambiguous when the required legacy rename meets
an existing dlsym symbol. The native execution fixture includes that collision;
verification still requires exactly the expected on-disk imports and unchanged
text, stubs and adapter instructions. Strict LIEF layout checks are retained.

The optional phone package diagnostic adds a bounded JSON metadata report and
checks imports against the four downloaded images, exports of nine immutable
signed bundled SDK frameworks, and symbol queries on an explicit whitelist of
normal built-in OS libraries. Downloaded native code is never dlopened. Missing
libraries or strong imports stop packaging; native namespace ordinals and weak
flags remain part of the on-disk report.

When package_ipa is explicitly selected in the own-app conversion configuration,
the phone streams a stored ZIP32 IPA to a new Documents filename. It uses one
canonical Contents/Resources source tree, verifies each resource SHA-1 while
writing, retains SDK/source/license files and executable modes, and includes no
saves, download receipts, account data, profiles or _CodeSignature directories.
SDK binaries are read from the installed signed bundle and the exported IPA
still needs ordinary signing. The ZIP writer uses CRC32 and descriptors, rejects
unsafe/duplicate names, enforces count/size limits, and refuses finalization after
a failed read/write. Independent native and Python ZIP decoders verify its test
archive. This diagnostic is not the clean download/bootstrap product UI and
packaging success is not a claim that the newly generated app has been installed
or played.
