import pathlib, sys, unittest
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[1]))
from select_build import isolated

RECIPE='unchanged core\nevents="$out/iphoneos/TCEvents.framework"\nevent section\n# Test the core\nnative signed fixture\nkit="$out/TCIRuntimeKit"\npack\n'
WORKFLOW='portable\n  vixl-source:\nsigned source version 5.1.0-3\n  vixl-apple:\nfull tests\n'
class Selection(unittest.TestCase):
    def selected(self,paths,recipe=RECIPE,workflow=WORKFLOW): return isolated(paths,RECIPE,recipe,WORKFLOW,workflow)
    def test_events_only(self): self.assertTrue(self.selected(['interpreter/runtime/local_control.m','interpreter/controls/TCControlsHost.swift']))
    def test_interpreter_change(self): self.assertFalse(self.selected(['interpreter/runtime/bridge.cc']))
    def test_unknown_runtime(self): self.assertFalse(self.selected(['interpreter/runtime/new_wrapper.cc']))
    def test_prepare_copy(self): self.assertFalse(self.selected(['interpreter/runtime/prepare_copy.py']))
    def test_build_flags(self): self.assertFalse(self.selected([],RECIPE.replace('unchanged core','changed compiler flags')))
    def test_native_fixture(self): self.assertFalse(self.selected([],RECIPE.replace('native signed fixture','skip native fixture')))
    def test_dependency_version(self): self.assertFalse(self.selected([],workflow=WORKFLOW.replace('5.1.0-3','different version')))
    def test_unknown_recipe(self): self.assertFalse(self.selected([],RECIPE.replace('# Test the core','missing marker')))
    def test_runtime_readme(self): self.assertFalse(self.selected(['interpreter/runtime/README.md']))
    def test_native_content(self):
        for name in ['SteamChunkBridge.c','SteamChunkBridge.h','build_decoder.sh','prepare_zstd.py','SecureInstallTree.c','SecureInstallTree.h']:
            self.assertFalse(self.selected(['interpreter/controls/steam/'+name]))
    def test_native_converter(self):
        for name in ['prepare.cc','TCConverter.h','prepare_lief.py','build.sh']:
            self.assertFalse(self.selected(['interpreter/controls/converter/'+name]))
    def test_native_window_lifecycle(self):
        for name in ['window_geometry.m','cloud_launch.m','main_stack.m','imgui_modal.cpp',
                     'imgui_engine.m','imgui_modal_status.h','prepare_imgui.py','build_imgui.sh','render_probe.m']:
            self.assertFalse(self.selected(['interpreter/controls/'+name]))
        self.assertFalse(self.selected(['interpreter/controls/tests/imgui/main.cpp']))
        self.assertFalse(self.selected(['interpreter/controls/tests/render_probe/provider.m']))
if __name__=='__main__':unittest.main()
