"""Check the room game's observable pickups and observer lifetimes in Godot."""

import os
from pathlib import Path
import subprocess
import sys


def main():
    app, engine = (Path(arg).resolve(strict=True) for arg in sys.argv[1:])
    project = Path(__file__).resolve().parent / '.trn/game'
    env = os.environ.copy()
    for key in ('DISPLAY', 'WAYLAND_DISPLAY'):
        env.pop(key, None)
    run = subprocess.run([app, engine, project], env=env, capture_output=True,
                         text=True, timeout=30)
    assert run.returncode == 0, (run.returncode, run.stdout, run.stderr)
    assert 'ERROR:' not in run.stderr, run.stderr
    events = [line for line in run.stdout.splitlines()
              if line.startswith(('score:', 'inventory:', 'exit:'))]
    assert events[:1] == ['score: emerald'], events
    # Delivery order between independent observers is not part of the contract.
    assert sorted(events[1:-1]) == ['inventory: stored', 'score: stored'], events
    assert events[-1].startswith('exit: carrying ') and events[-1] != 'exit: carrying ', events
    print('\n'.join(events))


if __name__ == '__main__':
    main()
