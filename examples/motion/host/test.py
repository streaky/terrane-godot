"""Run the built Terrane host against a real engine without a display."""

import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile


def main():
    app, engine = (Path(arg).resolve(strict=True) for arg in sys.argv[1:])
    project = Path(__file__).resolve().parent / '.trn/game'
    env = os.environ.copy()
    for key in ('DISPLAY', 'WAYLAND_DISPLAY'):
        env.pop(key, None)

    def run(path, executable=app):
        return subprocess.run([executable, engine, path, '--headless'], env=env,
                              text=True, capture_output=True, timeout=30)

    def expect_clean_transition(result):
        assert result.returncode == 0, result
        events = [line for line in result.stdout.splitlines()
                  if line.startswith(('active:', 'engine returned'))]
        assert events == ['active: res://motion.tscn', 'active: res://arrival.tscn',
                          'engine returned to Terrane'], events
        assert 'ERROR:' not in result.stderr, result.stderr

    expect_clean_transition(run(project))

    with tempfile.TemporaryDirectory() as directory:
        root = Path(directory)
        missing = run(root / 'missing-project')
        assert missing.returncode != 0 and 'missing-project' in missing.stderr, missing
        assert 'active:' not in missing.stdout, missing.stdout
        # Neither a literal percent escape nor leading/trailing whitespace may
        # be rewritten by Godot. The rewritten paths are not valid projects.
        for name in ('game%20test', ' game with spaces '):
            relocated = root / name
            shutil.copytree(project, relocated)
            expect_clean_transition(run(relocated))

        # Check both names Godot tries for an executable with an extension.
        renamed = root / 'copied-host.bin'
        shutil.copy2(app, renamed)
        for directory in (root, relocated):
            for name in ('copied-host.pck', 'copied-host.bin.pck'):
                pack = directory / name
                pack.touch()
                stray = run(relocated, renamed)
                assert stray.returncode != 0 and pack.name in stray.stderr, stray
                assert 'auto-discovery' in stray.stderr and 'active:' not in stray.stdout, stray
                pack.unlink()
        expect_clean_transition(run(relocated, renamed))

        # Starting successfully is not sufficient: a rejected scene change must
        # return an error to the caller, not hang or announce a new active scene.
        for name in ('project.godot', 'motion.tscn'):
            shutil.copyfile(project / name, root / name)
        shutil.copytree(project / '.godot', root / '.godot')
        rejected = run(root)
        assert rejected.returncode != 0 and 'arrival.tscn' in rejected.stderr, rejected
        assert 'active: res://motion.tscn' in rejected.stdout, rejected.stdout
        assert 'active: res://arrival.tscn' not in rejected.stdout, rejected.stdout
        assert 'engine returned to Terrane' not in rejected.stdout, rejected.stdout
    print('Embedded host: path handling, stray packs, scene transition, clean return, missing project and missing scene passed.')


if __name__ == '__main__':
    main()
