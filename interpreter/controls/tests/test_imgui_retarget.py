"""Independent fixed Mach-O import tables; no game bytes or execution."""
import pathlib,struct,sys,unittest
sys.path.insert(0,str(pathlib.Path(__file__).resolve().parents[1]))
from retarget_imgui import retarget,NATIVE,ADAPTER,SYMBOLS

def fixture(fmt=1):
    def library(name):
        text=name.encode()+b'\0';size=(24+len(text)+7)//8*8
        return struct.pack('<6I',0xc,size,24,0,0,0)+text+bytes(size-24-len(text))
    names=(*SYMBOLS,'_independentOther');pool=bytearray(b'\0');offsets=[]
    for name in names:
        offsets.append(len(pool));pool+=name.encode()+b'\0'
    stride={1:4,2:8,3:16}[fmt];imports=bytearray()
    for offset in offsets:
        if fmt==3:imports+=struct.pack('<Qq',1|(offset<<32),7)
        elif fmt==2:imports+=struct.pack('<Ii',1|(offset<<9),7)
        else:imports+=struct.pack('<I',1|(offset<<9))
    # Both tables share a leading-null string pool. Chained import offsets can
    # refer to it directly; this is independent of the converter's table writer.
    fixup=struct.pack('<7I',0,28,28,28+len(imports),len(names),fmt,0)+imports+pool
    fixoff=512;symoff=768;stroff=symoff+16*len(names)
    cs=[library(NATIVE),library(ADAPTER),struct.pack('<6I',0x32,24,2,0,0,0),
        struct.pack('<4I',0x80000034,16,fixoff,len(fixup)),struct.pack('<6I',2,24,symoff,len(names),stroff,len(pool))]
    commands=b''.join(cs);raw=bytearray(2048)
    raw[:32]=struct.pack('<8I',0xfeedfacf,0x100000c,0,2,len(cs),len(commands),0x80,0)
    raw[32:32+len(commands)]=commands;raw[fixoff:fixoff+len(fixup)]=fixup
    for i,offset in enumerate(offsets):struct.pack_into('<IBBHQ',raw,symoff+16*i,offset,1,0,1<<8,0)
    raw[stroff:stroff+len(pool)]=pool
    return bytes(raw)

def extra_command(raw,command):
    result=bytearray(raw);count,length=struct.unpack_from('<II',raw,16)
    assert result[32+length:32+length+len(command)]==bytes(len(command))
    result[32+length:32+length+len(command)]=command
    struct.pack_into('<II',result,16,count+1,length+len(command));return bytes(result)

class RetargetUI(unittest.TestCase):
    def test_all_three_formats_change_only_six_ordinal_bytes(self):
        for fmt in (1,2,3):
            with self.subTest(fmt=fmt):
                raw=fixture(fmt);actual,audit=retarget(raw);expected=bytearray(raw)
                stride={1:4,2:8,3:16}[fmt]
                for i in range(3):expected[540+i*stride]=2;expected[768+i*16+7]=2
                self.assertEqual(actual,bytes(expected))
                self.assertEqual((audit['changed_bytes'],audit['chained_imports'],audit['symbol_entries']),(6,3,3))
                with self.assertRaises(ValueError):retarget(actual)
    def test_missing_or_duplicate_target_in_each_table_is_refused(self):
        base=fixture()
        variants=[base.replace(b'_igBeginPopupModal',b'_xxBeginPopupModal')]
        # Redirect two entries to one name, without truncating either table.
        for table in ('chain','nlist'):
            raw=bytearray(base)
            if table=='chain':struct.pack_into('<I',raw,544,struct.unpack_from('<I',raw,540)[0])
            else:struct.pack_into('<I',raw,784,struct.unpack_from('<I',raw,768)[0])
            variants.append(bytes(raw))
        for raw in variants:
            with self.subTest(raw=raw[:32]):
                with self.assertRaises(ValueError):retarget(raw)
    def test_weak_wrong_provider_or_inconsistent_nlist_is_refused(self):
        value=struct.unpack_from('<I',fixture(),540)[0]
        mutations=[(540,'I',(value&~0xff)|2),(540,'I',value|0x100),
                   (774,'H',2<<8),(774,'H',(1<<8)|0x40)]
        for offset,fmt,value in mutations:
            raw=bytearray(fixture());struct.pack_into('<'+fmt,raw,offset,value)
            with self.subTest(offset=offset,value=value):
                with self.assertRaises(ValueError):retarget(bytes(raw))
    def test_signed_encrypted_and_legacy_streams_are_refused(self):
        for command in [struct.pack('<4I',0x1d,16,0,0),struct.pack('<6I',0x2c,24,0,0,1,0),
                        struct.pack('<12I',0x80000022,48,0,0,0,4,0,0,0,0,0,0)]:
            with self.assertRaises(ValueError):retarget(extra_command(fixture(),command))
    def test_bounds_architecture_namespace_and_missing_dependency(self):
        for offset,value in [(4,7),(8,2),(24,0),(520,0xffffffff),(524,0xffffffff),(528,0xffffffff),(532,4),(536,1)]:
            raw=bytearray(fixture());struct.pack_into('<I',raw,offset,value)
            with self.subTest(offset=offset):
                with self.assertRaises(ValueError):retarget(bytes(raw))
        for raw in [fixture()[:600],fixture().replace(b'TCEvents',b'XXEvents')]:
            with self.assertRaises(ValueError):retarget(raw)

if __name__=='__main__':unittest.main()
