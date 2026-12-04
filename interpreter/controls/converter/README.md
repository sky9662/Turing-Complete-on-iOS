# Data-only static adapter conversion

The C API ports the public runtime/prepare_copy.py algorithm to a statically
compiled library. It rewrites a known unencrypted thin ARM64 chained-fixup image
and the independently assembled bundled trampoline into unsigned bytes. It
never loads or executes the downloaded image, signs, modifies DRM/Steam checks,
requests JIT or changes platform security. Ordinary signing and installation
remain separate. This component alone does not convert/package a playable app.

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
