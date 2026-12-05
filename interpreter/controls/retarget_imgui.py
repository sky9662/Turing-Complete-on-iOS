"""Route three ordinary UI imports in unsigned, already converted iOS data.

Only existing provider ordinals change. This operation does not establish the
provider ABI; the caller must select the separately validated fixed profile.
No instructions, dependencies, permissions, signing or Steam checks change.
"""
import argparse
import pathlib
from retarget_imports import retarget_bindings

NATIVE = '@executable_path/Frameworks/game_engine.dylib'
ADAPTER = '@executable_path/Frameworks/TCEvents.framework/TCEvents'
SYMBOLS = ('_igBegin', '_igBeginPopupModal', '_igSetNextWindowPos')

def retarget(raw):
    return retarget_bindings(raw,NATIVE,ADAPTER,SYMBOLS)

if __name__ == '__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('source',type=pathlib.Path);parser.add_argument('output',type=pathlib.Path)
    args=parser.parse_args();result,audit=retarget(args.source.read_bytes())
    with args.output.open('xb') as output:output.write(result)
    print(audit)
