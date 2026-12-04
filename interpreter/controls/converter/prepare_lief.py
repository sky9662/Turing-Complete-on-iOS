#!/usr/bin/env python3
"""Pinned official data-rewriting SDK and corresponding-source provenance.

Public dependencies only. Never reads a game, credential or device record.
"""
from pathlib import Path, PurePosixPath
import hashlib
import io
import json
import re
import sys
import tarfile
import urllib.request
import zipfile

VERSION = '1.0.0'
COMMIT = 'd05b3499b6934137e917c009a4df0a9dc8cb11c5'
SOURCE = (20012723, '120929e1bf9dbc1f6e4d4f0aadf5f4bd4b5efac7cffae8c24c0faafcce4fbfae')
SDKS = {
    'iOS-arm64': (25117157, '556026160349673239e93a335ff8bdd70a95e117cbc2e2a73d98d8f506e3ca48'),
    'Darwin-arm64': (25324596, 'c7bedf2e2acab9bced1c8701b06261fc6f4eba1957f80cbf86323a3f5e172167'),
    'Darwin-x86_64': (28246203, 'f15541e53344b3bb58078472bd9ab737b9f89cd24d51f46866066e554ead7107'),
    'Linux-x86_64': (30459039, '81b86bcc69d311a01ec1914d26c31ebbb605ac761ec02f10bc5b588de74a8e91'),
}

def fetch(path, url, pin):
    size, digest = pin
    if path.exists():
        if path.is_symlink() or not path.is_file() or path.stat().st_size != size:
            raise ValueError('Dependency cache is not the pinned regular file')
        data = path.read_bytes()
    else:
        with urllib.request.urlopen(url, timeout=45) as response:
            data = response.read(size + 1)
    if len(data) != size or hashlib.sha256(data).hexdigest() != digest:
        raise ValueError('Pinned dependency size/digest mismatch')
    path.write_bytes(data)
    return path

def target(root, parts):
    if not parts or any(x in ('', '.', '..') for x in parts):
        raise ValueError('Unsafe archive path')
    result = root.joinpath(*parts)
    if not result.resolve().is_relative_to(root):
        raise ValueError('Archive escapes its directory')
    for parent in (result, *result.parents):
        if parent == root: break
        if parent.is_symlink(): raise ValueError('Dependency destination contains a link')
    return result

def notices(source):
    records = []
    with tarfile.open(source, 'r:gz') as archive:
        for member in archive:
            if not member.isfile(): continue
            path = PurePosixPath(member.name)
            if path.parts == ('LIEF-' + COMMIT, 'LICENSE'):
                records.append((member.name, archive.extractfile(member).read()))
            elif len(path.parts) == 3 and path.parts[1] == 'third-party' and path.suffix == '.zip':
                if member.size > 32*1024*1024: raise ValueError('Unexpected dependency source size')
                with zipfile.ZipFile(io.BytesIO(archive.extractfile(member).read())) as nested:
                    if len(nested.infolist()) > 100000: raise ValueError('Unexpected dependency source tree')
                    for item in nested.infolist():
                        name = PurePosixPath(item.filename).name.lower()
                        if item.is_dir() or not any(word in name for word in ('license', 'notice', 'copying', 'copyright')): continue
                        if item.file_size > 1024*1024: raise ValueError('Unexpected notice size')
                        records.append((member.name + ':' + item.filename, nested.read(item)))
    if not any(name.endswith('/LICENSE') and b'Apache License' in data for name, data in records):
        raise ValueError('Missing upstream Apache license')
    if sum(len(data) for _, data in records) > 16*1024*1024: raise ValueError('Unexpected notices volume')
    text = ('LIEF 1.0.0, copyright LIEF contributors. Apache-2.0.\n'
            'Official static SDK; runtime/assembler support disabled.\n'
            'Exact corresponding source, including vendored dependencies, is bundled as LIEF-source.tar.gz.\n'
            'The following upstream notices are retained, including build/test/binding dependencies that may not be linked.\n\n')
    for name, data in records:
        text += '\n--- ' + name + ' ---\n' + data.decode('utf-8', errors='replace') + '\n'
    return text

def prepare(destination, platform):
    if platform not in SDKS: raise ValueError('Unsupported SDK platform')
    root = Path(destination).resolve(); root.mkdir(parents=True, exist_ok=True)
    source = fetch(root/'LIEF-source.tar.gz', 'https://codeload.github.com/lief-project/LIEF/tar.gz/' + COMMIT, SOURCE)
    archive = fetch(root/('LIEF-' + platform + '.tar.gz'),
                    f'https://github.com/lief-project/LIEF/releases/download/{VERSION}/LIEF-{VERSION}-{platform}.tar.gz', SDKS[platform])
    sdk = root/platform; sdk.mkdir(exist_ok=True)
    total = 0
    with tarfile.open(archive, 'r:gz') as files:
        for member in files:
            path = PurePosixPath(member.name)
            if path.is_absolute() or not path.parts or path.parts[0] != f'LIEF-{VERSION}-{platform}': raise ValueError('Unexpected SDK root')
            parts = path.parts[1:]
            if not parts or (parts[0] != 'include' and parts != ('lib','libLIEF.a')): continue
            output = target(sdk, parts)
            if member.isdir(): output.mkdir(parents=True, exist_ok=True); continue
            if not member.isfile(): raise ValueError('SDK links/special files are not extracted')
            total += member.size
            if total > 128*1024*1024: raise ValueError('Unexpected SDK size')
            output.parent.mkdir(parents=True, exist_ok=True)
            output.write_bytes(files.extractfile(member).read())
    config = (sdk/'include/LIEF/config.h').read_text()
    if re.search(r'^\s*#define\s+LIEF_(RUNTIME|ASM)_SUPPORT\b', config, re.M):
        raise ValueError('Runtime/assembler SDK is outside this data-only converter')
    if not (sdk/'lib/libLIEF.a').is_file(): raise ValueError('Missing static SDK')
    (root/'LICENSES-LIEF.txt').write_text(notices(source), encoding='utf-8')
    (root/'LIEF-provenance.json').write_text(json.dumps({
        'version':VERSION, 'commit':COMMIT, 'platform':platform,
        'sdk_sha256':SDKS[platform][1], 'source_sha256':SOURCE[1],
        'runtime_support':False, 'assembler_support':False,
    }, indent=2)+'\n', encoding='utf-8')
    print('PASS: pinned LIEF SDK/source hashes, disabled runtime/assembler and upstream notices')
    return sdk

if __name__ == '__main__': prepare(sys.argv[1], sys.argv[2])
