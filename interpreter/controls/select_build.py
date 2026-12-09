"""Reuse a native-ARM64-verified runtime only for isolated event/UI changes.

An unknown path, interpreter source change, dependency change or core build/test
recipe change selects the original full ARM64 build. No test result is invented.
"""
import os, pathlib, subprocess, sys

BASELINE = 'f15540ab6fc38ffa253b359b9e49496d5ef4ff77'
REPO = os.environ.get('GITHUB_REPOSITORY', 'sky9662/Turing-Complete-on-iOS')
KIT_URL = f'https://github.com/{REPO}/raw/48ba14f901074def868e461626f4673c5c72434a/build-dependencies/TCIRuntimeKit.zip'
KIT_SHA256 = '835a792de3ce6f0017953588ce8faf7a9a1e9de0bb7f11134ca86645e7c1a7fe'
ROOT = pathlib.Path(__file__).resolve().parents[2]
ALLOWED = {'README.md', '.github/workflows/interpreter.yml',
           'interpreter/runtime/application_event.m', 'interpreter/runtime/local_control.m',
           'interpreter/runtime/test_events.m', 'interpreter/runtime/build_apple.sh'}

def section(text, start, end):
    if text.count(start) != 1 or text.count(end) != 1: raise ValueError('ambiguous recipe')
    return text.split(start,1)[1].split(end,1)[0]

def isolated(paths, original_recipe, recipe, original_workflow, workflow):
    if any(p.startswith('interpreter/controls/converter/') for p in paths): return False
    if any(pathlib.PurePosixPath(p).name in {'window_geometry.m', 'cloud_launch.m', 'main_stack.m',
           'imgui_modal.cpp', 'imgui_engine.m', 'imgui_modal_status.h', 'prepare_imgui.py', 'build_imgui.sh', 'render_probe.m'} for p in paths): return False
    if any(p.startswith('interpreter/controls/tests/imgui/') for p in paths): return False
    if any(p.startswith('interpreter/controls/tests/render_probe/') for p in paths): return False
    # A new/changed native content decoder or its dependency must execute its
    # host fixtures on ARM64, rather than only cross-compiling on Intel.
    native_content = {'SteamChunkBridge.c', 'SteamChunkBridge.h',
                      'build_decoder.sh', 'prepare_zstd.py', 'SecureInstallTree.c', 'SecureInstallTree.h'}
    if any(p.startswith('interpreter/controls/steam/') and
           pathlib.PurePosixPath(p).name in native_content for p in paths): return False
    if any(p not in ALLOWED and not p.startswith('interpreter/controls/') for p in paths): return False
    try:
        # The interpreter, keyboard, trampoline and rewritten native fixture must
        # retain the exact original build/test commands, including compiler flags.
        marker = 'events="$out/iphoneos/TCEvents.framework"'
        if original_recipe.split(marker)[0] != recipe.split(marker)[0]: return False
        if section(original_recipe, '# Test the core', 'kit="$out/TCIRuntimeKit"') != section(recipe, '# Test the core', 'kit="$out/TCIRuntimeKit"'): return False
        # This includes the exact distribution version and signature checks.
        if section(original_workflow, '  vixl-source:\n', '  vixl-apple:\n') != section(workflow, '  vixl-source:\n', '  vixl-apple:\n'): return False
    except ValueError: return False
    return True

def mode(worktree=False):
    def git(*args): return subprocess.check_output(['git', *args], cwd=ROOT).decode('utf-8')
    try:
        paths = git('diff','--name-only',BASELINE, *([] if worktree else ['HEAD'])).splitlines()
        old_recipe = git('show', BASELINE+':interpreter/runtime/build_apple.sh')
        old_workflow = git('show', BASELINE+':.github/workflows/interpreter.yml')
        def current(path):
            return (ROOT/path).read_text(encoding='utf-8') if worktree else git('show','HEAD:'+path)
        if isolated(paths, old_recipe, current('interpreter/runtime/build_apple.sh'), old_workflow, current('.github/workflows/interpreter.yml')): return 'controls'
    except (OSError, subprocess.CalledProcessError, UnicodeError): pass
    return 'full'

if __name__ == '__main__':
    selected = mode('--worktree' in sys.argv)
    if '--require-controls' in sys.argv:
        if selected != 'controls': raise SystemExit('Interpreter/dependency/recipe differs: the full ARM64 build is required')
    else:
        print('mode='+selected)
        print('runner='+('macos-15-intel' if selected == 'controls' else 'macos-15'))
