import pathlib, struct, sys, unittest
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[1]))
from retarget_audio import retarget, NATIVE, ADAPTER

def fixture(fmt=1):
    def library(name):
        text=name.encode()+b'\0';size=(24+len(text)+7)//8*8
        return struct.pack('<6I',0xc,size,24,0,0,0)+text+b'\0'*(size-24-len(text))
    name=b'_alBufferData\0';stride={1:4,2:8,3:16}[fmt]
    imports=struct.pack('<Qq',1,0) if fmt==3 else struct.pack('<Ii',1,0) if fmt==2 else struct.pack('<I',1)
    fixup=struct.pack('<7I',0,28,28,28+stride,1,fmt,0)+imports+name
    fixoff=512;symoff=768;stroff=784
    commands=[library(NATIVE),library(ADAPTER),struct.pack('<6I',0x32,24,2,0,0,0),
              struct.pack('<4I',0x80000034,16,fixoff,len(fixup)),struct.pack('<6I',2,24,symoff,1,stroff,len(name)+1)]
    payload=b''.join(commands);raw=bytearray(1024)
    raw[:32]=struct.pack('<8I',0xfeedfacf,0x100000c,0,2,len(commands),len(payload),0x80,0)
    raw[32:32+len(payload)]=payload;raw[fixoff:fixoff+len(fixup)]=fixup
    raw[symoff:symoff+16]=struct.pack('<IBBHQ',1,1,0,1<<8,0);raw[stroff:stroff+len(name)+1]=b'\0'+name
    return bytes(raw)

class Retarget(unittest.TestCase):
    def test_supported_formats_preserve_all_other_bytes(self):
        for fmt in [1,2,3]:
            with self.subTest(fmt=fmt):
                raw=fixture(fmt);result,audit=retarget(raw)
                self.assertEqual(audit['changed_bytes'],2)
                self.assertEqual(raw[:512],result[:512]);self.assertEqual(raw[800:],result[800:])
                with self.assertRaises(ValueError):retarget(result)
    def test_reject_wrong_architecture(self):
        raw=bytearray(fixture());struct.pack_into('<I',raw,4,7)
        with self.assertRaises(ValueError):retarget(bytes(raw))
    def test_reject_wrong_binding(self):
        raw=bytearray(fixture());struct.pack_into('<I',raw,540,2)
        with self.assertRaises(ValueError):retarget(bytes(raw))
    def test_reject_inconsistent_symbol(self):
        raw=bytearray(fixture());struct.pack_into('<H',raw,774,2<<8)
        with self.assertRaises(ValueError):retarget(bytes(raw))
    def test_reject_compressed_symbols(self):
        raw=bytearray(fixture());struct.pack_into('<I',raw,536,1)
        with self.assertRaises(ValueError):retarget(bytes(raw))
    def test_reject_missing_adapter(self):
        raw=fixture().replace(b'TCEvents',b'XXEvents')
        with self.assertRaises(ValueError):retarget(raw)
    def test_reject_truncation(self):
        with self.assertRaises((ValueError,struct.error)):retarget(fixture()[:600])

if __name__ == '__main__':unittest.main()
