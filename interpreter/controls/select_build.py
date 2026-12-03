"""Reuse a native-ARM64-verified runtime only for isolated event/UI changes.

An unknown path, interpreter source change, dependency change or core build/test
recipe change selects the original full ARM64 build. No test result is invented.
"""
import pathlib, subprocess, sys

BASELINE = '29811221421861ac9c6e9dc423fcaf855430456a'
KIT_URL = 'https://github.com/sky9662/macos-on-ios-build/releases/download/tc-vixl-device-probe-47170958816-1/TCIRuntimeKit.zip'
KIT_SHA256 = '8bd941a81be56b7b0be2a3f23a736e0acbd1625cd19c193feb565ad347b8e93b'
ROOT = pathlib.Path(__file__).resolve().parents[2]
ALLOWED = {'README.md', '.github/workflows/interpreter.yml',
           'interpreter/runtime/application_event.m', 'interpreter/runtime/local_control.m',
           'interpreter/runtime/test_events.m', 'interpreter/runtime/build_apple.sh'}

def section(text, start, end):
    if text.count(start) != 1 or text.count(end) != 1: raise ValueError('ambiguous recipe')
    return text.split(start,1)[1].split(end,1)[0]

def isolated(paths, original_recipe, recipe, original_workflow, workflow):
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
