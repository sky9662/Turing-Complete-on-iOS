"""Compare independently assembled A64 words with the fixed C++ fixture."""
import pathlib,re,struct,sys
sys.path.insert(0,str(pathlib.Path(__file__).resolve().parents[2]/'scripts'))
from tc_windows import thin,commands,SEG,u32
obj=thin(pathlib.Path(sys.argv[1]).read_bytes())
sections=[]
for c,x in commands(obj):
    if c!=SEG:continue
    for i in range(u32(x,64)):
        p=72+80*i
        if x[p:p+16].rstrip(b'\0')==b'__text':
            address,size=struct.unpack_from('<QQ',x,p+32);offset=u32(x,p+48)
            sections.append(bytes(obj[offset:offset+size]))
source=(pathlib.Path(__file__).parent/'test_long_budget.cc').read_text(encoding='utf-8')
body=source.split('constexpr uint32_t words[]={',1)[1].split('};',1)[0]
words=[int(x,16) for x in re.findall(r'0x[0-9a-f]+',body)]
expected=struct.pack('<'+'I'*len(words),*words)
assert sections==[expected], 'Assembled long workload differs from fixed instruction words'
print('PASS: independently assembled finite workload words match C++ fixture')
