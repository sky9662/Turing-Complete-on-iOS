"""Retarget one ordinary iOS audio import to the signed PCM adapter.

No instruction, load command, permission, entitlement or DRM changes. The output
must undergo normal signing. Only unencrypted ARM64 iOS chained-import images
with the two existing dependencies and matching symbol metadata are accepted.
"""
import argparse, copy, hashlib, pathlib, struct, sys
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[2] / 'scripts'))
from tc_windows import commands, inspect, dep_name, LOADS, u32, u64, string

NATIVE = '/System/Library/Frameworks/OpenAL.framework/OpenAL'
ADAPTER = '@executable_path/Frameworks/TCEvents.framework/TCEvents'
SYMBOL = '_alBufferData'

def retarget(raw):
    if len(raw) < 32 or u32(raw, 0) != 0xfeedfacf or u32(raw, 4) != 0x100000c:
        raise ValueError('requires a thin ARM64 Mach-O')
    before = inspect(raw)
    if before['platforms'] != [2] or before['flat_namespace']:
        raise ValueError('requires a two-level-namespace iOS image')
    cs = commands(raw); libs = [dep_name(x) for kind, x in cs if kind in LOADS]
    if libs.count(NATIVE) != 1 or libs.count(ADAPTER) != 1:
        raise ValueError('requires the existing native OpenAL and event adapter dependencies')
    old, new = libs.index(NATIVE) + 1, libs.index(ADAPTER) + 1
    if not 0 < new < 0xf0: raise ValueError('unsupported library ordinal')
    for kind, command in cs:
        if kind in (0x21, 0x2c) and u32(command, 16): raise ValueError('encrypted image refused')
        if kind in (0x22, 0x80000022):
            fields = struct.unpack_from('<10I', command, 8)
            if any(fields[i] for i in (3, 5, 7)): raise ValueError('legacy bind streams are not supported')
    found = [x for kind, x in cs if kind == 0x80000034]
    symbols = [x for kind, x in cs if kind == 2]
    if len(found) != 1 or len(symbols) != 1: raise ValueError('missing or duplicate import metadata')
    offset, size = struct.unpack_from('<II', found[0], 8)
    if size < 28 or offset + size > len(raw): raise ValueError('truncated fixups')
    version, starts, imports, names, count, fmt, compressed = struct.unpack_from('<7I', raw, offset)
    if version or compressed or fmt not in (1, 2, 3): raise ValueError('unsupported fixups format')
    stride = {1:4, 2:8, 3:16}[fmt]
    if not 28 <= imports <= names <= size or count > (names - imports) // stride:
        raise ValueError('invalid import table bounds')
    output = bytearray(raw); allowed = set(); chained_count = 0; symbol_count = 0
    for i in range(count):
        pos = offset + imports + i * stride
        value = u64(raw, pos) if fmt == 3 else u32(raw, pos)
        name_offset = value >> 32 if fmt == 3 else value >> 9
        name = string(raw, offset + names + name_offset, offset + size)
        if name != SYMBOL: continue
        mask = 0xffff if fmt == 3 else 0xff
        if value & mask != old: raise ValueError('audio import does not refer to native OpenAL')
        if value & (0x10000 if fmt == 3 else 0x100): raise ValueError('weak audio import refused')
        struct.pack_into('<Q' if fmt == 3 else '<I', output, pos, (value & ~mask) | new)
        allowed.update(range(pos, pos + (2 if fmt == 3 else 1))); chained_count += 1
    symoff, nsyms, stroff, strsize = struct.unpack_from('<4I', symbols[0], 8)
    if symoff + 16*nsyms > len(raw) or stroff + strsize > len(raw): raise ValueError('truncated symbols')
    for i in range(nsyms):
        pos = symoff + 16*i; index, kind, section, desc, value = struct.unpack_from('<IBBHQ', raw, pos)
        if kind & 0xe0 or kind & 0xe or not kind & 1 or value or index >= strsize: continue
        if string(raw, stroff + index, stroff + strsize) != SYMBOL: continue
        if desc >> 8 != old: raise ValueError('symbol ordinal disagrees with native import')
        struct.pack_into('<H', output, pos + 6, (desc & 0xff) | (new << 8))
        allowed.add(pos + 7); symbol_count += 1
    if chained_count != 1 or symbol_count != 1: raise ValueError('requires exactly one audio import in each table')
    result = bytes(output); after = inspect(result); expected = copy.deepcopy(before['imports'])
    for item in expected:
        if item['name'] == SYMBOL:
            if item['library'] != NATIVE: raise ValueError('unexpected duplicate audio import')
            item['library'] = ADAPTER; item['ordinal'] = new
    changed = {i for i, (a, b) in enumerate(zip(raw, result)) if a != b}
    if len(result) != len(raw) or not changed or not changed <= allowed: raise ValueError('unexpected binary changes')
    if after['imports'] != expected or after['dependencies'] != before['dependencies'] or after['exports'] != before['exports']:
        raise ValueError('unexpected import/export change')
    return result, {'changed_bytes':len(changed), 'chained_imports':chained_count, 'symbol_entries':symbol_count,
                    'before_sha256':hashlib.sha256(raw).hexdigest(), 'after_sha256':hashlib.sha256(result).hexdigest()}

if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__); parser.add_argument('source', type=pathlib.Path); parser.add_argument('output', type=pathlib.Path)
    args = parser.parse_args()
    result, audit = retarget(args.source.read_bytes())
    with args.output.open('xb') as out: out.write(result)
    print(audit)
