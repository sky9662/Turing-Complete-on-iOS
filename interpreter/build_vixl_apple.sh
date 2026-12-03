#!/bin/bash
set -euo pipefail
root="$(cd "$1" && pwd)"
out="$2"
mkdir -p "$out"
out="$(cd "$out" && pwd)"
repo="$(cd "$(dirname "$0")/.." && pwd)"
python3 "$repo/interpreter/runtime/patch_vixl_memory.py" "$root"
python3 "$repo/interpreter/verify_workload.py" --clang "$(xcrun --find clang)"
test -f "$root/LICENCE"
test -f "$root/src/aarch64/simulator-aarch64.cc"
flags=(-std=c++17 -O2 -DNDEBUG -DVIXL_INCLUDE_TARGET_A64 -DVIXL_INCLUDE_SIMULATOR_AARCH64 -DVIXL_CODE_BUFFER_MALLOC "-I$root/src")
sources=("$root"/src/*.cc "$root"/src/aarch64/*.cc)
for sdk in macosx iphoneos; do
    if [ "$sdk" = macosx ]; then target=arm64-apple-macos14.0; else target=arm64-apple-ios17.0; fi
    dir="$out/$sdk"
    mkdir -p "$dir"
    objects=()
    for source in "${sources[@]}"; do
        obj="$dir/$(basename "$source" .cc).o"
        test ! -e "$obj"
        xcrun --sdk "$sdk" clang++ -target "$target" "${flags[@]}" -c "$source" -o "$obj"
        objects+=("$obj")
    done
    xcrun --sdk "$sdk" libtool -static -o "$dir/libvixl.a" "${objects[@]}"
    xcrun --sdk "$sdk" clang -target "$target" -std=c11 -O2 -c "$repo/interpreter/arm64_subset.c" -o "$dir/subset.o"
    # Bash 3.2 on Apple runners treats empty arrays as unset under set -u.
    # Keep a required input in this array on both SDK paths.
    native=("$dir/subset.o")
    if [ "$sdk" = macosx ]; then
        xcrun --sdk "$sdk" clang -target "$target" -c "$repo/interpreter/workload.s" -o "$dir/workload.o"
        native+=(-DTC_NATIVE_WORKLOAD "$dir/workload.o")
        xcrun --sdk "$sdk" clang -target "$target" -c "$repo/interpreter/dispatch_fixture.s" -o "$dir/dispatch-fixture.o"
        native+=("$dir/dispatch-fixture.o")
    fi
    xcrun --sdk "$sdk" clang++ -target "$target" "${flags[@]}" "${native[@]}" "$repo/interpreter/vixl_reference.cc" "$dir/libvixl.a" -o "$dir/reference"
    xcrun lipo "$dir/reference" -verify_arch arm64
    xcrun vtool -show-build "$dir/reference"
    xcrun nm -u "$dir/reference" > "$dir/imports.txt"
    if grep -E 'pthread_jit_write|MAP_JIT' "$dir/imports.txt"; then exit 1; fi
    # General VM imports may have legitimate non-executable uses. Inventory them
    # for review; absence of imports alone does not prove runtime behavior.
    grep -E 'mmap|mprotect|mach_vm|vm_protect' "$dir/imports.txt" || true
    if [ "$sdk" = macosx ]; then "$dir/reference"; else
        xcrun vtool -show-build "$dir/reference" | grep -i 'platform IOS'
    fi
done
cp "$root/LICENCE" "$out/VIXL-LICENCE"
