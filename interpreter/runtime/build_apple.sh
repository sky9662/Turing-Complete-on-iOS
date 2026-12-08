#!/bin/bash
set -euo pipefail
root="$(cd "$1" && pwd)"
libraries="$(cd "$2" && pwd)"
mkdir -p "$3"
out="$(cd "$3" && pwd)"
repo="$(cd "$(dirname "$0")/../.." && pwd)"
flags=(-std=c++17 -O2 -DNDEBUG -DTCI_SPARSE_DATA_MEMORY -DVIXL_INCLUDE_TARGET_A64 -DVIXL_INCLUDE_SIMULATOR_AARCH64 -DVIXL_CODE_BUFFER_MALLOC "-I$root/src")
xcrun --sdk macosx clang++ -std=c++17 -Wall -Wextra -Werror "$repo/interpreter/runtime/test_resource_directory.cc" -o "$out/resource-test"
"$out/resource-test"
xcrun --sdk macosx clang++ -std=c++17 -Wall -Wextra -Werror -fsanitize=address,undefined "$repo/interpreter/runtime/test_data_memory.cc" -o "$out/data-memory-test"
"$out/data-memory-test"
xcrun --sdk macosx clang++ -std=c++17 -Wall -Wextra -Werror -fsanitize=address,undefined "$repo/interpreter/runtime/test_sparse_memory.cc" -o "$out/sparse-memory-test"
"$out/sparse-memory-test"
xcrun --sdk macosx clang++ -target arm64-apple-macos14.0 "${flags[@]}" "$repo/interpreter/runtime/test_memory_hook.cc" "$libraries/macosx/libvixl.a" -o "$out/memory-hook-test"
"$out/memory-hook-test"
xcrun clang -target aarch64-none-elf -c "$repo/interpreter/runtime/trampoline.s" -o "$out/trampoline.o"
for sdk in macosx iphoneos; do
    if [ "$sdk" = macosx ]; then target=arm64-apple-macos14.0; else target=arm64-apple-ios17.0; fi
    fw="$out/$sdk/TCI.framework"
    mkdir -p "$fw"
    xcrun --sdk "$sdk" clang++ -target "$target" "${flags[@]}" -dynamiclib "$repo/interpreter/runtime/bridge.cc" "$libraries/$sdk/libvixl.a" -Wl,-exported_symbol,_TCIEnter -install_name @rpath/TCI.framework/TCI -o "$fw/TCI"
    cat > "$fw/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.sky9662.tci</string>
<key>CFBundleExecutable</key><string>TCI</string>
<key>CFBundlePackageType</key><string>FMWK</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleShortVersionString</key><string>0.1</string>
</dict></plist>
PLIST
    cp "$root/LICENCE" "$fw/VIXL-LICENCE"
    keyboard="$out/$sdk/HIToolboxShim.framework"
    mkdir -p "$keyboard"
    keyboard_source="$repo/diagnostics/keyboard.m"
    if [ "$sdk" = macosx ]; then keyboard_source="$repo/interpreter/runtime/keyboard_host_fixture.m"; fi
    xcrun --sdk "$sdk" clang -target "$target" -fobjc-arc -dynamiclib -framework Foundation "$keyboard_source" "$repo/interpreter/runtime/keyboard_type.m" -install_name @rpath/HIToolboxShim.framework/HIToolboxShim -o "$keyboard/HIToolboxShim"
    cp "$fw/Info.plist" "$keyboard/Info.plist"
    plutil -replace CFBundleExecutable -string HIToolboxShim "$keyboard/Info.plist"
    plutil -replace CFBundleIdentifier -string com.apple.HIToolbox "$keyboard/Info.plist"
    xcrun nm -gUj "$keyboard/HIToolboxShim" | grep -Fx _LMGetKbdType
    xcrun lipo "$fw/TCI" -verify_arch arm64
    xcrun nm -gUj "$fw/TCI" | grep -Fx _TCIEnter
    xcrun nm -u "$fw/TCI" > "$out/$sdk/imports.txt"
    # Logical data uses bounded heap pages, without native protection changes.
    if grep -E 'pthread_jit_write|mprotect|mach_vm_protect' "$out/$sdk/imports.txt"; then exit 1; fi
    if [ "$sdk" = iphoneos ]; then xcrun vtool -show-build "$fw/TCI" | grep -i 'platform IOS'; fi
done
xcrun --sdk macosx clang -target arm64-apple-macos14.0 -fobjc-arc -framework Foundation "$repo/interpreter/runtime/test_keyboard.m" -o "$out/keyboard-test"
"$out/keyboard-test" "$out/macosx/HIToolboxShim.framework"
events="$out/iphoneos/TCEvents.framework"
mkdir -p "$events"
bash "$repo/interpreter/controls/build.sh" "$out/iphoneos"
bash "$repo/interpreter/controls/build_imgui.sh" "$out/iphoneos"
xcrun --sdk iphoneos clang -target arm64-apple-ios17.0 -fobjc-arc -O2 -Wall -Wextra -Werror -DTCI_LOCAL_CONTROL=1 -DTCI_TOUCH_CONTROLS=1 -dynamiclib -framework Foundation -framework UIKit -F "$out/iphoneos" -framework TCControls -Wl,-undefined,dynamic_lookup "$repo/interpreter/runtime/application_event.m" "$repo/interpreter/controls/text_input.m" "$repo/interpreter/controls/performance.m" "$repo/interpreter/controls/window_geometry.m" "$repo/interpreter/controls/render_probe.m" "$repo/interpreter/controls/audio_probe.m" "$repo/interpreter/controls/audio_compat.m" "$repo/interpreter/controls/imgui_engine.m" "$out/iphoneos/imgui-api/adapter.o" -lc++ "$repo/interpreter/controls/cloud_launch.m" "$repo/interpreter/controls/main_stack.m" "$repo/interpreter/controls/cursor_arrow.m" "$repo/interpreter/controls/controls_bridge.m" -install_name @rpath/TCEvents.framework/TCEvents -o "$events/TCEvents"
cp "$out/iphoneos/TCI.framework/Info.plist" "$events/Info.plist"
plutil -replace CFBundleExecutable -string TCEvents "$events/Info.plist"
plutil -replace CFBundleIdentifier -string com.sky9662.tcevents "$events/Info.plist"
xcrun vtool -show-build "$events/TCEvents" | grep -i 'platform IOS'
if xcrun nm -gUj "$events/TCEvents" | grep -E '^_(TCRenderObservationForTest|TCPerformancePumpForTest)$'; then echo "Test-only export in shipped SDK" >&2; exit 1; fi
xcrun --sdk macosx clang -target arm64-apple-macos14.0 -fobjc-arc -O2 -Wall -Wextra -Werror -DTCI_LOCAL_CONTROL=1 -dynamiclib -framework Foundation -Wl,-undefined,dynamic_lookup "$repo/interpreter/runtime/application_event.m" "$repo/interpreter/controls/text_input.m" "$repo/interpreter/controls/performance.m" "$repo/interpreter/controls/window_geometry.m" "$repo/interpreter/controls/audio_probe.m" "$repo/interpreter/controls/audio_compat.m" -o "$out/TCEvents-test.dylib"
xcrun --sdk macosx clang -target arm64-apple-macos14.0 -fobjc-arc -O2 -Wall -Wextra -Werror -framework Foundation -framework CoreGraphics "$repo/interpreter/runtime/test_events.m" -o "$out/events-test"
"$out/events-test" "$out/TCEvents-test.dylib"
native_geometry="$(uname -m)-apple-macos14.0"
xcrun --sdk macosx clang -target "$native_geometry" -fobjc-arc -O2 -Wall -Wextra -Werror -dynamiclib -framework Foundation -framework CoreGraphics "$repo/interpreter/controls/window_geometry.m" -o "$out/geometry-test.dylib"
xcrun --sdk macosx clang -target "$native_geometry" -fobjc-arc -O2 -Wall -Wextra -Werror -framework Foundation -framework CoreGraphics "$repo/interpreter/controls/tests/window_geometry.m" -o "$out/geometry-test"
"$out/geometry-test" "$out/geometry-test.dylib"
xcrun --sdk macosx clang -target "$native_geometry" -fobjc-arc -O2 -Wall -Wextra -Werror -DTCI_LAUNCH_TEST=1 -dynamiclib -framework Foundation -Wl,-undefined,dynamic_lookup "$repo/interpreter/controls/cloud_launch.m" "$repo/interpreter/controls/main_stack.m" -o "$out/cloud-launch-test.dylib"
xcrun --sdk macosx clang -target "$native_geometry" -fobjc-arc -O2 -Wall -Wextra -Werror -framework Foundation "$repo/interpreter/controls/tests/cloud_launch.m" -o "$out/cloud-launch-test"
"$out/cloud-launch-test" "$out/cloud-launch-test.dylib"
"$out/cloud-launch-test" "$out/cloud-launch-test.dylib" early
"$out/cloud-launch-test" "$out/cloud-launch-test.dylib" shared
"$out/cloud-launch-test" "$out/cloud-launch-test.dylib" bootstrap
# Test the core, including rejected control transfers and bounded loops.
xcrun --sdk macosx clang++ -target arm64-apple-macos14.0 "${flags[@]}" -DTCI_TEST -DTCI_INSTRUCTION_BUDGET=1000000 "$repo/interpreter/runtime/bridge.cc" "$repo/interpreter/runtime/test_bridge.cc" "$libraries/macosx/libvixl.a" -Wl,-export_dynamic -o "$out/core-test"
"$out/core-test"
# Exercise a finite workload beyond the former 100M limit with the actual
# production allowance. The small-budget core above still rejects infinite code.
xcrun --sdk macosx clang -target arm64-apple-macos14.0 -c "$repo/interpreter/runtime/long_budget.s" -o "$out/long-budget.o"
python3 "$repo/interpreter/runtime/verify_long_budget.py" "$out/long-budget.o"
xcrun --sdk macosx clang++ -target arm64-apple-macos14.0 "${flags[@]}" -DTCI_TEST "$repo/interpreter/runtime/bridge.cc" "$repo/interpreter/runtime/test_long_budget.cc" "$libraries/macosx/libvixl.a" -Wl,-export_dynamic -o "$out/long-budget-test"
"$out/long-budget-test"
python3 -m venv "$out/python"
"$out/python/bin/python" -m pip install --disable-pip-version-check lief==1.0.0
# Native executable and wrappers are independent source; no commercial input.
fixture="$out/native-fixture"
mkdir -p "$fixture/Frameworks"
cp -R "$out/macosx/TCI.framework" "$fixture/Frameworks/"
xcrun --sdk macosx clang -target arm64-apple-macos14.0 -O0 -include stdlib.h -c "$repo/interpreter/runtime/fixture_wrappers.c" -o "$fixture/wrappers.o"
xcrun --sdk macosx clang -target arm64-apple-macos14.0 -c "$repo/interpreter/runtime/fixture_stack.s" -o "$fixture/stack.o"
xcrun --sdk macosx clang++ -target arm64-apple-macos14.0 -std=c++17 -O2 "$repo/interpreter/runtime/fixture_main.cc" "$fixture/wrappers.o" "$fixture/stack.o" -Wl,-export_dynamic -Wl,-fixup_chains -o "$fixture/original"
"$out/python/bin/python" "$repo/interpreter/runtime/prepare_copy.py" "$fixture/original" --output "$fixture/patched" --report "$fixture/audit.json" --trampoline "$out/trampoline.o"
"$out/iphoneos/converter-host/converter-test" "$fixture/original" "$out/trampoline.o" "$fixture/cpp-patched" "$fixture/patched"
xcrun --sdk macosx clang -target arm64-apple-macos14.0 -O0 "$repo/interpreter/controls/converter/legacy_fixture.c" -Wl,-no_fixup_chains -Wl,-undefined,dynamic_lookup -o "$fixture/legacy"
xcrun --sdk macosx clang -target arm64-apple-macos14.0 -O0 "$repo/interpreter/controls/converter/legacy_fixture.c" -Wl,-no_fixup_chains -Wl,-flat_namespace -Wl,-undefined,dynamic_lookup -o "$fixture/legacy-flat"
"$out/python/bin/python" "$repo/interpreter/controls/converter/test_metadata.py" "$out/iphoneos/converter-host/metadata-test" "$fixture/cpp-patched" "$fixture/legacy"
test -x "$fixture/patched"
codesign --force --sign - "$fixture/Frameworks/TCI.framework/TCI"
codesign --force --sign - "$fixture/patched"
codesign --verify --strict "$fixture/patched"
"$fixture/patched"
if TC_BOOTSTRAP_REJECT=1 "$fixture/patched"; then exit 1; else test "$?" -eq 70; fi
codesign --force --sign - "$fixture/cpp-patched"
codesign --verify --strict "$fixture/cpp-patched"
"$fixture/cpp-patched"
if TC_BOOTSTRAP_REJECT=1 "$fixture/cpp-patched"; then exit 1; else test "$?" -eq 70; fi
kit="$out/TCIRuntimeKit"
mkdir -p "$kit"
cp -R "$out/iphoneos/TCI.framework" "$kit/"
cp -R "$out/iphoneos/HIToolboxShim.framework" "$kit/"
cp -R "$out/iphoneos/TCEvents.framework" "$kit/"
cp -R "$out/iphoneos/TCControls.framework" "$kit/"
cp "$out/iphoneos/TCControls-source.tgz" "$kit/"
cp "$out/trampoline.o" "$repo/interpreter/runtime/prepare_copy.py" "$repo/scripts/tc_windows.py" "$kit/"
cp "$repo/interpreter/runtime/README.md" "$kit/README.md"
(cd "$out" && zip -qr TCIRuntimeKit.zip TCIRuntimeKit && shasum -a 256 TCIRuntimeKit.zip > TCIRuntimeKit.zip.sha256)
