#!/usr/bin/env python3
"""Fetch only a pinned public decoder dependency; no account or game input."""
from pathlib import Path, PurePosixPath
import hashlib
import sys
import tarfile
import urllib.request

VERSION = '1.6.0'
SHA256 = '2ba599ae2a257976278e7e71e998433a387bfd18aa7b78678229fd5d84f5e9b8'
SIZE = 2564432
URL = 'https://github.com/meta/zstd/releases/download/v1.6.0/zstd-1.6.0.tar.gz'

def prepare(destination):
    destination = Path(destination).resolve()
    destination.mkdir(parents=True, exist_ok=True)
    archive = destination / f'zstd-{VERSION}.tar.gz'
    if archive.exists():
        if archive.is_symlink() or archive.stat().st_size != SIZE:
            raise ValueError('Dependency archive must be a regular file')
        data = archive.read_bytes()
    else:
        with urllib.request.urlopen(URL, timeout=45) as response:
            data = response.read(SIZE + 1)
    if len(data) != SIZE or hashlib.sha256(data).hexdigest() != SHA256:
        raise ValueError('Pinned Zstandard archive digest mismatch')
    archive.write_bytes(data)
    root = destination / f'zstd-{VERSION}'
    with tarfile.open(archive, 'r:gz') as source:
        for member in source:
            parts = PurePosixPath(member.name).parts
            if (not parts or parts[0] != root.name or
                    any(p in ('', '.', '..') for p in parts) or
                    PurePosixPath(member.name).is_absolute()):
                raise ValueError('Unsafe dependency archive path')
            if len(parts) < 2 or (parts[1] != 'lib' and parts[1:] != ('LICENSE',)):
                continue
            if not member.isdir() and not member.isfile():
                raise ValueError('Dependency links are not extracted')
            target = destination.joinpath(*parts)
            if not target.resolve().is_relative_to(destination):
                raise ValueError('Dependency path escapes its build directory')
            for parent in (target, *target.parents):
                if parent == destination:
                    break
                if parent.is_symlink():
                    raise ValueError('Dependency path contains a symbolic link')
            if member.isdir():
                target.mkdir(parents=True, exist_ok=True)
            else:
                target.parent.mkdir(parents=True, exist_ok=True)
                target.write_bytes(source.extractfile(member).read())
    print(f'PASS: pinned Zstandard {VERSION} archive SHA-256 verified')
    return root

if __name__ == '__main__':
    prepare(sys.argv[1])
