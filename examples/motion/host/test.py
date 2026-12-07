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

    def run(path):
        return subprocess.run([app, engine, path, '--headless'], env=env,
                              text=True, capture_output=True, timeout=30)

    good = run(project)
    assert good.returncode == 0, (good.stdout, good.stderr)
    events = [line for line in good.stdout.splitlines()
              if line.startswith(('active:', 'engine returned'))]
    assert events == ['active: res://motion.tscn', 'active: res://arrival.tscn',
                      'engine returned to Terrane'], events
    assert 'ERROR:' not in good.stderr, good.stderr

    with tempfile.TemporaryDirectory() as directory:
        root = Path(directory)
        missing = run(root / 'missing-project')
        assert missing.returncode != 0 and 'missing-project' in missing.stderr, missing
        assert 'active:' not in missing.stdout, missing.stdout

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
    print('Embedded host: scene transition, clean return, missing project and missing scene passed.')


if __name__ == '__main__':
    main()
