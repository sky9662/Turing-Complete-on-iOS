"""Prepare an owned local copy for the explicit non-JIT bridge.

Never signs, executes, uploads or changes Steam/DRM checks. Private outputs
must be outside the source repository. LIEF 1.0.0 handles Mach-O fixup rebuilds.
"""
import argparse
import hashlib
import json
import pathlib
import struct
import sys
import lief

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[2] / 'scripts'))
from tc_windows import thin, commands, u32, inspect, normalize_linkedit_string_pool

HOOKS = {'_c_get_memory': 'allocate', '_c_get_persistent_memory': 'persistent',
         '_c_set_protection': 'transition', '_c_jit': 'invoke', '_c_free_memory': 'free'}
LIBRARY = '@executable_path/Frameworks/TCI.framework/TCI'


def branch(source, destination, link=False):
    delta = destination - source
    if source % 4 or destination % 4 or not -(1 << 27) <= delta < (1 << 27):
        raise ValueError('unaligned/out-of-range static branch')
    return struct.pack('<I', (0x94000000 if link else 0x14000000) | ((delta // 4) & 0x3ffffff))


def arm_binary(path):
    fat = lief.MachO.parse(str(path))
    if fat is None: raise ValueError('not Mach-O')
    matches = [b for b in fat if b.header.cpu_type == lief.MachO.Header.CPU_TYPE.ARM64]
    if len(matches) != 1: raise ValueError('expected one ordinary ARM64 image')
    # FatBinary owns its slices. Keep it alive for every reference to a slice.
    return fat, matches[0]


def stub_for(binary, name):
    symbols = list(binary.dynamic_symbol_command.indirect_symbols)
    matches = []
    for section in binary.sections:
        if section.type != lief.MachO.Section.TYPE.SYMBOL_STUBS: continue
        stride = section.reserved2
        if not stride or section.size % stride: raise ValueError('malformed stub section')
        for i in range(section.size // stride):
            index = section.reserved1 + i
            if index >= len(symbols): raise ValueError('truncated indirect symbols')
            if symbols[index].name == name: matches.append(section.virtual_address + i * stride)
    if len(matches) != 1: raise ValueError('expected one import stub for ' + name)
    return matches[0]


def payload(path):
    obj = lief.ELF.parse(str(path))
    if obj is None: raise ValueError('expected independent ELF64 trampoline object')
    text = obj.get_section('.text')
    if text is None or list(obj.relocations): raise ValueError('trampoline must have no unresolved relocations')
    offsets = {}
    for name in [*HOOKS.values(), 'bootstrap']:
        for suffix in ('', '_resolve', '_exit', *(['_displaced', '_continue'] if name == 'bootstrap' else [])):
            symbol = obj.get_symbol('_tci_' + name + suffix)
            if symbol is None or symbol.value % 4 or symbol.value > len(text.content)-4: raise ValueError('missing/out-of-bounds independent trampoline symbol')
            offsets[name + suffix] = symbol.value
    return bytes(text.content), offsets


def safe_main_prologue(instruction):
    # Only stack adjustment/store instructions independently exercised by the
    # native fixture. No PC-relative instruction, PAC/BTI change or unknown ABI.
    if instruction & 0xffc003ff == 0xd10003ff:
        amount = (instruction >> 10) & 0xfff
        return amount > 0 and amount % 16 == 0
    if instruction & 0xffc003e0 == 0xa98003e0:
        immediate = (instruction >> 15) & 127
        if immediate & 64: immediate -= 128
        return immediate < 0 and (immediate * 8) % 16 == 0
    return False


def align_thread_stack_requests(binary, text, expected_text):
    if binary.get_symbol('_pthread_attr_setstacksize') is None: return 0
    target = stub_for(binary, '_pthread_attr_setstacksize')
    count = 0
    for offset in range(4, len(expected_text) - 3, 4):
        previous, instruction = struct.unpack_from('<II', expected_text, offset - 4)
        # Independently assembled fixture: mov w1, #0x1ff000; b[l] setstacksize.
        # Round this 4 KiB-aligned request upward to an Apple ARM64 16 KiB page.
        if previous != 0x321423e1 or instruction & 0x7c000000 != 0x14000000: continue
        immediate = instruction & 0x3ffffff
        if immediate & 0x2000000: immediate -= 0x4000000
        if text.virtual_address + offset + immediate * 4 != target: continue
        patch = struct.pack('<I', 0x52a00401)  # mov w1, #0x200000
        binary.patch_address(text.virtual_address + offset - 4, list(patch))
        expected_text[offset - 4:offset] = patch
        count += 1
    if not count: raise ValueError('unrecognized native thread stack request')
    return count


def prepare(source, output, report, trampoline):
    source, output, report = (p.resolve() for p in (source, output, report))
    repo = pathlib.Path(__file__).resolve().parents[2]
    if source == output or output == report or output.exists() or report.exists():
        raise ValueError('inputs and new outputs must differ; existing outputs are preserved')
    if output.is_relative_to(repo) or report.is_relative_to(repo):
        raise ValueError('private artifacts/reports must stay outside the source repository')
    if not output.parent.is_dir() or not report.parent.is_dir(): raise ValueError('missing output parent')
    raw = source.read_bytes()
    if any(c in (0x21, 0x2c) and u32(data, 16) for c, data in commands(thin(raw))):
        raise ValueError('encrypted input is not supported')
    before = hashlib.sha256(raw).hexdigest()
    original_imports = {(i['name'], i['library']) for i in inspect(raw)['imports']}
    owner, b = arm_binary(source)
    if b.has_dyld_info or not b.has_dyld_chained_fixups: raise ValueError('only chained-fixup images are tested')
    old = b.get_symbol('_pthread_jit_write_protect_np')
    if old is None: raise ValueError('expected legacy import missing')
    text_before = bytes(b.get_section('__text').content)
    other_text = {s.name: bytes(s.content) for s in b.sections if s.name == '__stubs'}
    for symbol in HOOKS:
        item = b.get_symbol(symbol)
        if item is None or not item.value or item.value % 4: raise ValueError('missing/unaligned source hook')
    code, offsets = payload(trampoline)
    b.remove_signature()  # Output is unsigned and must be legitimately re-signed.
    section = lief.MachO.Section.create('__tci', list(code))
    section.alignment = 2
    section += lief.MachO.Section.FLAGS.SOME_INSTRUCTIONS
    section += lief.MachO.Section.FLAGS.PURE_INSTRUCTIONS
    # Adding a section to __TEXT can put its bytes in front of __text
    # while appending its descriptor last. dyld rejects that ordering.
    segment = lief.MachO.SegmentCommand('__TCI')
    segment.init_protection = segment.max_protection = 5  # read + execute
    segment.add_section(section)
    if b.add(segment) is None: raise ValueError('could not allocate static adapter segment')
    if b.add_library(LIBRARY) is None: raise ValueError('could not add bridge dependency')
    # Reacquire addresses after load-command growth/section relocation.
    added = b.get_segment('__TCI').get_section('__tci')
    legacy_stub = stub_for(b, '_pthread_jit_write_protect_np')
    exit_stub = stub_for(b, '_exit')
    expected_adapter = bytearray(code)
    modified_text = bytearray(text_before)
    text_section = b.get_section('__text')
    if bytes(text_section.content) != text_before: raise ValueError('unexpected original instruction change during relocation')
    hooks = []
    for symbol, name in HOOKS.items():
        address = b.get_symbol(symbol).value
        offset = address - text_section.virtual_address
        if offset < 0 or offset + 4 > len(modified_text): raise ValueError('hook outside original text')
        patch = branch(address, added.virtual_address + offsets[name])
        b.patch_address(address, list(patch))
        modified_text[offset:offset + 4] = patch
        for suffix, target in (('_resolve', legacy_stub), ('_exit', exit_stub)):
            location = added.virtual_address + offsets[name + suffix]
            call = branch(location, target, True)
            b.patch_address(location, list(call))
            pos = offsets[name + suffix]
            expected_adapter[pos:pos + 4] = call
        hooks.append(symbol)
    main_patched = False
    if b.header.file_type == lief.MachO.Header.FILE_TYPE.EXECUTE:
        main = b.get_symbol('_main'); segment = b.get_segment('__TEXT')
        if main is None or segment is None or segment.file_offset != 0 or not b.has_main_command or main.value != segment.virtual_address + b.main_command.entrypoint:
            raise ValueError('main must match the normal LC_MAIN entry')
        address=main.value; offset=address-text_section.virtual_address
        if offset < 0 or offset+4 > len(modified_text) or address % 4 or any(b.get_symbol(s).value == address for s in HOOKS):
            raise ValueError('invalid/overlapping main entry')
        displaced=struct.unpack_from('<I',text_before,offset)[0]
        if not safe_main_prologue(displaced): raise ValueError('unsupported first main instruction')
        patch=branch(address,added.virtual_address+offsets['bootstrap'])
        b.patch_address(address,list(patch));modified_text[offset:offset+4]=patch
        for suffix,target in (('_resolve',legacy_stub),('_exit',exit_stub),('_continue',address+4)):
            pos=offsets['bootstrap'+suffix]
            patch=branch(added.virtual_address+pos,target,suffix!='_continue')
            b.patch_address(added.virtual_address+pos,list(patch));expected_adapter[pos:pos+4]=patch
        pos=offsets['bootstrap_displaced'];patch=struct.pack('<I',displaced)
        b.patch_address(added.virtual_address+pos,list(patch));expected_adapter[pos:pos+4]=patch
        main_patched=True
    stack_requests = align_thread_stack_requests(b, text_section, modified_text)
    # The obsolete platform API is not stubbed. Its import slot now performs
    # real dlsym resolution for the static adapter, with a two-argument ABI.
    # All five original entry points are redirected to the explicit bridge.
    b.get_symbol('_pthread_jit_write_protect_np').name = '_dlsym'
    b.write(str(output))
    output.write_bytes(normalize_linkedit_string_pool(output.read_bytes()))
    # LIEF creates a fresh file. Preserve ordinary source permission bits so
    # a rewritten Mac fixture remains executable; never copy setuid/setgid.
    output.chmod(source.stat().st_mode & 0o777)
    try:
        result_owner, result = arm_binary(output)
        for seg in result.segments:
            end = seg.virtual_address
            for sec in seg.sections:
                if sec.virtual_address < end or sec.virtual_address + sec.size > seg.virtual_address + seg.virtual_size:
                    raise ValueError('out-of-order or out-of-bounds section in ' + seg.name)
                end = sec.virtual_address + sec.size
        adapter = result.get_segment('__TCI')
        if adapter is None or adapter.init_protection != 5 or adapter.max_protection != 5:
            raise ValueError('unexpected adapter segment protections')
        if bytes(adapter.get_section('__tci').content) != expected_adapter:
            raise ValueError('unexpected adapter instructions or call targets')
        if bytes(result.get_section('__text').content) != bytes(modified_text): raise ValueError('unplanned original code changes')
        for name, data in other_text.items():
            if bytes(result.get_section(name).content) != data: raise ValueError('original import stubs changed unexpectedly')
        after_imports = {(i['name'], i['library']) for i in inspect(output.read_bytes())['imports']}
        expected = {(('_dlsym' if name == '_pthread_jit_write_protect_np' else name), lib) for name, lib in original_imports}
        if after_imports != expected: raise ValueError('unexpected import changes')
        if not any(library.name == LIBRARY for library in result.libraries): raise ValueError('bridge dependency lost')
        if hashlib.sha256(source.read_bytes()).hexdigest() != before: raise ValueError('source changed')
        record = {'source_sha256': before, 'output_sha256': hashlib.sha256(output.read_bytes()).hexdigest(),
                  'redirected_wrappers': hooks, 'original_text_patch_span_bytes': 20 + 4 * stack_requests + 4 * main_patched,
                  'pre_main_bootstrap': main_patched,
                  'page_aligned_thread_stack_requests': stack_requests,
                  'legacy_import': 'replaced by real dlsym resolution', 'signature': 'unsigned; valid local signing required',
                  'runtime_verified': False, 'platform': inspect(output.read_bytes())['platforms']}
        with report.open('x', encoding='utf-8') as handle: json.dump(record, handle, indent=2)
    except Exception:
        # Keep failed artifacts for investigation; never present them as ready.
        raise
    return record


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('source', type=pathlib.Path)
    parser.add_argument('--output', type=pathlib.Path, required=True)
    parser.add_argument('--report', type=pathlib.Path, required=True)
    parser.add_argument('--trampoline', type=pathlib.Path, required=True)
    args = parser.parse_args()
    prepare(args.source, args.output, args.report, args.trampoline)
    print('Local unsigned bridge copy prepared; runtime validation and signing still required')
