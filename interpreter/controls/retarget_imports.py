# SPDX-License-Identifier: GPL-3.0-only
# Copyright 2026 sky9662. Bounded unsigned metadata only, no code patching.
import copy, hashlib, pathlib, struct, sys
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[2] / 'scripts'))
from tc_windows import commands, inspect, dep_name, LOADS, u32, u64, string

def retarget_bindings(raw, native, adapter, symbol_names):
    required = tuple(symbol_names)
    if not 1 <= len(required) <= 16 or len(set(required)) != len(required):
        raise ValueError('invalid bounded target set')
    if any(not isinstance(name,str) or not name or len(name)>4096 or '\0' in name for name in required):
        raise ValueError('invalid target name')
    required = frozenset(required)
    if native == adapter: raise ValueError('provider must change')
    if len(raw) > 128*1024*1024 or len(raw) < 32 or u32(raw, 0) != 0xfeedfacf or u32(raw, 4) != 0x100000c:
        raise ValueError('requires a thin ARM64 Mach-O')
    before = inspect(raw)
    if before['platforms'] != [2] or before['flat_namespace']:
        raise ValueError('requires a two-level-namespace iOS image')
    cs = commands(raw); libs = [dep_name(x) for kind, x in cs if kind in LOADS]
    if libs.count(native) != 1 or libs.count(adapter) != 1:
        raise ValueError('requires the existing original provider and event adapter dependencies')
    old, new = libs.index(native) + 1, libs.index(adapter) + 1
    if not 0 < old < 0xf0 or not 0 < new < 0xf0: raise ValueError('unsupported library ordinal')
    for kind, command in cs:
        if kind == 0x1d: raise ValueError("signed input refused; retag unsigned data first")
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
    chained_seen = {}; symbol_seen = {}
    for i in range(count):
        pos = offset + imports + i * stride
        value = u64(raw, pos) if fmt == 3 else u32(raw, pos)
        name_offset = value >> 32 if fmt == 3 else value >> 9
        name = string(raw, offset + names + name_offset, offset + size)
        if name not in required: continue
        mask = 0xffff if fmt == 3 else 0xff
        if value & mask != old: raise ValueError('target import does not refer to original provider')
        if value & (0x10000 if fmt == 3 else 0x100): raise ValueError('weak target import refused')
        struct.pack_into('<Q' if fmt == 3 else '<I', output, pos, (value & ~mask) | new)
        allowed.update(range(pos, pos + (2 if fmt == 3 else 1))); chained_count += 1
        chained_seen[name] = chained_seen.get(name,0)+1
    symoff, nsyms, stroff, strsize = struct.unpack_from('<4I', symbols[0], 8)
    if symoff + 16*nsyms > len(raw) or stroff + strsize > len(raw): raise ValueError('truncated symbols')
    for i in range(nsyms):
        pos = symoff + 16*i; index, kind, section, desc, value = struct.unpack_from('<IBBHQ', raw, pos)
        if kind & 0xe0 or kind & 0xe or not kind & 1 or value or index >= strsize: continue
        name = string(raw, stroff + index, stroff + strsize)
        if name not in required: continue
        if desc & 0x40: raise ValueError("weak target symbol refused")
        if desc >> 8 != old: raise ValueError('symbol ordinal disagrees with native import')
        struct.pack_into('<H', output, pos + 6, (desc & 0xff) | (new << 8))
        allowed.add(pos + 7); symbol_count += 1
        symbol_seen[name] = symbol_seen.get(name,0)+1
    if chained_seen != {name:1 for name in required} or symbol_seen != {name:1 for name in required}:
        raise ValueError('requires each target exactly once in both import tables')
    result = bytes(output); after = inspect(result); expected = copy.deepcopy(before['imports'])
    for item in expected:
        if item['name'] in required:
            if item['library'] != native: raise ValueError('unexpected duplicate target import')
            item['library'] = adapter; item['ordinal'] = new
    changed = {i for i, (a, b) in enumerate(zip(raw, result)) if a != b}
    if len(result) != len(raw) or not changed or not changed <= allowed: raise ValueError('unexpected binary changes')
    if after['imports'] != expected or after['dependencies'] != before['dependencies'] or after['exports'] != before['exports']:
        raise ValueError('unexpected import/export change')
    return result, {'changed_bytes':len(changed), 'chained_imports':chained_count, 'symbol_entries':symbol_count,
                    'before_sha256':hashlib.sha256(raw).hexdigest(), 'after_sha256':hashlib.sha256(result).hexdigest()}
