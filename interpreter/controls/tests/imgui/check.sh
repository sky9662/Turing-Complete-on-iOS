#!/bin/bash
set -euo pipefail
controls="$(cd "$(dirname "$0")/../.." && pwd)"
mkdir -p "$1"
out="$(cd "$1" && pwd)"
source="${2:-$out/source}"
if [ -f "$source/ImGui-API-source.tar.gz" ]; then
    python3 "$controls/prepare_imgui.py" "$source" --archive "$source/ImGui-API-source.tar.gz"
else
    python3 "$controls/prepare_imgui.py" "$source"
fi
objects=()
for unit in imgui imgui_draw imgui_tables imgui_widgets; do
    object="$out/$unit.o"
    clang++ -std=c++17 -O0 -g -fPIC -fsanitize=address,undefined -I"$source" -c "$source/$unit.cpp" -o "$object"
    objects+=("$object")
done
flags=(-std=c++17 -O0 -g -Wall -Wextra -Werror -fPIC -fsanitize=address,undefined -I"$source" -I"$controls")
if [ "$(uname -s)" = Darwin ]; then
    shared=(-dynamiclib)
    suffix=dylib
    native=(-framework Foundation)
    clang -fobjc-arc -Wall -Wextra -Werror -DTCI_UI_TEST=1 -I"$controls" -c "$controls/imgui_engine.m" -o "$out/loader.o"
    loader=("$out/loader.o")
else
    shared=(-shared)
    suffix=so
    native=(-pthread -ldl)
    loader=("$controls/tests/imgui/loader.cpp")
fi
engine="$out/libTCFixtureWidgets.$suffix"
adapter="$out/libTCFixtureAdapter.$suffix"
unsupported="$out/libTCFixtureUnsupported.$suffix"
clang++ "${flags[@]}" "${shared[@]}" "$controls/tests/imgui/provider.cpp" "${objects[@]}" "${native[@]}" -o "$engine"
clang++ "${flags[@]}" "${shared[@]}" "$controls/tests/imgui/unsupported.cpp" "${native[@]}" -o "$unsupported"
clang++ "${flags[@]}" -fvisibility=hidden -fvisibility-inlines-hidden "${shared[@]}" "$controls/imgui_modal.cpp" "${loader[@]}" "${native[@]}" -o "$adapter"
clang++ "${flags[@]}" "$controls/tests/imgui/main.cpp" -L"$out" -lTCFixtureWidgets -Wl,-rpath,"$out" "${native[@]}" -o "$out/test"
if [ "$(uname -s)" = Darwin ]; then
    codesign --force --sign - "$engine" "$unsupported" "$adapter" "$out/test"
fi
"$out/test" "$engine" "$adapter"
"$out/test" "$unsupported" "$adapter" passthrough
