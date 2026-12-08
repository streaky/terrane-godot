"""Compare generated game assets with independent, test-only editor files."""
from pathlib import Path
import json
import os
import shutil
import subprocess
import sys
import tempfile

HERE = Path(__file__).resolve().parent
EXAMPLES = HERE.parents[1] / 'examples'
SUFFIXES = {'.tscn', '.tres', '.godot', '.gdextension'}


def snapshot(project, output, assets):
    result = subprocess.run([os.environ.get('GODOT', 'godot'), '--headless', '--path', project,
                             '--script', HERE / 'snapshot.gd', '--', output, *assets],
                            text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=30)
    if result.returncode or 'ERROR:' in result.stdout or not output.is_file():
        raise RuntimeError(result.stdout)
    return json.loads(output.read_text())


def game_artifacts(directory):
    for root, dirs, names in os.walk(directory):
        dirs[:] = [d for d in dirs if d not in {'.trn', '.godot'}]
        for name in names:
            if Path(name).suffix in SUFFIXES:
                yield (Path(root) / name).relative_to(directory).as_posix()


def main(game, stage):
    static = next(game_artifacts(EXAMPLES), None)
    assert static is None, f'static game artifact in the examples: {static}'
    references = HERE / game
    assets = sorted(game_artifacts(references))
    assert assets, f'no references for {game}'
    staged = set(game_artifacts(stage))
    if staged != set(assets):
        raise AssertionError(f'{game}: no reference for {sorted(staged.difference(assets))}; '
                             f'not staged: {sorted(set(assets) - staged)}')
    with tempfile.TemporaryDirectory() as tmp:
        work = Path(tmp)
        actual = snapshot(stage, work / 'actual.json', assets)
        # Keep the same runtime, importer products and non-generated media.
        # Only the texts being compared differ between the two projects.
        reference = work / 'reference'
        shutil.copytree(stage, reference)
        shutil.copytree(references, reference, dirs_exist_ok=True)
        expected = snapshot(reference, work / 'expected.json', assets)
        for path in assets:
            if actual[path] != expected[path]:
                from difflib import unified_diff
                def lines(data):
                    return json.dumps(data[path], indent=2, sort_keys=True).splitlines(True)
                raise AssertionError(path + '\n' + ''.join(unified_diff(lines(expected), lines(actual), 'reference', 'generated')))
    print(f'{game}: {len(assets)} generated files match loaded reference data.')


if __name__ == '__main__':
    main(sys.argv[1], Path(sys.argv[2]).resolve(strict=True))
