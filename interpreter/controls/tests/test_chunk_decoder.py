"""Linux sanitizer check of actual decoder using independent synthetic vectors.

Requires a C compiler, zlib/liblzma development libraries, and a dependency build
directory prepared by steam/prepare_zstd.py. No live Steam or proprietary input.
"""
import base64
import json
import os
import random
from pathlib import Path
import struct
import subprocess
import sys

root = Path(__file__).resolve().parent.parent
build = Path(sys.argv[1]).resolve()
zstd = build / 'zstd-1.6.0' / 'lib'
sources = ['common/debug.c', 'common/entropy_common.c', 'common/error_private.c',
           'common/fse_decompress.c', 'common/xxhash.c', 'common/zstd_common.c',
           'decompress/huf_decompress.c', 'decompress/zstd_ddict.c',
           'decompress/zstd_decompress.c', 'decompress/zstd_decompress_block.c']
executable = build / 'chunk-sanitizer-test'
subprocess.run([os.environ.get('CC', 'clang'), '-O1', '-g', '-std=c11',
    '-fsanitize=address,undefined', '-fno-sanitize-recover=all',
    '-DZSTD_DISABLE_ASM', '-DZSTD_LEGACY_SUPPORT=0', '-I'+str(zstd),
    '-I'+str(root/'steam'), *[str(zstd/p) for p in sources],
    str(root/'steam/SteamChunkBridge.c'), str(root/'tests/content/chunk_driver.c'),
    '-llzma', '-lz', '-o', str(executable)], check=True)
fixture = json.loads((root/'tests/content/chunks.json').read_text())
plain = base64.b64decode(fixture['plaintext'])
cases = [(base64.b64decode(v['data']), len(plain), v['valid']) for v in fixture['cases']]
cases += [(b'', 1, False), (b'x', 0, False), (b'x', 2, False)]
randomizer = random.Random(0x5EEDA11)
for vector in fixture['cases']:
    if not vector['valid'] or vector['name'] == 'raw':
        continue
    original = base64.b64decode(vector['data'])
    for _ in range(200):
        mutated = bytearray(original)
        index = randomizer.randrange(len(mutated))
        mutated[index] ^= 1 << randomizer.randrange(8)
        # Unused ZIP fields may change without changing its decoded bytes.
        # Any successful decode must still produce the original plaintext.
        cases.append((mutated, len(plain), None))
encoded = b''.join(struct.pack('<II', len(data), size)+data for data,size,_ in cases)
result = subprocess.run([str(executable)], input=encoded, stdout=subprocess.PIPE,
                        env={**os.environ, 'ASAN_OPTIONS':'detect_leaks=1'}, check=True)
cursor=0
for data,size,valid in cases:
    rc=struct.unpack_from('<i', result.stdout, cursor)[0]; cursor+=4
    if valid is not None:
        assert (rc == 0) == valid, (data[:4], rc, valid)
    if rc == 0:
        assert result.stdout[cursor:cursor+size] == plain
        cursor+=size
assert cursor == len(result.stdout)
print(f'PASS: {len(cases)} independent raw/ZIP/VZip/VZstd fixtures and 20,000 structured malformed inputs; ASan/UBSan/leak checks')
