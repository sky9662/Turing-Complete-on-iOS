"""Pinned public API headers and headless host fixtures; never game input."""
import argparse
import hashlib
import io
import json
import pathlib
import tarfile
import urllib.request

VERSION = '1.92.6'
COMMIT = '6ded5230d043aa32c755e65c910c2af5002fb9f9'
SHA256 = '61ae06b25571161cb69ec1401f830cdb02f6bd685c39840daf087991fd7d8851'
URL = f'https://codeload.github.com/ocornut/imgui/tar.gz/{COMMIT}'
FILES = ('imgui.h', 'imgui_internal.h', 'imconfig.h', 'imgui.cpp',
         'imgui_draw.cpp', 'imgui_tables.cpp', 'imgui_widgets.cpp',
         'imstb_rectpack.h', 'imstb_textedit.h', 'imstb_truetype.h', 'LICENSE.txt')


def prepare(output, archive=None):
    if archive is not None:
        if archive.stat().st_size > 8 * 1024 * 1024:
            raise ValueError('unexpected public archive size')
        raw = archive.read_bytes()
    else:
        with urllib.request.urlopen(URL, timeout=60) as response:
            raw = response.read(8 * 1024 * 1024 + 1)
    if not 0 < len(raw) <= 8 * 1024 * 1024 or hashlib.sha256(raw).hexdigest() != SHA256:
        raise ValueError('pinned public ImGui archive mismatch')
    data = {}
    with tarfile.open(fileobj=io.BytesIO(raw), mode='r:gz') as source:
        for name in FILES:
            member = source.getmember(f'imgui-{COMMIT}/{name}')
            if not member.isfile() or not 0 < member.size <= 4 * 1024 * 1024:
                raise ValueError('unexpected public source member')
            data[name] = source.extractfile(member).read()
    if f'#define IMGUI_VERSION       "{VERSION}"'.encode() not in data['imgui.h']:
        raise ValueError('public API version mismatch')
    if b'Permission is hereby granted' not in data['LICENSE.txt']:
        raise ValueError('upstream MIT notice missing')
    output.mkdir(parents=True, exist_ok=True)
    data['ImGui-API-source.tar.gz'] = raw
    provenance = dict(version=VERSION, commit=COMMIT, archive_sha256=SHA256,
                      archive_url=URL, runtime_api_headers_only=True,
                      implementation_used_only_in_host_fixtures=True)
    data['ImGui-API-provenance.json'] = (json.dumps(provenance, indent=2) + '\n').encode()
    # Fixed names only; preserve any conflicting cache instead of replacing it.
    for name, content in data.items():
        path = output / name
        if path.exists():
            if path.is_symlink() or not path.is_file() or path.read_bytes() != content:
                raise ValueError('public source cache differs; preserve it for inspection')
        else:
            with path.open('xb') as stream:
                stream.write(content)
    return provenance


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('output', type=pathlib.Path)
    parser.add_argument('--archive', type=pathlib.Path)
    args = parser.parse_args()
    prepare(args.output, args.archive)
    print('PASS: pinned ImGui API/source SHA-256 and complete MIT notice; no game input')
