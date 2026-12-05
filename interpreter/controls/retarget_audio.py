"""Retarget one ordinary unsigned iOS OpenAL import to the signed PCM adapter.
No instructions, dependencies, permissions, entitlements or DRM changes.
"""
import argparse, pathlib
from retarget_imports import retarget_bindings
NATIVE = '/System/Library/Frameworks/OpenAL.framework/OpenAL'
ADAPTER = '@executable_path/Frameworks/TCEvents.framework/TCEvents'
SYMBOL = '_alBufferData'
def retarget(raw):
    return retarget_bindings(raw,NATIVE,ADAPTER,(SYMBOL,))

if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__); parser.add_argument('source', type=pathlib.Path); parser.add_argument('output', type=pathlib.Path)
    args = parser.parse_args()
    result, audit = retarget(args.source.read_bytes())
    with args.output.open('xb') as out: out.write(result)
    print(audit)
