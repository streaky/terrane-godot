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


def main(game, stage):
    for root, dirs, names in os.walk(EXAMPLES):
        dirs[:] = [d for d in dirs if d not in {'.trn', '.godot'}]
        for name in names:
            if Path(name).suffix in SUFFIXES:
                raise AssertionError(f'static game artifact in the examples: {Path(root) / name}')
    references = HERE / game
    assets = sorted(str(p.relative_to(references)) for p in references.rglob('*') if p.is_file())
    assert assets, f'no references for {game}'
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
