# SPDX-License-Identifier: GPL-3.0-only
# Copyright 2026 sky9662. Independent fixtures only.
import json, pathlib, struct, subprocess, sys, tempfile, unittest

ROOT = pathlib.Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT / 'scripts'))
sys.path.insert(0, str(ROOT / 'interpreter/controls/tests'))
from tc_windows import commands, convert, inspect, normalize_linkedit_string_pool
from test_audio_retarget import fixture, retarget, ADAPTER
from test_imgui_retarget import fixture as ui_fixture, retarget as ui_retarget, extra_command

EXECUTABLE, SOURCE = map(pathlib.Path, sys.argv[1:3])
LEGACY = pathlib.Path(sys.argv[3]) if len(sys.argv)>3 else None
del sys.argv[1:]

class Metadata(unittest.TestCase):
    def invoke(self, mode, raw, *, mapping=(), install_id='-', rpath='-', dependency='-', valid=True):
        with tempfile.TemporaryDirectory() as tmp:
            folder = pathlib.Path(tmp); source = folder/'input'; output = folder/'output'
            source.write_bytes(raw)
            args = [str(EXECUTABLE), mode, str(source)]
            if mode == 'retag':
                table = folder/'mapping.tsv'
                table.write_text(''.join(a+'\t'+b+'\n' for a,b in mapping), encoding='utf-8')
                args += [str(table), install_id, rpath, dependency]
            result = subprocess.run(args+[str(output)], capture_output=True, text=True, timeout=60)
            self.assertEqual(result.returncode, 0 if valid else 10, result.stdout+result.stderr)
            self.assertEqual(source.read_bytes(), raw)
            self.assertEqual(output.exists(), valid)
            return output.read_bytes() if valid else None

    def test_retag_python_oracle_and_dependency_ordinals(self):
        raw = SOURCE.read_bytes()
        mapping = [('/usr/lib/libSystem.B.dylib', '@executable_path/Frameworks/SystemFixture.dylib')]
        expected = normalize_linkedit_string_pool(convert(raw, dict(mapping)))
        actual = self.invoke('retag', raw, mapping=mapping)
        # Native ad-hoc signatures may have up to15 trailing zero alignment
        # bytes. The retagger may remove those unreferenced bytes only.
        self.assertLessEqual(len(expected)-len(actual), 15)
        self.assertGreaterEqual(len(expected)-len(actual), 0)
        before, after = inspect(expected), inspect(actual)
        for field in ('imports','exports','dependencies','platforms'):
            self.assertEqual(before[field], after[field])
        self.assertEqual(after['platforms'], [2])
        if len(actual)==len(expected):self.assertEqual(actual,expected)
        def sections(image):
            result=[]
            for kind, command in commands(image):
                if kind!=0x19:continue
                count=struct.unpack_from('<I',command,64)[0]
                for i in range(count):
                    p=72+80*i
                    size,offset=struct.unpack_from('<QI',command,p+40)
                    # Zerofill sections have no file bytes.
                    flags=struct.unpack_from('<I',command,p+64)[0]&0xff
                    if flags in (1,0xc,0x12):continue
                    result.append((command[p:p+80],image[offset:offset+size]))
            return result
        self.assertEqual(sections(actual),sections(expected))
        extended = self.invoke('retag', raw, mapping=mapping, dependency=ADAPTER)
        report = inspect(extended)
        self.assertEqual(report['imports'], after['imports'])
        self.assertEqual(report['dependencies'], after['dependencies']+[ADAPTER])
        self.assertEqual(sections(extended),sections(actual))
        self.invoke('retag', actual, valid=False) # No accidental repeated retag.

    def test_retag_rejects_malformed_ranges_and_mapping(self):
        raw = SOURCE.read_bytes()
        variants = [raw[:31], raw[:128]]
        for pos, value in [(0,0),(4,7),(8,2),(12,1),(16,0xffffffff),(20,0xffffffff)]:
            bad=bytearray(raw);struct.pack_into('<I',bad,pos,value);variants.append(bytes(bad))
        p=32
        for kind, command in commands(raw):
            if kind==0x32:
                bad=bytearray(raw);struct.pack_into('<I',bad,p+8,7);variants.append(bytes(bad))
            if kind==0x19:
                bad=bytearray(raw);struct.pack_into('<I',bad,p+64,0xffffffff);variants.append(bytes(bad))
            p+=len(command)
        for bad in variants:
            self.invoke('retag', bad, valid=False)
        self.invoke('retag', raw, mapping=[('same','a'),('same','b')], valid=False)
        self.invoke('retag', raw, dependency='x'*4097, valid=False)

    def test_signature_tail_trim_is_only_small_unreferenced_zero_padding(self):
        raw=SOURCE.read_bytes()
        self.assertNotIn(0x1d,[kind for kind,_ in commands(raw)])
        baseline=self.invoke('retag',raw)
        def signed(padding, nonzero=False):
            b=bytearray(raw); count,length=struct.unpack_from('<II',b,16)
            end=32+length
            self.assertEqual(b[end:end+16],bytes(16))
            offset=len(b)+padding
            b[end:end+16]=struct.pack('<4I',0x1d,16,offset,16)
            struct.pack_into('<II',b,16,count+1,length+16)
            p=32
            for kind,command in commands(raw):
                if kind==0x19 and command[8:24].rstrip(b'\0')==b'__LINKEDIT':
                    start=struct.unpack_from('<Q',command,40)[0]
                    struct.pack_into('<Q',b,p+48,offset+16-start)
                p+=len(command)
            b+=bytes([1 if nonzero else 0])*padding+bytes([0xa5])*16
            return bytes(b)
        padding=(-len(raw))%16
        self.assertEqual(self.invoke('retag',signed(padding)),baseline)
        self.invoke('retag',signed(padding+16),valid=False)
        if padding:self.invoke('retag',signed(padding,nonzero=True),valid=False)

    def test_audio_formats_match_independent_python(self):
        for fmt in (1,2,3):
            with self.subTest(fmt=fmt):
                raw=fixture(fmt);expected,_=retarget(raw)
                actual=self.invoke('audio',raw)
                self.assertEqual(actual,expected)
                self.invoke('audio',actual,valid=False)

    def test_audio_rejects_inconsistent_or_out_of_bounds_metadata(self):
        raw=fixture()
        for offset,value in [(4,7),(8,2),(24,0),(540,2),(536,1),(520,0xffffffff),
                             (524,0xffffffff),(528,0xffffffff),(532,4)]:
            bad=bytearray(raw);struct.pack_into('<I',bad,offset,value)
            self.invoke('audio',bytes(bad),valid=False)
        bad=bytearray(raw);struct.pack_into('<H',bad,774,2<<8)
        self.invoke('audio',bytes(bad),valid=False)
        self.invoke('audio',raw[:600],valid=False)
        self.invoke('audio',raw.replace(b'TCEvents',b'XXEvents'),valid=False)

    def test_imgui_three_formats_match_independent_python(self):
        for fmt in (1,2,3):
            with self.subTest(fmt=fmt):
                raw=ui_fixture(fmt);expected,_=ui_retarget(raw)
                actual=self.invoke('imgui',raw)
                self.assertEqual(actual,expected)
                self.invoke('imgui',actual,valid=False)

    def test_imgui_refuses_missing_duplicate_weak_and_wrong_provider(self):
        raw=ui_fixture();variants=[raw[:600],raw.replace(b'_igBeginPopupModal',b'_xxBeginPopupModal'),
                                  raw.replace(b'TCEvents',b'XXEvents')]
        value=struct.unpack_from('<I',raw,540)[0]
        mutations=[(540,'I',(value&~0xff)|2),(540,'I',value|0x100),
                   (774,'H',2<<8),(774,'H',(1<<8)|0x40),
                   (544,'I',value),(784,'I',struct.unpack_from('<I',raw,768)[0])]
        for offset,fmt,value in mutations:
            bad=bytearray(raw);struct.pack_into('<'+fmt,bad,offset,value);variants.append(bytes(bad))
        for offset,value in [(4,7),(8,2),(24,0),(520,0xffffffff),(524,0xffffffff),
                             (528,0xffffffff),(532,4),(536,1)]:
            bad=bytearray(raw);struct.pack_into('<I',bad,offset,value);variants.append(bytes(bad))
        for command in [struct.pack('<4I',0x1d,16,0,0),struct.pack('<6I',0x2c,24,0,0,1,0),
                        struct.pack('<12I',0x80000022,48,0,0,0,4,0,0,0,0,0,0)]:
            variants.append(extra_command(raw,command))
        for index,bad in enumerate(variants):
            with self.subTest(index=index):self.invoke('imgui',bad,valid=False)

    def test_metadata_report_matches_independent_file_parser(self):
        raw=self.invoke('retag',SOURCE.read_bytes())
        expected=inspect(raw);actual=json.loads(self.invoke('report',raw))
        self.assertEqual(actual['schema'],1)
        self.assertEqual(actual['dependencies'],expected['dependencies'])
        self.assertEqual(actual['exports'],expected['exports'])
        def key(row):return (row['name'],row['library'] or '',row['ordinal'],row['weak'],row.get('table',1 if row.get('source')=='chained' else 0))
        self.assertEqual({key(x) for x in actual['imports']},{key(x) for x in expected['imports']})
        exports=json.loads(self.invoke('exports',raw))
        self.assertEqual(exports['exports'],actual['exports']);self.assertEqual(exports['imports'],[])
        self.invoke('report',SOURCE.read_bytes(),valid=False)

    @unittest.skipIf(LEGACY is None, 'native legacy fixture not supplied')
    def test_legacy_two_level_and_flat_bindings(self):
        import lief
        for source in [LEGACY,LEGACY.with_name(LEGACY.name+'-flat')]:
            with self.subTest(source=source.name):
                raw=self.invoke('retag',source.read_bytes())
                expected=inspect(raw);actual=json.loads(self.invoke('report',raw))
                self.assertEqual(actual['two_level'],not expected['flat_namespace'])
                self.assertEqual(actual['dependencies'],expected['dependencies'])
                self.assertEqual(actual['exports'],expected['exports'])
                rows={(x['name'],x['library'] or '',x['ordinal'],x['weak'],0) for x in expected['imports']}
                parsed=lief.MachO.parse(list(raw)).at(0)
                self.assertTrue(parsed.has_dyld_info)
                self.assertFalse(parsed.has_dyld_chained_fixups)
                for binding in parsed.dyld_info.bindings:
                    ordinal=binding.library_ordinal;weak=binding.weak_import
                    if binding.binding_class==lief.MachO.DyldBindingInfo.CLASS.WEAK:
                        # LIEF models this coalescing stream as weak-import/self.
                        # Preserve implicit weak lookup (-3) and the on-disk
                        # import flag (zero in this defined-weak fixture).
                        ordinal=-3;weak=False
                    library=expected['dependencies'][ordinal-1] if ordinal>0 else ''
                    rows.add((binding.symbol.name,library,ordinal,weak,2))
                got={(x['name'],x['library'],x['ordinal'],x['weak'],x['table']) for x in actual['imports']}
                self.assertEqual(got,rows)

    @unittest.skipIf(LEGACY is None, 'native legacy fixture not supplied')
    def test_legacy_stream_bounds_opcodes_and_backward_delta(self):
        raw=self.invoke('retag',LEGACY.read_bytes())
        p=32;dyld=None;link=None;segments=[]
        for kind,command in commands(raw):
            if kind in (0x22,0x80000022):dyld=p
            if kind==0x19:
                name=command[8:24].rstrip(b'\0')
                if name==b'__LINKEDIT':link=p
                segments.append((name,struct.unpack_from('<Q',command,32)[0]))
            p+=len(command)
        self.assertIsNotNone(dyld);self.assertIsNotNone(link)
        offset,size=struct.unpack_from('<II',raw,dyld+16)
        self.assertGreater(size,0)
        for opcode in (0xd0,0xe0,0xff,0x1f,0x7f):
            bad=bytearray(raw);bad[offset]=opcode
            self.invoke('report',bytes(bad),valid=False)
        bad=bytearray(raw);bad[offset]=0x20;struct.pack_into('<I',bad,dyld+20,1)
        self.invoke('report',bytes(bad),valid=False)
        bad=bytearray(raw);struct.pack_into('<I',bad,dyld+16,0xffffffff)
        self.invoke('report',bytes(bad),valid=False)
        segment,capacity=next((i,n) for i,(name,n) in enumerate(segments) if name.startswith(b'__DATA') and n>=8)
        def uleb(value):
            out=bytearray()
            while value>=128:out.append((value&127)|128);value>>=7
            out.append(value);return out
        def with_stream(stream):
            # Retain canonical LINKEDIT ordering and every recorded range.
            self.assertLessEqual(len(stream),size)
            image=bytearray(raw);image[offset:offset+size]=stream+bytes(size-len(stream))
            return bytes(image)
        head=bytes([0x11,0x40])+b'_puts\0'+bytes([0x51,0x70|segment])
        # Bind twice to the same guest slot using a 64-bit backward delta.
        # The reporter never reads or writes that slot as a host address.
        stream=head+uleb(0)+b'\x90\x80'+uleb((1<<64)-8)+b'\x90\0'
        report=json.loads(self.invoke('report',with_stream(stream)))
        self.assertTrue(any(x['table']==2 and x['name']=='_puts' and x['ordinal']==1 for x in report['imports']))
        self.invoke('report',with_stream(head+uleb(capacity)+b'\x90\0'),valid=False)
        self.invoke('report',with_stream(b'\xc0'+uleb(250001)+b'\0\0'),valid=False)
        self.invoke('report',with_stream(b'\x20'+b'\xff'*10+b'\0'),valid=False)

if __name__=='__main__':unittest.main()
