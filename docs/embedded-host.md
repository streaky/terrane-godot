# Hosting Godot from a Terrane executable

Use this path when the program that starts Godot should also choose the project, respond to the live scene, and regain control on shutdown. There is one process and one windowed or headless engine instance. Godot does not run as a child process, and the example does not use a socket, a Godot script, or a second executable to forward events.

## Build and run the motion host

Run from the `terrane-godot` repository root on Linux x86-64:

```sh
engine=$(tools/build-libgodot.sh)
app=$(examples/motion/host/build.sh)
project=examples/motion/host/.trn/game
"$app" "$engine" "$project" --headless
```

Install the usual Linux native build tools first: Clang/Clang++, LLD, Python 3, pkg-config, `curl`, and the development headers for the X11/OpenGL build. The recipe fetches checksum-pinned Godot source and SCons into its local cache. Set `GODOT_BUILD_JOBS` to limit build parallelism. This runtime profile targets headless and X11/OpenGL 2D games; it is not a full editor, Vulkan renderer, or 3D physics build.

The build uses the host's native tools and `PKG_CONFIG_PATH`, but ignores ambient SCons flags, cache and version overrides, and site configuration. If you added a `custom.py` to the cached Godot source tree, move it out before building.

The first command builds the pinned upstream Godot 4.7.2 **shared library** under `.trn/engine`. It is a source build, not the stock `godot` executable or the small GDExtension that stock Godot loads. The second command builds the Terrane executable and stages the motion project's scenes **without** a GDExtension descriptor: this time the executable itself registers the node class. Both commands print their artifact path on standard output.

The example reports `active: res://motion.tscn`, requests `res://arrival.tscn`, and reports that scene only once it is active. In headless mode it requests a clean quit at that point. Without `--headless`, it leaves the arrival scene open; close the game window to see `engine returned to Terrane`. To exercise the headless path and its error cases, run `python examples/motion/host/test.py "$app" "$engine"`.

## Who owns what?

The [host's `main`](../examples/motion/host/src/main.trn) calls `run-embedded` synchronously from the application's main thread. The package owns loading the engine, pumping its event loop on that thread, dispatching the callbacks, and shutting the instance down. Godot owns physics timing and rendering. The host receives scene paths, not engine objects to move to a worker thread. There is no public frame-stepping API.

The setup callback registers the game's physics behaviors. The scene callback decides what happens next: keep running, change to a supplied scene, or quit. Returning a change request is not evidence that it succeeded; wait for the replacement scene callback. A startup or scene-change failure is reported to the caller as `embedded-error`.

The host starts the loose project from the supplied directory, including names with spaces or literal `%20`, and restores the caller's working directory on return, even if it was renamed while Godot ran. The working directory is process-wide while Godot runs; other host threads should not change it or rely on relative paths. If restoration fails, `embedded-error` reports that failure along with any startup or runtime error.

Packs are unsupported in this mode. If a `.pck` matches the executable's name or stem beside the executable or in the project directory, move it aside. The host also rejects executables with an embedded pack. If permission to read the executable is denied, both the host and Godot skip the embedded-pack probe; the sidecar checks still apply.

Treat the engine path and game project as trusted native program inputs. Use a fresh process for each game session rather than assuming engine teardown permits reinitialization. Stock Godot remains a separate supported entry point; see [physics behaviors](physics-behaviors.md) for that workflow.

The upstream [Linux build targets](https://github.com/godotengine/godot/blob/4.7.2-stable/platform/linuxbsd/SCsub) and [instance entry points](https://github.com/godotengine/godot/blob/4.7.2-stable/platform/linuxbsd/libgodot_linuxbsd.cpp) explain why installing the standalone executable does not by itself provide an embeddable engine.
