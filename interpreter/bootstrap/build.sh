#!/bin/bash
# Source-only setup IPA. All downloads here are fixed public open-source SDKs.
set -euo pipefail
source_dir="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$2"
out="$(cd "$2" && pwd)"
runtime="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
sdk="$(xcrun --sdk iphoneos --show-sdk-path)"
repo_slug="${GITHUB_REPOSITORY:-sky9662/Turing-Complete-on-iOS}"
curl --fail --location --retry 2 "https://github.com/$repo_slug/raw/48ba14f901074def868e461626f4673c5c72434a/build-dependencies/TCMesaRuntimeKit.zip" -o "$out/mesa.zip"
printf '%s  mesa.zip\n' 20f960226297f59db95399ede195e906f0df1984529d8fec2a4c0474af1a264e > "$out/mesa.sha256"
(cd "$out" && shasum -a 256 -c mesa.sha256)
python3 - "$runtime" "$out" <<'PY'
import pathlib,sys,zipfile
root=pathlib.Path(sys.argv[2])
for source,folder in [(pathlib.Path(sys.argv[1]),'runtime'),(root/'mesa.zip','mesa')]:
    with zipfile.ZipFile(source) as archive:
        assert archive.testzip() is None and sum(e.file_size for e in archive.infolist())<=256*1024*1024
        for entry in archive.infolist():
            path=pathlib.PurePosixPath(entry.filename)
            assert not path.is_absolute() and '..' not in path.parts and '\\' not in entry.filename
            assert entry.external_attr>>16 & 0o170000 != 0o120000
        archive.extractall(root/folder)
PY
kit="$out/runtime/TCIRuntimeKit"
version=$(/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' "$kit/TCControls.framework/Info.plist")
python3 "$source_dir/package.py" "$out" "$kit" "$out/mesa" "$version"
app="$out/Payload/TuringComplete.app"
frameworks="$app/Frameworks"
links=()
for name in AppKitShim CocoaShim OpenGLShim HIToolboxShim MesaCore MoltenVK TCI TCEvents TCControls; do links+=(-framework "$name");done
xcrun --sdk iphoneos clang -target arm64-apple-ios17.0 -isysroot "$sdk" -fobjc-arc -O2 -Wall -Wextra -Werror \
    -framework UIKit -framework Foundation -F "$frameworks" "${links[@]}" \
    -Wl,-rpath,@executable_path/Frameworks "$source_dir/main.m" -o "$app/TCSetup"
xcrun vtool -show-build "$app/TCSetup" | grep -i 'platform IOS'
xcrun lipo "$app/TCSetup" -verify_arch arm64
xcrun nm -u "$app/TCSetup" > "$out/setup-imports.txt"
grep -F _TCMakeSetupController "$out/setup-imports.txt"
if grep -E 'pthread_jit_write|mprotect|mach_vm_protect' "$out/setup-imports.txt";then exit 1;fi
(cd "$out" && zip -qr TuringComplete-Setup.ipa Payload && shasum -a 256 TuringComplete-Setup.ipa > TuringComplete-Setup.ipa.sha256)
python3 "$source_dir/verify.py" "$out/TuringComplete-Setup.ipa" "$version"
