"""Run the built Terrane host against a real engine without a display."""

import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile


def expect_clean_transition(result):
    assert result.returncode == 0, result
    events = [line for line in result.stdout.splitlines()
              if line.startswith(('active:', 'engine returned'))]
    assert events == ['active: res://motion.tscn', 'active: res://arrival.tscn',
                      'engine returned to Terrane'], events
    assert 'ERROR:' not in result.stderr, result.stderr


def check_permissions_and_cwd(app, engine, project, env):
    source = Path(__file__).resolve().parent / 'tests/working-directory'
    fixture = Path(subprocess.run(['terrane', 'build', source], text=True,
                                  stdout=subprocess.PIPE, check=True, timeout=120).stdout.strip())
    # Permission assertions must run without root's DAC override. Stage local
    # copies so the unprivileged child need not traverse a developer's checkout.
    identity = (65534, 65534)
    credentials = dict(user=identity[0], group=identity[1], extra_groups=[]) if os.geteuid() == 0 else {}
    with tempfile.TemporaryDirectory() as directory:
        root = Path(directory).resolve()
        host = root / 'execute-only.bin'
        shutil.copyfile(app, host)
        with host.open('ab') as executable:
            executable.write(b'GDPC')
        host.chmod(0o755)
        moved_project = shutil.copytree(project, root / 'motion')
        probe_project = root / 'probe'
        probe_project.mkdir()
        (probe_project / 'project.godot').write_text(
            'config_version=5\n[application]\nrun/main_scene="res://probe.tscn"\n')
        (probe_project / 'probe.tscn').write_text(
            '[gd_scene format=3]\n[node name="Probe" type="Node"]\n')
        (probe_project / '.godot').mkdir()
        script_cache = '.godot/global_script_class_cache.cfg'
        shutil.copyfile(project / script_cache, probe_project / script_cache)
        probe = root / 'cwd-probe'
        shutil.copyfile(fixture, probe)
        probe.chmod(0o755)
        if credentials:
            engine = Path(shutil.copyfile(engine, root / 'libgodot.so'))
            for path in [root, *root.rglob('*')]:
                os.chown(path, *identity)
        isolated_env = {**env, 'LC_ALL': 'C', 'HOME': str(root),
                        'XDG_DATA_HOME': str(root / 'data')}

        def run(command, *, cwd=root):
            return subprocess.run(command, cwd=cwd, env=isolated_env, **credentials,
                                  text=True, capture_output=True, timeout=30)

        command = [host, engine, moved_project, '--headless']
        packed = run(command)
        assert packed.returncode != 0 and 'contains a Godot pack' in packed.stderr, packed
        host.chmod(0o111)
        assert run(['test', '!', '-r', host]).returncode == 0, 'host must not be readable by child'
        expect_clean_transition(run(command))
        (moved_project / 'execute-only.pck').touch()
        sidecar = run(command)
        assert sidecar.returncode != 0 and 'execute-only.pck' in sidecar.stderr, sidecar
        assert 'auto-discovery' in sidecar.stderr and 'active:' not in sidecar.stdout, sidecar

        for mode in ('quit', 'engine-error', 'restore-error', 'both-errors', 'unlinked-executable'):
            original = root / f'{mode}-original'
            moved = root / f'{mode}-moved'
            original.mkdir(mode=0o100)  # Saving a directory descriptor must not require read access.
            if credentials:
                os.chown(original, *identity)
            try:
                outcome = run([probe, engine, probe_project, mode, moved], cwd=original)
                assert (outcome.returncode == 0) == (mode == 'quit'), outcome
                if mode == 'unlinked-executable':
                    assert 'could not check' in outcome.stderr and 'for an embedded Godot pack' in outcome.stderr, outcome
                    assert 'No such file or directory' in outcome.stderr, outcome
                    assert outcome.stdout.splitlines() == [f'cwd: {original}'], outcome
                    continue
                scene_failed = mode in ('engine-error', 'both-errors')
                restore_failed = mode in ('restore-error', 'both-errors')
                assert ("Godot could not change scene to 'res://nonexistent.tscn'" in outcome.stderr) == scene_failed, outcome
                assert ('could not restore working directory: Permission denied' in outcome.stderr) == restore_failed, outcome
                expected_cwd = probe_project if restore_failed else moved
                assert outcome.stdout.splitlines()[-2:] == ['active: res://probe.tscn',
                                                           f'cwd: {expected_cwd}'], outcome
            finally:
                # Permit tempfile to clean up even if an assertion fails.
                (moved if moved.exists() else original).chmod(0o700)


def main():
    app, engine = (Path(arg).resolve(strict=True) for arg in sys.argv[1:])
    project = Path(os.environ.get('MOTION_HOST_STAGE', Path(__file__).resolve().parent / '.trn/game'))
    env = os.environ.copy()
    for key in ('DISPLAY', 'WAYLAND_DISPLAY'):
        env.pop(key, None)

    def run(path, executable=app):
        return subprocess.run([executable, engine, path, '--headless'], env=env,
                              text=True, capture_output=True, timeout=30)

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
    check_permissions_and_cwd(app, engine, project, env)
    print('Embedded host: execute-only startup, pack rejection and I/O errors, and cwd restoration on success and failure passed.')


if __name__ == '__main__':
    main()
