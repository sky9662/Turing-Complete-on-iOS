#!/bin/bash
set -euo pipefail
controls="$(cd "$(dirname "$0")/../.." && pwd)"
mkdir -p "$1"
out="$(cd "$1" && pwd)"
target="$(uname -m)-apple-macos14.0"
flags=(-target "$target" -fobjc-arc -O1 -g -Wall -Wextra -Werror -fsanitize=address,undefined -framework Foundation -framework CoreGraphics)
xcrun --sdk macosx clang "${flags[@]}" -dynamiclib "$controls/tests/render_probe/provider.m" -o "$out/provider.dylib"
xcrun --sdk macosx clang "${flags[@]}" -DTCI_RENDER_TEST=1 -dynamiclib "$controls/render_probe.m" -o "$out/probe.dylib"
xcrun --sdk macosx clang "${flags[@]}" "$controls/tests/render_probe/main.m" -o "$out/test"
codesign --force --sign - "$out/provider.dylib" "$out/probe.dylib" "$out/test"
"$out/test" "$out/provider.dylib" "$out/probe.dylib"
