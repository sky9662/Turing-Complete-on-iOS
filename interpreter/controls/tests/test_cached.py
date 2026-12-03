import pathlib, sys, tempfile, unittest, zipfile
sys.path.insert(0,str(pathlib.Path(__file__).resolve().parents[1]))
from verify_cached import verify

class Baseline(unittest.TestCase):
    def setUp(self):
        self.temp=tempfile.TemporaryDirectory();self.addCleanup(self.temp.cleanup)
        self.root=pathlib.Path(self.temp.name);self.archive=self.root/'base.zip';self.kit=self.root/'kit'
        with zipfile.ZipFile(self.archive,'w') as z:
            for name,raw in {'TCI.framework/TCI':b'verified core','TCEvents.framework/TCEvents':b'old events',
                             'TCControls.framework/TCControls':b'old controls','TCControls-source.tgz':b'old source'}.items():
                z.writestr('TCIRuntimeKit/'+name,raw);self.write(name,raw)
        self.write('TCEvents.framework/TCEvents',b'new events')
        self.write('TCControls.framework/TCControls',b'new controls')
        self.write('TCControls-source.tgz',b'new corresponding source')
    def write(self,name,raw):
        path=self.kit/name;path.parent.mkdir(parents=True,exist_ok=True);path.write_bytes(raw)
    def test_allowed_changes(self):verify(self.archive,self.kit)
    def test_core_changed(self):
        self.write('TCI.framework/TCI',b'different core')
        with self.assertRaisesRegex(AssertionError,'Reused member changed'):verify(self.archive,self.kit)
    def test_missing_member(self):
        (self.kit/'TCI.framework/TCI').unlink()
        with self.assertRaisesRegex(AssertionError,'Missing baseline member'):verify(self.archive,self.kit)
    def test_unexpected_member(self):
        self.write('unrelated.dat',b'unexpected')
        with self.assertRaisesRegex(AssertionError,'Unexpected member'):verify(self.archive,self.kit)
if __name__=='__main__':unittest.main()
