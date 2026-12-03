"""All reused baseline files must retain their exact bytes; reject extra files."""
import pathlib, sys, zipfile

def verify(archive, directory):
    with zipfile.ZipFile(archive) as source:
        assert source.testzip() is None
        originals={p.removeprefix('TCIRuntimeKit/'):source.read(p) for p in source.namelist() if not p.endswith('/')}
    actual={p.relative_to(directory).as_posix():p.read_bytes() for p in pathlib.Path(directory).rglob('*') if p.is_file()}
    expected_changes={'TCEvents.framework/TCEvents','TCEvents.framework/Info.plist'}
    for name, raw in originals.items():
        assert name in actual, 'Missing baseline member: '+name
        controls=name.startswith('TCControls.framework/') or name=='TCControls-source.tgz'
        if name not in expected_changes and not controls: assert actual[name] == raw, 'Reused member changed: '+name
    for name in set(actual)-set(originals):
        assert name.startswith('TCControls.framework/') or name == 'TCControls-source.tgz', 'Unexpected member: '+name
    assert 'TCControls.framework/TCControls' in actual
    print('PASS: verified baseline TCI/HIToolbox/trampoline/tools are byte-identical; only controls/events changed')
if __name__=='__main__':verify(sys.argv[1],pathlib.Path(sys.argv[2]))
