#!/bin/bash
# Cross-compile only changed UI/event code; preserve the verified ARM64 runtime.
set -euo pipefail
repo="$(cd "$(dirname "$0")/../.." && pwd)"
mkdir -p "$1"
out="$(cd "$1" && pwd)"
python3 "$repo/interpreter/controls/select_build.py" --require-controls
read -r kit_url kit_sha < <(python3 -c 'import sys;sys.path.insert(0,sys.argv[1]);from select_build import KIT_URL,KIT_SHA256;print(KIT_URL,KIT_SHA256)' "$repo/interpreter/controls")
curl --fail --location --retry 2 "$kit_url" -o "$out/verified-baseline.zip"
printf '%s  verified-baseline.zip\n' "$kit_sha" > "$out/baseline.sha256"
(cd "$out" && shasum -a 256 -c baseline.sha256 && unzip -tq verified-baseline.zip && unzip -q verified-baseline.zip)
mkdir -p "$out/iphoneos"
cp -R "$out/TCIRuntimeKit/TCI.framework" "$out/iphoneos/"
bash "$repo/interpreter/controls/build.sh" "$out/iphoneos"
bash "$repo/interpreter/controls/build_imgui.sh" "$out/iphoneos"
events="$out/iphoneos/TCEvents.framework"
mkdir -p "$events"
xcrun --sdk iphoneos clang -target arm64-apple-ios17.0 -fobjc-arc -O2 -Wall -Wextra -Werror -DTCI_LOCAL_CONTROL=1 -DTCI_TOUCH_CONTROLS=1 -dynamiclib -framework Foundation -framework UIKit -F "$out/iphoneos" -framework TCControls -Wl,-undefined,dynamic_lookup "$repo/interpreter/runtime/application_event.m" "$repo/interpreter/controls/text_input.m" "$repo/interpreter/controls/performance.m" "$repo/interpreter/controls/window_geometry.m" "$repo/interpreter/controls/render_probe.m" "$repo/interpreter/controls/audio_probe.m" "$repo/interpreter/controls/audio_compat.m" "$repo/interpreter/controls/imgui_engine.m" "$out/iphoneos/imgui-api/adapter.o" -lc++ "$repo/interpreter/controls/cloud_launch.m" "$repo/interpreter/controls/main_stack.m" "$repo/interpreter/controls/cursor_arrow.m" "$repo/interpreter/controls/controls_bridge.m" -install_name @rpath/TCEvents.framework/TCEvents -o "$events/TCEvents"
cp "$out/iphoneos/TCI.framework/Info.plist" "$events/Info.plist"
plutil -replace CFBundleExecutable -string TCEvents "$events/Info.plist"
plutil -replace CFBundleIdentifier -string com.sky9662.tcevents "$events/Info.plist"
xcrun lipo "$events/TCEvents" -verify_arch arm64
xcrun vtool -show-build "$events/TCEvents" | grep -i 'platform IOS'
if xcrun nm -gUj "$events/TCEvents" | grep -E '^_(TCRenderObservationForTest|TCPerformancePumpForTest)$'; then echo "Test-only export in shipped SDK" >&2; exit 1; fi
native="$(uname -m)-apple-macos14.0"
xcrun --sdk macosx clang -target "$native" -fobjc-arc -O2 -Wall -Wextra -Werror -DTCI_LOCAL_CONTROL=1 -dynamiclib -framework Foundation -Wl,-undefined,dynamic_lookup "$repo/interpreter/runtime/application_event.m" "$repo/interpreter/controls/text_input.m" "$repo/interpreter/controls/performance.m" "$repo/interpreter/controls/window_geometry.m" "$repo/interpreter/controls/audio_probe.m" "$repo/interpreter/controls/audio_compat.m" -o "$out/TCEvents-test.dylib"
xcrun --sdk macosx clang -target "$native" -fobjc-arc -O2 -Wall -Wextra -Werror -framework Foundation -framework CoreGraphics "$repo/interpreter/runtime/test_events.m" -o "$out/events-test"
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
for name in TCControls TCEvents; do
    xcrun nm -u "$out/iphoneos/$name.framework/$name" > "$out/$name-imports.txt"
    if grep -E 'pthread_jit_write|mprotect|mach_vm_protect' "$out/$name-imports.txt"; then exit 1; fi
    cp -R "$out/iphoneos/$name.framework" "$out/TCIRuntimeKit/"
done
cp "$out/iphoneos/TCControls-source.tgz" "$out/TCIRuntimeKit/"
python3 "$repo/interpreter/controls/verify_cached.py" "$out/verified-baseline.zip" "$out/TCIRuntimeKit"
baseline_commit=$(python3 -c 'import sys;sys.path.insert(0,sys.argv[1]);from select_build import BASELINE;print(BASELINE)' "$repo/interpreter/controls")
cat > "$out/TCIRuntimeKit/CONTROLS-BUILD.txt" <<NOTE
TCControls and TCEvents were compiled and their gesture/layout/event tests run on
the current native macOS host. Their iOS binaries target ARM64, iOS 17 or later.
TCI, HIToolboxShim, trampoline and conversion tools are byte-identical to the
native-ARM64-verified baseline $baseline_commit. Exact source URL and digest:
$kit_url
$kit_sha
This lane does not assert a new native ARM64 interpreter run.
TCControls-source.tgz contains the complete corresponding checkout and recipes.
Only public source/frameworks are in this kit; no game, saves or credentials.
NOTE
(cd "$out" && zip -qr TCIRuntimeKit.zip TCIRuntimeKit && shasum -a 256 TCIRuntimeKit.zip > TCIRuntimeKit.zip.sha256)
