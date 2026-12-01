# Interpreter runtime integration status

The source-only interpreter framework and a rewritten ARM64 native fixture
passed [Actions run 46616219666](https://github.com/sky9662/macos-on-ios-build/actions/runs/46616219666),
commit [`f523b7be0940f104d4a69d1f431ca1ff20ce92a0`](https://github.com/sky9662/macos-on-ios-build/commit/f523b7be0940f104d4a69d1f431ca1ff20ce92a0).
The framework uses ordinary host-page-aligned code data and VIXL 5.1.0; it
requests no host JIT or permission-changing API.

## Verified source pipeline

The Mac runner compiled the framework for macOS and iOS ARM64, checked exports,
platform and imports, and passed the core's 36 offset-entry oracle cases plus
ownership, lifecycle, register/vector state and rejected-instruction/budget
cases. It then rewrote an independently authored Mach-O fixture, signed that
fixture for native Mac development execution, and ran 36 comparisons through
the actual static adapter, dlsym lookup, framework and VIXL. All workflow jobs
passed. CI receives only public source and synthetic fixtures.

The public [runtime kit release](https://github.com/sky9662/macos-on-ios-build/releases/tag/tc-vixl-device-probe-46616219666-1)
contains the unsigned iOS TCI.framework, VIXL notice, independently assembled
adapter object and local conversion tools. The ZIP SHA-256 is
`1954a4049dde1c774a13d0856e2a60d53e67b052fb94719e209c1ea83a786944`.

## Local game copy status

At the user's explicit authorization, separate local copies were prepared and
the original downloaded files retained. Two modules redirect the five relevant
allocator/phase/dispatch entry instructions to the explicit interpreter bridge.
For each, original text is checked against the input except for the five
four-byte entry patches; original import stubs are unchanged. The obsolete
platform import slot performs real dlsym lookup for the adapter. No no-op JIT
export or catalog exception is supplied. The original packaging gate remains
unchanged for unadapted inputs.

The local packager combined the actual iOS framework with the checksum-verified
Mesa kit and the adapted copies. It reported zero unresolved imports and
checked all 11 Mach-O images target iOS. Packaging preserves the original code
sections of the Steam library and game engine and the validated MesaCore,
MoltenVK and OpenGLShim binary files. The local test app retains
`com.sky9662.tcmesadiagnostics`; no new app registration is requested.

No game binary, asset, local IPA, game hash, address or private report is
included in the public repository, CI or release. The locally assembled app
requires valid user signing and physical-device execution. Actual startup,
Steam initialization, emitted instruction coverage and gameplay have not been
verified. Runtime failures can be investigated through Documents/TCI.log and
the device crash report. The runtime's trust and compatibility limits remain
documented in [its README](../interpreter/runtime/README.md).
