# SPDX-License-Identifier: GPL-3.0-only
import pathlib,sys,zipfile
root=pathlib.Path(sys.argv[1])
with zipfile.ZipFile(root/'fixture.zip') as z:
    assert z.testzip() is None
    assert len(z.infolist())==3
    assert z.read('Payload/Example.app/runner')==bytes((x*17)&255 for x in range(700000))
    assert z.read('Payload/Example.app/資料/é.txt')=='hello 🌍'.encode()
    assert z.read('Payload/Example.app/empty')==b''
    for entry in z.infolist():
        assert entry.compress_type==zipfile.ZIP_STORED and entry.flag_bits&0x808==0x808
        assert entry.create_system==3
        assert entry.external_attr>>16==(0o100755 if entry.filename.endswith('/runner') else 0o100644)
        assert entry.date_time==(1980,1,1,0,0,0)
try:zipfile.ZipFile(root/'failed.zip');raise AssertionError('partial file presented as complete')
except zipfile.BadZipFile:pass
print('PASS: independent Python ZIP decoder verifies all bytes, CRC, names, descriptors and executable modes')
