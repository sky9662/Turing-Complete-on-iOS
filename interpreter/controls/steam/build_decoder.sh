#!/bin/bash
set -euo pipefail
source_dir="$(cd "$(dirname "$0")" && pwd)"
out="$1"; target="$2"; sdk="$3"
mkdir -p "$out"
out="$(cd "$out" && pwd)"
python3 "$source_dir/prepare_zstd.py" "$out/dependency"
zstd="$out/dependency/zstd-1.6.0"
sources=(common/debug.c common/entropy_common.c common/error_private.c
    common/fse_decompress.c common/xxhash.c common/zstd_common.c
    decompress/huf_decompress.c decompress/zstd_ddict.c
    decompress/zstd_decompress.c decompress/zstd_decompress_block.c)
objects=()
for file in "${sources[@]}"; do
    object="$out/$(basename "$file" .c).o"
    xcrun --sdk "$sdk" clang -target "$target" -O2 -fvisibility=hidden \
        -DZSTD_DISABLE_ASM -DZSTD_LEGACY_SUPPORT=0 -DZSTDLIB_VISIBLE= -DZSTDERRORLIB_VISIBLE= -I"$zstd/lib" \
        -c "$zstd/lib/$file" -o "$object"
    objects+=("$object")
done
xcrun --sdk "$sdk" clang -target "$target" -O2 -std=c11 -Wall -Wextra -Werror \
    -I"$zstd/lib" -c "$source_dir/SteamChunkBridge.c" -o "$out/SteamChunkBridge.o"
objects+=("$out/SteamChunkBridge.o")
xcrun --sdk "$sdk" clang -target "$target" -O2 -std=c11 -Wall -Wextra -Werror \
    -c "$source_dir/SecureInstallTree.c" -o "$out/SecureInstallTree.o"
objects+=("$out/SecureInstallTree.o")
xcrun --sdk "$sdk" libtool -static "${objects[@]}" -o "$out/libTCSteamChunk.a"
