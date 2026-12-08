"""Exercise deterministic generation, staged ownership, and Godot scene loading."""

import fcntl
from pathlib import Path
import shutil
import subprocess
from tempfile import TemporaryDirectory


MOTION = Path(__file__).resolve().parents[1]
WORK = MOTION / '.trn' / 'generation-test'


def run(*args, input=None, timeout=180):
    return subprocess.run(args, capture_output=True, input=input, timeout=timeout)


def copy_input(source, target, replace=()):
    contents = source.read_text()
    for old, new in replace:
        assert old in contents, old
        contents = contents.replace(old, new)
    target.parent.mkdir(parents=True, exist_ok=True)
    target.write_text(contents)
    return contents


def publish_authored_scene(stage):
    return run(MOTION / 'publish-file.sh', stage / 'motion.tscn', 'cat',
               WORK / 'game/motion.tscn', timeout=5)


def generate(project, stage):
    outputs = project / '.trn' / 'generated'
    # Retain the test workspace's Rust caches, not any generator outputs/state.
    for name in ('generated', 'generated-staging', 'consumer-state'):
        scratch = project / '.trn' / name
        if scratch.exists():
            shutil.rmtree(scratch)
    scene = stage / 'motion.tscn'
    scene.unlink(missing_ok=True)
    result = run(MOTION / 'publish-file.sh', scene, 'terrane', 'run', project)
    assert result.returncode == 0, result.stderr.decode()
    return scene.read_bytes(), (outputs / 'physics' / 'registration.trn').read_bytes()


def test_interrupted_publication(stage, old_scene):
    stage.mkdir(exist_ok=True)
    target = stage / 'motion.tscn'
    candidate = stage / '.motion-candidate'
    stamp = stage / '.motion-staged.sha256'
    pending = stage / '.motion-staged.sha256.pending'
    pending_scene = stage / '.motion-staged.sha256.pending.scene'
    source = WORK / 'game/motion.tscn'
    old_stamp = run('sha256sum', input=old_scene, timeout=5).stdout
    interrupted = b'; first replacement\n' + old_scene
    interrupted_stamp = run('sha256sum', input=interrupted, timeout=5).stdout

    for name, staged, committed in (
        ('before scene rename', old_scene, old_stamp),
        ('after scene rename', interrupted, old_stamp),
        ('initial publication', interrupted, None),
    ):
        target.unlink(missing_ok=True)
        if committed is not None:
            target.write_bytes(old_scene)
        candidate.write_bytes(interrupted)
        pending_scene.unlink(missing_ok=True)
        pending_scene.hardlink_to(candidate)
        pending.write_bytes(interrupted_stamp)
        if staged == interrupted:
            candidate.replace(target)
        if committed is None:
            stamp.unlink(missing_ok=True)
        else:
            stamp.write_bytes(committed)

        result = publish_authored_scene(stage)
        assert result.returncode == 0, (name, result.stderr.decode())
        assert target.read_bytes() == source.read_bytes(), name
        assert not pending.exists(), name
        assert not pending_scene.exists(), name
        candidate.unlink(missing_ok=True)

    # Repeating the same build after receipt commit should finish cleanup.
    pending_scene.hardlink_to(target)
    result = publish_authored_scene(stage)
    assert result.returncode == 0, result.stderr.decode()
    assert not pending_scene.exists()

    # Identical bytes on a different inode do not prove that an editor's scene
    # is the one installed by the interrupted publisher.
    target.write_bytes(interrupted)
    pending_scene.write_bytes(interrupted)
    pending.write_bytes(interrupted_stamp)
    result = publish_authored_scene(stage)
    assert result.returncode != 0 and b'refusing to overwrite' in result.stderr, result
    assert target.read_bytes() == interrupted

    # The inode alone does not authorize replacing an in-place edit, either.
    pending_scene.unlink()
    pending_scene.hardlink_to(target)
    edited = interrupted + b'; edited after interrupted publication\n'
    target.write_bytes(edited)
    result = publish_authored_scene(stage)
    assert result.returncode != 0 and b'refusing to overwrite' in result.stderr, result
    assert target.read_bytes() == edited

    # Matching an existing scene without a receipt must not claim it.
    stamp.unlink()
    pending.unlink()
    pending_scene.unlink()
    target.write_bytes(source.read_bytes())
    result = publish_authored_scene(stage)
    assert result.returncode == 0, result.stderr.decode()
    assert not stamp.exists()


def test_float_roundtrip():
    # This fixture uses only built-in nodes, so no extension has to be installed.
    fixture = MOTION / 'tests'
    project = WORK / 'roundtrip-generator'
    project.mkdir(exist_ok=True)
    (project / 'package.toml').write_text(
        'package = "motion-roundtrip"\n'
        'artifact = "executable"\n'
        'rust-toolchain = "pinned"\n\n'
        '[namespaces]\n'
        '"motion-roundtrip" = "src"\n\n'
        '[terrane-dependencies.streaky.godot-authoring]\n'
        'path = "../../../../../authoring"\n'
    )
    copy_input(fixture / 'roundtrip.trn', project / 'src/main.trn')
    result = run('terrane', 'run', project)
    assert result.returncode == 0, result.stderr.decode()

    game = WORK / 'roundtrip'
    game.mkdir(exist_ok=True)
    (game / 'project.godot').write_text('config_version=5\n')
    (game / 'roundtrip.tscn').write_bytes(result.stdout)
    shutil.copy2(fixture / 'roundtrip.gd', game / 'roundtrip.gd')
    result = run('godot', '--headless', '--path', game, '--script', 'res://roundtrip.gd', timeout=15)
    assert result.returncode == 0 and b'Scene floats round-tripped.' in result.stdout, result


def test_project_references(project):
    # Change only the Terrane description, not its scenes, settings writer,
    # descriptor writer, or staging script. Exercise paths with spaces.
    main = project / 'src/main.trn'
    original = main.read_text()
    main.write_text(original.replace('res://motion.tscn', 'res://scenes/first scene.tscn')
                    .replace('res://bin/libmotion.so', 'res://native/motion library.so'))
    for script in ('stage-project.sh', 'publish-file.sh'):
        shutil.copy2(MOTION / script, WORK / script)
    shutil.copy2(MOTION / 'game/arrival.tscn', WORK / 'game')
    try:
        binary = run('terrane', 'build', MOTION)
        assert binary.returncode == 0, binary.stderr.decode()
        with TemporaryDirectory(dir=WORK) as directory:
            stage = Path(directory)
            build = (WORK / 'stage-project.sh', stage, binary.stdout.decode().strip())
            result = run(*build)
            assert result.returncode == 0, result.stderr.decode()
            probe = MOTION / 'game/tests/motion.gd'
            result = run('godot', '--headless', '--fixed-fps', '30', '--path', stage,
                         '--script', probe, timeout=20)
            assert result.returncode == 0 and b'Second kept moving' in result.stdout, result

            for name in ('project.godot', 'motion.gdextension'):
                target = stage / name
                generated = target.read_bytes()
                edited = generated + b'\n; user change\n'
                target.write_bytes(edited)
                result = run(*build)
                assert result.returncode != 0 and b'refusing to overwrite' in result.stderr, result
                assert target.read_bytes() == edited
                target.write_bytes(generated)
    finally:
        main.write_text(original)


def test_generation():
    project = WORK / 'generator'
    copy_input(MOTION / 'generator/package.toml', project / 'package.toml', (
        ('../../../authoring', '../../../../../authoring'),
    ))
    for module in (MOTION / 'generator/src').glob('*.trn'):
        copy_input(module, project / 'src' / module.name)
    copy_input(MOTION / 'rules/package.toml', WORK / 'rules/package.toml', (
        ('../../..', '../../../../..'),
    ))
    for package in ('generator', 'rules'):
        shutil.copy2(MOTION / package / 'terrane-dependencies.lock', WORK / package / 'terrane-dependencies.lock')
    rule = WORK / 'rules/src/motion.trn'
    good_rule = copy_input(MOTION / 'rules/src/motion.trn', rule)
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

    result = publish_authored_scene(stage)
    assert result.returncode == 0, result.stderr.decode()
    assert (stage / 'motion.tscn').read_bytes() == source.read_bytes() == authored

    edited = authored + b'; edited after staging\n'
    (stage / 'motion.tscn').write_bytes(edited)
    result = publish_authored_scene(stage)
    assert result.returncode != 0 and b'refusing to overwrite' in result.stderr, result
    assert (stage / 'motion.tscn').read_bytes() == edited

    test_interrupted_publication(WORK / 'interrupted', scene)
    test_float_roundtrip()
    test_project_references(project)


if __name__ == '__main__':
    WORK.mkdir(parents=True, exist_ok=True)
    with (WORK / 'lock').open('w') as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        test_generation()
    print('Scene and registration reproduce byte for byte; incompatible callback rejected; staged ownership recovered; scene floats round-tripped.')
