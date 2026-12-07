"""Exercise scene and registration generation without launching Godot."""

import fcntl
from pathlib import Path
import shutil
import subprocess


MOTION = Path(__file__).resolve().parents[1]
WORK = MOTION / '.trn' / 'generation-test'


def run(*args):
    return subprocess.run(args, capture_output=True, timeout=180)


def copy_input(source, target, replace=()):
    contents = source.read_text()
    for old, new in replace:
        assert old in contents, old
        contents = contents.replace(old, new)
    target.parent.mkdir(parents=True, exist_ok=True)
    target.write_text(contents)
    return contents


def generate(project, stage):
    outputs = project / '.trn' / 'generated'
    # Retain the test workspace's Rust caches, not any generator outputs/state.
    for name in ('generated', 'generated-staging', 'consumer-state'):
        scratch = project / '.trn' / name
        if scratch.exists():
            shutil.rmtree(scratch)
    scene = stage / 'motion.tscn'
    scene.unlink(missing_ok=True)
    result = run(WORK / 'stage-scene.sh', stage)
    assert result.returncode == 0, result.stderr.decode()
    return scene.read_bytes(), (outputs / 'physics' / 'registration.trn').read_bytes()

def test_generation():
    project = WORK / 'generator'
    copy_input(MOTION / 'generator/package.toml', project / 'package.toml', (
        ('../../../authoring', '../../../../../authoring'),
    ))
    copy_input(MOTION / 'generator/src/main.trn', project / 'src/main.trn')
    copy_input(MOTION / 'rules/package.toml', WORK / 'rules/package.toml', (
        ('../../..', '../../../../..'),
    ))
    rule = WORK / 'rules/src/motion.trn'
    good_rule = copy_input(MOTION / 'rules/src/motion.trn', rule)
    shutil.copy2(MOTION / 'stage-scene.sh', WORK / 'stage-scene.sh')
    source = WORK / 'game/motion.tscn'
    source.parent.mkdir(exist_ok=True)
    authored = (MOTION / 'game/motion.tscn').read_bytes() + b'\n; editor-owned change\n'
    source.write_bytes(authored)
    stage = WORK / 'stage'
    stage.mkdir(exist_ok=True)

    scene, registration = generate(project, stage)
    scene_again, registration_again = generate(project, stage)
    assert scene == scene_again, 'two clean generations produced different scenes'
    assert registration == registration_again, 'two clean generations produced different registration'
    assert scene.count(b'behavior = &"slide-right"') == 2, scene
    assert scene != authored and source.read_bytes() == authored

    # This function is valid by itself but cannot be a physics tick callback.
    rule.write_text(
        'namespace example/motion-rules\n\n'
        'from /streaky/godot import physics-position-2d\n\n'
        'public function slide-right physics-position-2d; position physics-position-2d, delta string\n'
        '    return position\n'
    )
    try:
        result = run('terrane', 'check', project)
        diagnostic = result.stderr.decode()
        assert result.returncode != 0, 'an incompatible callback was accepted'
        assert 'registration.trn:' in diagnostic and 'float64' in diagnostic and 'string' in diagnostic, diagnostic
    finally:
        rule.write_text(good_rule)

    result = run(WORK / 'stage-scene.sh', stage, '--authored')
    assert result.returncode == 0, result.stderr.decode()
    assert (stage / 'motion.tscn').read_bytes() == source.read_bytes() == authored

    edited = authored + b'; edited after staging\n'
    (stage / 'motion.tscn').write_bytes(edited)
    result = run(WORK / 'stage-scene.sh', stage, '--authored')
    assert result.returncode != 0 and b'refusing to overwrite' in result.stderr, result
    assert (stage / 'motion.tscn').read_bytes() == edited


if __name__ == '__main__':
    WORK.mkdir(parents=True, exist_ok=True)
    with (WORK / 'lock').open('w') as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        test_generation()
    print('Scene and registration reproduce byte for byte; incompatible callback rejected; authored scene preserved.')
