"""Build a real Terrane consumer and load its assets in disposable Godot projects."""

from pathlib import Path
import shutil
import subprocess
import tempfile


EXAMPLE = Path(__file__).resolve().parent
GAME = EXAMPLE / 'game'


def run(*command, expected=None):
    result = subprocess.run(command, capture_output=True, text=True, timeout=30)
    if result.returncode or (expected is not None and expected not in result.stdout):
        raise RuntimeError(f'{command}:\n{result.stdout}{result.stderr}')
    return result.stdout.strip()


def stage(root, generator, mode):
    root.mkdir()
    shutil.copyfile(GAME / 'project.godot', root / 'project.godot')
    shutil.copytree(GAME / 'tests', root / 'tests')
    if mode == 'static':
        shutil.copyfile(GAME / 'shared.tres', root / 'shared.tres')
    run(generator, root, mode)
    return tuple((root / name).read_bytes() for name in ('menu.tscn', 'options.tscn', 'shared.tres'))


def main():
    generator = run('terrane', 'build', EXAMPLE)
    with tempfile.TemporaryDirectory(prefix='shared-theme-') as work:
        work = Path(work)
        generated = stage(work / 'generated', generator, 'generated')
        repeated = stage(work / 'repeated', generator, 'generated')
        static = stage(work / 'static', generator, 'static')
        assert generated == repeated, 'authored resource/scene output is not deterministic'
        assert generated[:2] == static[:2], 'changing the Theme source changed scene bytes'
        assert static[2] == (GAME / 'shared.tres').read_bytes(), 'the authored fixture was overwritten'
        collision = subprocess.run((generator, work / 'static', 'generated'),
                                   capture_output=True, text=True, timeout=5)
        assert collision.returncode and 'cannot create' in collision.stderr, collision
        assert (work / 'static' / 'shared.tres').read_bytes() == static[2], 'a generation conflict modified the static Theme'
        for mode in ('generated', 'static'):
            print(run('godot', '--headless', '--path', work / mode,
                      '--script', 'res://tests/shared_theme.gd', '--', mode,
                      expected='Shared Theme identity and values passed: ' + mode))


if __name__ == '__main__':
    main()
