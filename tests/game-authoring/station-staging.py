"""Exercise Station's directory publication without compiling or importing assets."""

import os
from pathlib import Path
import shutil
import subprocess
from tempfile import TemporaryDirectory


BUILD = Path(__file__).resolve().parents[2] / 'examples/station/build.sh'


def executable(path, script):
    path.write_text('#!/bin/bash\nset -euo pipefail\n' + script)
    path.chmod(0o755)


def test_staging(work):
    station = work / 'Station checkout'
    for directory in ('game/models', 'game/tests', 'configure'):
        (station / directory).mkdir(parents=True)
    (station / 'game/models/source model').write_text('model\n')
    (station / 'game/tests/source test').write_text('test\n')
    shutil.copy2(BUILD, station / 'build.sh')
    tools = work / 'test tools'
    tools.mkdir()
    (tools / 'extension artifact').write_text('station library\n')
    executable(tools / 'terrane', '''
case "$*" in
    'build .') printf '%s\\n' "$TOOLS/extension artifact";;
    'build configure') printf '%s\\n' "$TOOLS/station generator";;
    *) exit 99;;
esac
''')
    executable(tools / 'station generator', '''
if [[ $MODE == generator && $1 == station ]]; then
    printf 'partially generated scene\\n'
    exit 21
fi
printf '%s %s\\n' "$MODE" "$1"
''')
    executable(tools / 'godot', '''
[[ $# == 4 && $1 == --headless && $2 == --path && $4 == --import ]]
[[ $3 != "$PUBLISHED" ]]
for asset in project.godot station.gdextension station.tscn navigation.tscn monitor.tscn \\
    'models/source model' 'tests/source test' bin/libstation.so .godot/extension_list.cfg; do
    [[ -s "$3/$asset" ]]
done
if [[ -e "$PUBLISHED/local edits" ]]; then
    [[ $(<"$PUBLISHED/station.tscn") == 'locally edited scene' ]]
fi
printf '%s imported\\n' "$MODE" > "$3/.godot/imported"
case $MODE in
    import) exit 22;;
    logged) printf 'ERROR: failing import with a zero exit status\\n' >&2;;
esac
''')
    real_mv = shutil.which('mv')
    executable(tools / 'mv', '''
if [[ $MODE == publish && ${*: -2:1} == */game && ${*: -1} == "$PUBLISHED" ]]; then
    exit 23
fi
exec "$REAL_MV" "$@"
''')

    parent = work / 'parent with spaces'
    stage = parent / 'Station stage'
    parent.mkdir()
    stage.mkdir()
    env = dict(os.environ, PATH=f'{tools}:{os.environ["PATH"]}', TOOLS=str(tools),
               PUBLISHED=str(stage), REAL_MV=real_mv)

    def run(mode, target=stage):
        return subprocess.run([station / 'build.sh'], cwd=work, text=True, capture_output=True,
                              timeout=5, env=dict(env, MODE=mode, STATION_STAGE=str(target)))

    # A relative override remains relative to the example, not the calling directory.
    result = run('first', '../parent with spaces/Station stage')
    assert (result.returncode, result.stdout) == (0, f'{stage}\n'), result
    assert (stage / '.godot/imported').read_text() == 'first imported\n'
    (stage / 'station.tscn').write_text('locally edited scene\n')
    (stage / 'local edits').write_text('keep until successful replacement\n')
    before = {file.relative_to(stage): file.read_bytes()
              for file in stage.rglob('*') if file.is_file()}

    for mode, code in [('generator', 21), ('import', 22), ('logged', 1), ('publish', 23)]:
        result = run(mode)
        assert (result.returncode, result.stdout) == (code, ''), result
        assert {file.relative_to(stage): file.read_bytes()
                for file in stage.rglob('*') if file.is_file()} == before, mode
        assert set(parent.iterdir()) == {stage}, mode

    result = run('second')
    assert (result.returncode, result.stdout) == (0, f'{stage}\n'), result
    assert (stage / 'station.tscn').read_text() == 'second station\n'
    assert (stage / '.godot/imported').read_text() == 'second imported\n'
    assert not (stage / 'local edits').exists()
    assert set(parent.iterdir()) == {stage}

    unrecognized = work / 'unrecognized'
    unrecognized.mkdir()
    (unrecognized / '.local-only').write_text('not a stage')
    alias = work / 'stage alias'
    alias.symlink_to(stage, target_is_directory=True)
    for target, diagnostic in [('/', 'source tree'), (work, 'source tree'),
                               (station / 'game/extra', 'source tree'),
                               (f'{alias}/', 'symlink'),
                               (unrecognized / '.local-only', 'not a directory'),
                               (unrecognized, 'unrecognized Station stage')]:
        result = run('unsafe', target)
        assert (result.returncode, result.stdout) == (1, ''), result
        assert diagnostic in result.stderr, result
    assert (unrecognized / '.local-only').read_text() == 'not a stage'
    assert (stage / 'station.tscn').read_text() == 'second station\n'

    # Default stages produced before transactional publication are disposable too.
    legacy = station / '.trn/game'
    shutil.copytree(stage, legacy, ignore=shutil.ignore_patterns('.station-stage'))
    result = run('legacy', '')
    assert (result.returncode, result.stdout) == (0, f'{legacy}\n'), result
    assert (legacy / '.godot/imported').read_text() == 'legacy imported\n'


if __name__ == '__main__':
    with TemporaryDirectory(prefix='station-staging-') as work:
        test_staging(Path(work).resolve())
    print('Station staging preserved failed builds and replaced the imported project on success.')
