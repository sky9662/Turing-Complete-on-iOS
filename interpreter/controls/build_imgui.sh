#!/bin/bash
# API types only in the runtime; upstream implementation stays in host fixtures.
set -euo pipefail
controls="$(cd "$(dirname "$0")" && pwd)"
out="$1"
mkdir -p "$out/imgui-api"
python3 "$controls/prepare_imgui.py" "$out/imgui-api" --archive "$out/TCControls.framework/ImGui-API-source.tar.gz"
xcrun --sdk iphoneos clang++ -target arm64-apple-ios17.0 -std=c++17 -O2 -Wall -Wextra -Werror \
    -fvisibility=hidden -fvisibility-inlines-hidden -I"$out/imgui-api" \
    -c "$controls/imgui_modal.cpp" -o "$out/imgui-api/adapter.o"
