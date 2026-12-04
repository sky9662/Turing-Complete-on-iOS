#!/usr/bin/env python3
"""Adapt only upstream LIEF's default logger factory for app-sandbox use.

Upstream iOS initializes a /tmp/lief.log sink before disable/set_logger can run.
Use a null sink on every target. Keep explicit set_path and all parser/runtime
code unchanged; rebuild only the identified logging object, preserving every
other official SDK archive member byte for byte.
"""
from pathlib import Path, PurePosixPath
import hashlib
import io
import json
import subprocess
import sys
import tarfile
import zipfile

SOURCE_SHA = '120929e1bf9dbc1f6e4d4f0aadf5f4bd4b5efac7cffae8c24c0faafcce4fbfae'
SPDLOG_SHA = 'b11912a82d149792fef33fabd0503b13d54aeac25c1464755461d4108ea71fc2'
SYMBOL = '_ZN4LIEF7logging7disableEv'

def prepare(directory):
    root = Path(directory).resolve()
    archive = root/'LIEF-source.tar.gz'
    if hashlib.sha256(archive.read_bytes()).hexdigest() != SOURCE_SHA: raise ValueError('Wrong upstream source')
    output = root/'logging-patch'; output.mkdir(exist_ok=True)
    with tarfile.open(archive) as source:
        members = {m.name:m for m in source if m.isfile()}
        for name in ('logging.cpp','logging.hpp','messages.hpp'):
            matches = [m for key,m in members.items() if key.endswith('/src/'+name) and key.count('/')==2]
            if len(matches)!=1: raise ValueError('Ambiguous upstream logger source')
            data = source.extractfile(matches[0]).read()
            if name == 'logging.cpp':
                original = data
                text = data.decode('utf-8')
                marker = '  std::shared_ptr<spdlog::logger> sink;\n'
                start = text.index(marker)
                end = text.index('  sink->set_level(spdlog::level::warn);',start)
                if '/tmp/lief.log' not in text or 'PLATFORMS::PLAT_IOS' not in text[start:end]:
                    raise ValueError('Unexpected logger factory')
                text = text[:start]+('  // Modified by sky9662, 2026-12-04: never create an implicit file sink.\n'
                    '  auto sink = std::make_shared<spdlog::logger>(name,\n'
                    '      std::make_shared<spdlog::sinks::null_sink_mt>());\n\n')+text[end:]
                text = text.replace('#include "spdlog/sinks/basic_file_sink.h"',
                    '#include "spdlog/sinks/basic_file_sink.h"\n#include "spdlog/sinks/null_sink.h"',1)
                data = text.encode('utf-8')
                (output/'source-patch.json').write_text(json.dumps({
                    'upstream_source_sha256':SOURCE_SHA,
                    'upstream_logging_cpp_sha256':hashlib.sha256(original).hexdigest(),
                    'patched_logging_cpp_sha256':hashlib.sha256(data).hexdigest(),
                    'change':'default logger uses a null sink; no implicit filesystem access; explicit set_path unchanged',
                },indent=2)+'\n')
            (output/name).write_bytes(data)
        spd = [m for key,m in members.items() if key.endswith('/third-party/spdlog-1.17.0.zip')]
        if len(spd)!=1: raise ValueError('Missing exact spdlog source')
        data = source.extractfile(spd[0]).read()
        if hashlib.sha256(data).hexdigest()!=SPDLOG_SHA: raise ValueError('Wrong spdlog source')
        with zipfile.ZipFile(io.BytesIO(data)) as files:
            total=0
            for item in files.infolist():
                parts=PurePosixPath(item.filename).parts
                if len(parts)<3 or parts[:2]!=('spdlog-1.17.0','include') or item.is_dir(): continue
                if any(x in ('','.','..') for x in parts) or item.file_size>4*1024*1024: raise ValueError('Unsafe header')
                total+=item.file_size
                if total>32*1024*1024: raise ValueError('Unexpected headers size')
                dest=output/'spdlog';dest=dest.joinpath(*parts[1:])
                if dest.is_symlink(): raise ValueError('Header destination is a link')
                dest.parent.mkdir(parents=True,exist_ok=True);dest.write_bytes(files.read(item))
    print('PASS: exact upstream logger source patched to a null default sink')

def members(data):
    if not data.startswith(b'!<arch>\n'): raise ValueError('Expected ordinary static archive')
    result=[];p=8
    while p<len(data):
        header=data[p:p+60]
        if len(header)!=60 or header[58:]!=b'`\n': raise ValueError('Malformed archive header')
        size=int(header[48:58]);name=header[:16].decode('ascii').strip();p+=60
        if size<0 or size>len(data)-p: raise ValueError('Truncated archive member')
        body=data[p:p+size];p+=size+(size&1)
        if name.startswith('#1/'):
            length=int(name[3:])
            if length>len(body): raise ValueError('Truncated archive name')
            name=body[:length].decode('utf-8').rstrip('\0');body=body[length:]
        if name in ('/','//','/SYM64/') or name.startswith('__.SYMDEF'): continue
        result.append((name,body))
    if p!=len(data): raise ValueError('Unexpected archive padding')
    return result

def replace(library, logger, output, ar, nm):
    library,logger,output=map(lambda p:Path(p).resolve(),(library,logger,output))
    if output.exists(): raise ValueError('Preserve existing patched archives')
    original=members(library.read_bytes());folder=output.parent/'logger-objects';folder.mkdir(exist_ok=True)
    candidates=[];paths=[]
    for i,(name,data) in enumerate(original):
        path=folder/f'object-{i:05d}.o';path.write_bytes(data);paths.append(str(path))
        if (SYMBOL+'\0').encode() not in data: continue
        flags=['-gUj'] if sys.platform=='darwin' else ['-g','--defined-only']
        names=subprocess.check_output([nm,*flags,str(path)],text=True).splitlines()
        if any(line.split()[-1].lstrip('_')==SYMBOL.lstrip('_') for line in names if line.split()):candidates.append(i)
    if len(candidates)!=1: raise ValueError('Expected exactly one defined upstream logger object')
    index=candidates[0];Path(paths[index]).write_bytes(logger.read_bytes())
    for start in range(0,len(paths),64): subprocess.run([ar,'qc',str(output),*paths[start:start+64]],check=True)
    subprocess.run([ar,'s',str(output)],check=True)
    patched=members(output.read_bytes())
    if len(patched)!=len(original): raise ValueError('Archive member count changed')
    for i,((_,a),(_,b)) in enumerate(zip(original,patched)):
        expected=logger.read_bytes() if i==index else a
        if b!=expected: raise ValueError('Unexpected SDK object change')
    result={'original_archive_sha256':hashlib.sha256(library.read_bytes()).hexdigest(),
        'patched_archive_sha256':hashlib.sha256(output.read_bytes()).hexdigest(),
        'replacement_object_sha256':hashlib.sha256(logger.read_bytes()).hexdigest(),
        'replaced_member_index':index,'original_member_name':original[index][0],
        'members':len(original),'all_other_objects_byte_identical':True}
    output.with_suffix('.json').write_text(json.dumps(result,indent=2)+'\n')
    print('PASS: replaced one logger object; every other pinned SDK object is byte-identical')

if __name__=='__main__':
    if sys.argv[1]=='prepare':prepare(sys.argv[2])
    elif sys.argv[1]=='archive':replace(*sys.argv[2:])
    else:raise ValueError('Unknown mode')
