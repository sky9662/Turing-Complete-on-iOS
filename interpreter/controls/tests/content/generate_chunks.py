"""Regenerate synthetic vectors with system encoders, independently of decoder.

Linux: requires system libzstd, liblzma headers/library, C compiler and openssl.
This program has no Steam/account/game input. Generated JSON is checked in.
"""
import base64
import ctypes as c
import ctypes.util
import hashlib
import io
import json
from pathlib import Path
import struct
import subprocess
import tempfile
import zipfile
import zlib

plain = bytes(range(256))*16 + b'Independent Steam chunk fixture.'*31
def b64(data): return base64.b64encode(data).decode()
def u32(n): return struct.pack('<I',n)
crc=zlib.crc32(plain)
cases=[]
def add(name,data,valid=True): cases.append({'name':name,'data':b64(data),'valid':valid})
add('raw',plain)
for method,name in [(zipfile.ZIP_STORED,'stored'),(zipfile.ZIP_DEFLATED,'deflate')]:
    stream=io.BytesIO()
    with zipfile.ZipFile(stream,'w',compression=method) as archive:
        archive.writestr('synthetic.bin',plain)
    data=stream.getvalue();add('zip-'+name,data)
    corrupt=bytearray(data);corrupt[14]^=1;add('zip-'+name+'-CRC',corrupt,False)
    corrupt=bytearray(data);corrupt[6]|=1;add('zip-'+name+'-encrypted',corrupt,False)
    add('zip-'+name+'-truncated',data[:32],False)

# Force a descriptor by writing to a non-seekable stream.
class Streaming(io.BytesIO):
    def seekable(self): return False
    def seek(self,*args): raise io.UnsupportedOperation()
stream=Streaming()
with zipfile.ZipFile(stream,'w',compression=zipfile.ZIP_DEFLATED) as archive:
    archive.writestr('synthetic.bin',plain)
data=stream.getvalue();add('zip-descriptor',data)
corrupt=bytearray(data);offset=corrupt.index(b'PK\x07\x08');corrupt[offset+4]^=1
add('zip-descriptor-CRC',corrupt,False)

# LZMA1EXT explicitly omits the EOS marker, as Steam VZip does.
with tempfile.TemporaryDirectory() as temporary:
    root=Path(temporary);source=root/'encode.c';binary=root/'encode'
    source.write_text(r'''
#include <lzma.h>
#include <stdio.h>
#include <stdlib.h>
int main(void) {
    unsigned char input[65536], output[65536], props[5];
    size_t n=fread(input,1,sizeof input,stdin), used=0;
    lzma_options_lzma options;
    if (lzma_lzma_preset(&options,6)) return 2;
    options.ext_flags=0;
    lzma_filter filters[]={{LZMA_FILTER_LZMA1EXT,&options},{LZMA_VLI_UNKNOWN,NULL}};
    if (lzma_properties_encode(&filters[0],props) != LZMA_OK) return 3;
    if (lzma_raw_buffer_encode(filters,NULL,input,n,output,&used,sizeof output) != LZMA_OK) return 4;
    fwrite(props,1,5,stdout);fwrite(output,1,used,stdout);return 0;
}
''')
    subprocess.run(['cc',str(source),'-llzma','-o',str(binary)],check=True)
    encoded=subprocess.run([str(binary)],input=plain,stdout=subprocess.PIPE,check=True).stdout
data=b'VZa'+u32(crc)+encoded+u32(crc)+u32(len(plain))+b'zv'
add('vzip-no-EOS',data)
for name,index in [('CRC',-10),('size',-6),('footer',-1),('dictionary',11)]:
    corrupt=bytearray(data);corrupt[index]^=0xff;add('vzip-'+name,corrupt,False)
add('vzip-truncated',data[:20],False)
add('vzip-trailing-raw',data[:-10]+b'garbage'+data[-10:],False)

reference=c.CDLL(ctypes.util.find_library('zstd'))
reference.ZSTD_compressBound.argtypes=[c.c_size_t];reference.ZSTD_compressBound.restype=c.c_size_t
reference.ZSTD_compress.argtypes=[c.c_void_p,c.c_size_t,c.c_void_p,c.c_size_t,c.c_int]
reference.ZSTD_compress.restype=c.c_size_t
output=c.create_string_buffer(reference.ZSTD_compressBound(len(plain)))
size=reference.ZSTD_compress(output,len(output),plain,len(plain),3)
assert size < len(output)
frame=output.raw[:size]
data=b'VSZa'+u32(crc)+frame+u32(crc)+u32(len(plain))+u32(0)+b'zsv'
add('vzstd',data)
for name,index in [('CRC',-15),('size',-11),('footer',-1),('frame',8)]:
    corrupt=bytearray(data);corrupt[index]^=0xff;add('vzstd-'+name,corrupt,False)
add('vzstd-trailing-frame',data[:-15]+frame+data[-15:],False)
add('vzstd-truncated',data[:20],False)

key=bytes(range(32));iv=bytes(range(16))
def encrypt(mode,value,extra=()):
    return subprocess.run(['openssl','enc','-'+mode,'-K',key.hex(),*extra],input=value,stdout=subprocess.PIPE,check=True).stdout
encrypted=encrypt('aes-256-ecb',iv,('-nopad',))+encrypt('aes-256-cbc',data,('-iv',iv.hex()))
fixture={'provenance':'Independent system encoders; synthetic bytes only; no Steam/game input.',
         'plaintext':b64(plain),'sha1':hashlib.sha1(plain).hexdigest(),
         'adler':zlib.adler32(plain,0),'cases':cases,'encrypted_vzstd':b64(encrypted)}
Path(__file__).with_name('chunks.json').write_text(json.dumps(fixture,indent=2)+'\n')
print('Generated',len(cases),'independent synthetic chunk fixtures')
