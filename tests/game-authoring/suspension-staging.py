"""Exercise suspension stage publication without building or importing assets."""

import os
from pathlib import Path
import shutil
import subprocess
from tempfile import TemporaryDirectory


BUILD = Path(__file__).resolve().parents[2] / 'examples/suspension/build.sh'


def executable(path, script):
    path.write_text('#!/bin/bash\nset -euo pipefail\n' + script)
    path.chmod(0o755)


def files_in(directory):
    return {file.relative_to(directory): file.read_bytes()
            for file in directory.rglob('*') if file.is_file()}


def test_staging(work):
    checkout = work / 'examples/suspension checkout'
    checkout.mkdir(parents=True)
    shared = work / 'tools'
    shared.mkdir()
    shutil.copy2(BUILD.parents[2] / 'tools/stage-single-scene.sh', shared)
    shutil.copy2(BUILD, checkout / 'build.sh')
    parent = checkout / '.trn'
    stage = parent / 'game'
    tools = work / 'test tools'
    tools.mkdir()
    (tools / 'extension artifact').write_text('suspension library\n')
    executable(tools / 'terrane', '''
case "$2" in
    .) printf '%s/extension artifact\\n' "$TOOLS" ;;
    configure) printf '%s/generator\\n' "$TOOLS" ;;
    *) exit 20 ;;
esac
''')
    executable(tools / 'generator', 'printf "%s %s\\n" "$MODE" "$1"\n')
    executable(tools / 'godot', '''
printf 'import log: %s\\n' "$MODE"
case "$MODE" in
    import) exit 22 ;;
    logged) echo 'ERROR: failed import' ;;
esac
''')
    executable(tools / 'mv', '''
source=${@: -2:1}
destination=${@: -1}
if [[ $destination == "$PUBLISHED" ]]; then
    if [[ $source == */previous ]]; then
        if [[ $MODE == restore ]]; then exit 24; fi
    else
        case "$MODE" in
            publish|restore) exit 23 ;;
            occupied) ln -s -- missing "$destination"; exit 23 ;;
            interrupt-after) "$REAL_MV" "$@"; kill -TERM "$PPID"; exit ;;
        esac
    fi
elif [[ $source == "$PUBLISHED" && $MODE == interrupt-between ]]; then
    "$REAL_MV" "$@"
    kill -HUP "$PPID"
    exit
fi
exec "$REAL_MV" "$@"
''')
    env = dict(os.environ, PATH=f'{tools}:{os.environ["PATH"]}', TOOLS=str(tools),
               PUBLISHED=str(stage), REAL_MV=shutil.which('mv'))

    def run(mode):
        return subprocess.run([checkout / 'build.sh'], cwd=work, text=True, capture_output=True,
                              timeout=5, env=dict(env, MODE=mode))

    elsewhere = work / 'elsewhere'
    elsewhere.mkdir()
    for target in (elsewhere, work / 'missing'):
        parent.symlink_to(target, target_is_directory=True)
        result = run('symlinked-parent')
        assert (result.returncode, result.stdout) == (1, ''), result
        assert 'Refusing symlink suspension stage parent' in result.stderr, result
        assert 'import log' not in result.stderr, result
        parent.unlink()
    assert not any(elsewhere.iterdir())

    result = run('first')
    assert (result.returncode, result.stdout) == (0, f'{stage}\n'), result
    assert 'import log: first\n' in result.stderr, result
    (stage / 'playground.tscn').write_text('local edit\n')
    before = files_in(stage)

    helper = shared / 'stage-single-scene.sh'
    for asset in (str(tools / 'extension artifact'), '../outside', 'nested/../outside', 'nested/..'):
        rejected = subprocess.run(['bash', helper, 'suspension', 'playground', asset],
                                  cwd=checkout, env=dict(env, MODE='first'),
                                  text=True, capture_output=True, timeout=5)
        assert rejected.returncode and 'Expected a relative asset path' in rejected.stderr, rejected
        assert files_in(stage) == before

    for mode, code in [('import', 22), ('logged', 1), ('publish', 23), ('interrupt-between', 129)]:
        result = run(mode)
        assert (result.returncode, result.stdout) == (code, ''), result
        assert f'import log: {mode}\n' in result.stderr, result
        assert files_in(stage) == before, mode
        assert set(parent.iterdir()) == {stage}, mode

    for mode in ('restore', 'occupied'):
        result = run(mode)
        assert result.returncode != 0 and result.stdout == '', result
        [backup] = parent.glob('.publish.*/previous')
        assert f'Could not restore the previous suspension stage; it remains at {backup}\n' in result.stderr, result
        assert files_in(backup) == before, mode
        if mode == 'occupied':
            assert stage.is_symlink() and stage.readlink() == Path('missing')
            stage.unlink()
        else:
            assert not stage.exists()
        backup.rename(stage)
        shutil.rmtree(backup.parent)

    result = run('interrupt-after')
    assert (result.returncode, result.stdout) == (143, ''), result
    assert (stage / 'playground.tscn').read_text() == 'interrupt-after playground\n'
    assert set(parent.iterdir()) == {stage}


if __name__ == '__main__':
    with TemporaryDirectory(prefix='suspension-staging-') as work:
        test_staging(Path(work).resolve())
    print('Suspension staging rejected unsafe paths and preserved stages during failed or interrupted publication.')
