#!/bin/bash
set -euo pipefail
source_dir="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$1"
out="$(cd "$1" && pwd)"
sdk="$2"
target="$3"
if [ "$sdk" = iphoneos ]; then
    dependency=iOS-arm64
elif [ "$sdk" = macosx ]; then
    dependency="Darwin-$(uname -m)"
else
    exit 1
fi
python3 "$source_dir/prepare_lief.py" "$out/dependency" "$dependency"
library="$out/dependency/$dependency"
xcrun --sdk "$sdk" clang++ -target "$target" -std=c++17 -O2 -Wall -Wextra -Werror \
    -fvisibility=hidden -fvisibility-inlines-hidden -I "$library/include" \
    -c "$source_dir/prepare.cc" -o "$out/converter.o"
xcrun ar rcs "$out/libTCConverter.a" "$out/converter.o"
if [ "$sdk" = macosx ]; then
    xcrun --sdk macosx clang++ -target "$target" -std=c++17 -O2 -Wall -Wextra -Werror \
        -fsanitize=address,undefined -fno-omit-frame-pointer -I "$library/include" \
        "$source_dir/test.cc" "$source_dir/prepare.cc" \
        -Wl,-hidden_library,"$library/lib/libLIEF.a" -o "$out/converter-test"
fi
