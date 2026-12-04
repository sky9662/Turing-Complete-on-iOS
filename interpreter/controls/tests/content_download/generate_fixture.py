"""Independent synthetic Steam manifest ZIP around existing synthetic chunk.

Uses only Python stdlib and tests/content/chunks.json, never Steam/game files.
"""
import base64
import io
import json
from pathlib import Path
import struct
import zipfile

def varint(value):
    result=bytearray()
    while value > 127:
        result.append((value & 127)|128);value >>= 7
    return bytes(result)+bytes([value])
def number(field,value):return varint(field<<3)+varint(value)
def blob(field,value):return varint(field<<3|2)+varint(len(value))+value
def fixed(field,value):return varint(field<<3|5)+struct.pack('<I',value)
def frame(magic,value):return struct.pack('<II',magic,len(value))+value

root=Path(__file__).resolve().parent
source=json.loads((root.parent/'content/chunks.json').read_text())
plain=base64.b64decode(source['plaintext']);encrypted=base64.b64decode(source['encrypted_vzstd'])
sha=bytes.fromhex(source['sha1'])
chunk=blob(1,sha)+fixed(2,source['adler'])+number(4,len(plain))+number(5,len(encrypted))
file=blob(1,b'Game.app/fixture.dat')+number(2,len(plain))+blob(5,sha)+blob(6,chunk)
metadata=number(1,42)+number(2,99)+number(5,len(plain))+number(6,len(encrypted))
raw=frame(0x71f617d0,blob(1,file))+frame(0x1f4812be,metadata)+frame(0x1b81b817,b'')+struct.pack('<I',0x32c415ab)
stream=io.BytesIO()
with zipfile.ZipFile(stream,'w',compression=zipfile.ZIP_DEFLATED) as archive:archive.writestr('synthetic-manifest',raw)
source={'provenance':'Independent synthetic protocol/ZIP encoders; no Steam/game input.',
        'raw':base64.b64encode(raw).decode(),'zip':base64.b64encode(stream.getvalue()).decode(),
        'encrypted':source['encrypted_vzstd'],'plaintext':source['plaintext']}
(root/'fixture.json').write_text(json.dumps(source,indent=2)+'\n')
print('Generated synthetic framed/ZIP manifest and encrypted-chunk fixture')
