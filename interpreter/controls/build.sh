#!/bin/bash
set -euo pipefail
source_dir="$(cd "$(dirname "$0")" && pwd)"
python3 - "$source_dir/../runtime/local_control.m" <<'PY'
import pathlib, re, sys
source = pathlib.Path(sys.argv[1]).read_text()
width = int(re.search(r'%([0-9]+)s %lf %lf', source).group(1))
commands = re.findall(r'"([a-z_]+)"', source.split('const char *uiActions[] = {', 1)[1].split('};', 1)[0])
assert commands and len(set(commands)) == len(commands)
assert all(len(command) <= width for command in commands), 'Test command exceeds the bounded parser width'
print(f'PASS: {len(commands)} app-local test commands fit the bounded parser')
PY
mkdir -p "$1"
out="$(cd "$1" && pwd)"
python3 "$source_dir/prepare_imgui.py" "$out/imgui-api"
bash "$source_dir/tests/imgui/check.sh" "$out/imgui-host" "$out/imgui-api"
bash "$source_dir/tests/render_probe/check.sh" "$out/render-observation-host"
bash "$source_dir/tests/catalog/check.sh" "$out/catalog-early"
sdk="$(xcrun --sdk iphoneos --show-sdk-path)"
fw="$out/TCControls.framework"
mkdir -p "$fw"
bash "$source_dir/steam/build_decoder.sh" "$out/chunk-ios" arm64-apple-ios17.0 iphoneos
bash "$source_dir/converter/build.sh" "$out/converter-ios" iphoneos arm64-apple-ios17.0
xcrun clang -target aarch64-none-elf -c "$source_dir/../runtime/trampoline.s" -o "$fw/trampoline.o"
xcrun --sdk iphoneos swiftc -target arm64-apple-ios17.0 -sdk "$sdk" -swift-version 5 -O \
    -emit-library -module-name TCControls -import-objc-header "$source_dir/TCControlsBridge.h" \
    "$source_dir"/*.swift "$source_dir"/steam/*.swift "$out/chunk-ios/libTCSteamChunk.a" "$out/converter-ios/libTCConverter.a" \
    -Xlinker -load_hidden -Xlinker "$out/converter-ios/libLIEF-private.a" -lc++ -lz -llzma -Xlinker -undefined -Xlinker dynamic_lookup \
    -Xlinker -install_name -Xlinker @rpath/TCControls.framework/TCControls -o "$fw/TCControls"
cat > "$fw/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.sky9662.tccontrols</string>
<key>CFBundleExecutable</key><string>TCControls</string>
<key>CFBundlePackageType</key><string>FMWK</string>
<key>CFBundleVersion</key><string>178</string>
<key>CFBundleShortVersionString</key><string>0.1</string>
<key>MinimumOSVersion</key><string>17.0</string>
</dict></plist>
PLIST
xcrun --sdk macosx swiftc -swift-version 5 -O "$source_dir/TCAppIcons.swift" "$source_dir/icons/main.swift" -o "$out/icon-render"
"$out/icon-render" "$fw/AppIcons"
cp "$source_dir/LICENSE" "$source_dir/LICENSE-BCD.md" "$source_dir/THIRD-PARTY-NOTICES.md" "$source_dir/README.md" "$fw/"
cp "$out/imgui-api/LICENSE.txt" "$fw/LICENSE-ImGui.txt"
cp "$out/imgui-api/ImGui-API-source.tar.gz" "$out/imgui-api/ImGui-API-provenance.json" "$fw/"
cp "$source_dir/steam/LICENSE-EXCEPTION.md" "$fw/"
cmp "$source_dir/steam/LICENSE-Zstandard.txt" "$out/chunk-ios/dependency/zstd-1.6.0/LICENSE"
cp "$source_dir/steam/LICENSE-Zstandard.txt" "$fw/"
cp "$out/chunk-ios/dependency/zstd-1.6.0.tar.gz" "$fw/Zstandard-source.tar.gz"
cp "$out/converter-ios/dependency/LIEF-source.tar.gz" "$out/converter-ios/dependency/LICENSES-LIEF.txt" "$out/converter-ios/dependency/LIEF-provenance.json" "$fw/"
cp "$out/converter-ios/dependency/logging-patch/logging.cpp" "$fw/LIEF-logging-patch.cpp"
cp "$out/converter-ios/dependency/logging-patch/source-patch.json" "$fw/LIEF-logging-source-patch.json"
cp "$out/converter-ios/libLIEF-private.json" "$fw/LIEF-logging-object-patch.json"
xcrun lipo "$fw/TCControls" -verify_arch arm64
xcrun vtool -show-build "$fw/TCControls" | grep -i 'platform IOS'
xcrun nm -gUj "$fw/TCControls" | grep -Fx _TCInstallTouchControls
xcrun nm -gUj "$fw/TCControls" | grep -Fx _TCMakeSetupController
xcrun nm -gUj "$fw/TCControls" | grep -Fx _TCTouchControlsTestAction
xcrun nm -gUj "$fw/TCControls" | grep -Fx _TCApplyPendingCloudBeforeGame
if xcrun nm -gUj "$fw/TCControls" | grep -Eq '^_(ZSTD|FSE|HUF|XXH)'; then
    echo 'Decoder dependency symbols must remain private to TCControls' >&2
    exit 1
fi
if xcrun nm -gUj "$fw/TCControls" | grep -Eq '^__Z.*4LIEF|^_lief_'; then
    echo 'Conversion SDK symbols must remain private to TCControls' >&2
    exit 1
fi
# Full corresponding source, including modifications and build recipes.
git -C "$source_dir/../.." archive --format=tar.gz -o "$out/TCControls-source.tgz" HEAD
# Host tests exercise the actual persistence and gesture/press rules, not a UI mock.
xcrun --sdk macosx swiftc -swift-version 5 -O "$source_dir/BCDTouchCore.swift" "$source_dir/TCBuiltInLayouts.swift" "$source_dir/TCLayoutStore.swift" "$source_dir/TCLayoutLibrary.swift" "$source_dir/TCLayoutSyncStore.swift" "$source_dir/TCMachOInput.swift" "$source_dir/TCBindingLookup.swift" "$source_dir/TCConversionPaths.swift" "$source_dir/TCTouchpadLogic.swift" "$source_dir/TCEditorGeometry.swift" "$source_dir/tests/main.swift" -o "$out/controls-test"
"$out/controls-test" "$out/controls-test-data"
xcrun --sdk macosx swiftc -swift-version 5 -O "$source_dir/TCGameBundleInfo.swift" "$source_dir/tests/bundle_info/main.swift" -o "$out/bundle-info-test"
"$out/bundle-info-test"
xcrun --sdk macosx swiftc -swift-version 5 -O "$source_dir/TCStoredZIP.swift" "$source_dir/tests/zip/main.swift" -o "$out/zip-test"
"$out/zip-test" "$out/zip-test-data"
python3 "$source_dir/tests/zip/verify.py" "$out/zip-test-data"
bash "$source_dir/converter/build.sh" "$out/converter-host" macosx "$(uname -m)-apple-macos14.0"
xcrun --sdk macosx clang -std=c11 -Wall -Wextra -Werror "$source_dir/tests/input_state.c" -o "$out/input-state-test"
"$out/input-state-test"
xcrun --sdk macosx clang -std=c11 -Wall -Wextra -Werror -fsanitize=address,undefined "$source_dir/steam/SecureInstallTree.c" "$source_dir/tests/secure_tree.c" -o "$out/secure-tree-test"
"$out/secure-tree-test"
xcrun --sdk macosx swiftc -swift-version 5 -O "$source_dir/steam/TCCloudStore.swift" "$source_dir/steam/TCProgressRows.swift" "$source_dir/tests/cloud/main.swift" -o "$out/cloud-store-test"
"$out/cloud-store-test" "$out/cloud-test-data"
xcrun --sdk macosx swiftc -swift-version 5 -O "$source_dir/steam/TCCloudCheckpoint.swift" "$source_dir/steam/TCProgressRows.swift" "$source_dir/tests/cloud_checkpoint/main.swift" -o "$out/cloud-checkpoint-test"
"$out/cloud-checkpoint-test"
native_activity="$(uname -m)-apple-macos14.0"
xcrun --sdk macosx clang -target "$native_activity" -fobjc-arc -O2 -Wall -Wextra -Werror -DTCI_ACTIVITY_TEST=1 -dynamiclib -framework Foundation -Wl,-undefined,dynamic_lookup "$source_dir/performance.m" -o "$out/activity-pump-test.dylib"
xcrun --sdk macosx clang -target "$native_activity" -fobjc-arc -O2 -Wall -Wextra -Werror -framework Foundation -Wl,-export_dynamic "$source_dir/tests/activity_pump/main.m" -o "$out/activity-pump-test"
"$out/activity-pump-test" "$out/activity-pump-test.dylib"
TCI_FRAME_PUMP=0 "$out/activity-pump-test" "$out/activity-pump-test.dylib"
# Compile the real CM/auth/Cloud transport on the host too, with offline wire
# fixtures. No Keychain item, Steam account or live network request is used.
bash "$source_dir/steam/build_decoder.sh" "$out/chunk-host" "$(uname -m)-apple-macos14.0" macosx
steam_link=(-import-objc-header "$source_dir/steam/SteamChunkBridge.h" "$out/chunk-host/libTCSteamChunk.a" -lz -llzma)
steam_host=()
for file in "$source_dir"/steam/*.swift; do
    case "$(basename "$file")" in TCCloudModel.swift|SteamQRAuth.swift) ;; *) steam_host+=("$file");; esac
done
xcrun --sdk macosx swiftc -target "$(uname -m)-apple-macos14.0" -swift-version 5 -O "${steam_host[@]}" "${steam_link[@]}" "$source_dir/tests/cloud_transport/main.swift" -o "$out/cloud-transport-test"
"$out/cloud-transport-test"
xcrun --sdk macosx swiftc -target "$(uname -m)-apple-macos14.0" -swift-version 5 -O "${steam_host[@]}" "${steam_link[@]}" "$source_dir/tests/auth/main.swift" -o "$out/steam-auth-test"
"$out/steam-auth-test"
xcrun --sdk macosx swiftc -target "$(uname -m)-apple-macos14.0" -swift-version 5 -O "${steam_host[@]}" "${steam_link[@]}" "$source_dir/tests/content_authorization/main.swift" -o "$out/steam-content-auth-test"
"$out/steam-content-auth-test"
xcrun --sdk macosx swiftc -target "$(uname -m)-apple-macos14.0" -swift-version 5 -O "${steam_host[@]}" "${steam_link[@]}" "$source_dir/tests/content_download/main.swift" -o "$out/steam-content-download-test"
"$out/steam-content-download-test" "$source_dir/tests/content_download/fixture.json" "$out/install-test-data"
xcrun --sdk macosx swiftc -target "$(uname -m)-apple-macos14.0" -swift-version 5 -O "${steam_host[@]}" "${steam_link[@]}" "$source_dir/tests/content/main.swift" -o "$out/steam-content-test"
"$out/steam-content-test" "$source_dir/tests/content/chunks.json"

xcrun --sdk macosx clang -std=c11 -Wall -Wextra -Werror -fsanitize=address,undefined "$source_dir/tests/audio_pcm.c" -o "$out/audio-pcm-test"
"$out/audio-pcm-test"
python3 "$source_dir/tests/test_audio_retarget.py"
python3 "$source_dir/tests/test_imgui_retarget.py"
