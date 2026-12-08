# Ship Signal Run on Linux

## Build and launch the bundle

Build on Linux x86-64 with Bash, GNU coreutils, `strip` from binutils, Python 3.11 or newer, rustup and the Terrane CLI with its pinned Rust toolchain, and a stock Godot 4.7.2 executable. Use the ordinary `godot` on `PATH`, or set `GODOT` to the path of the executable to redistribute. No export templates, editor import, or Godot source build are required. A clean Terrane build may still need to populate its Rust toolchain and dependency caches.

The packaging build remaps checkout paths in the native library. If you need custom Rust build flags for this bundle, pass them via `RUSTFLAGS` or `CARGO_ENCODED_RUSTFLAGS`. The script appends the path remap to those environment flags; Cargo configuration flags are not merged into them.

From the `terrane-godot` repository root:

```sh
source_tree=$(pwd -P)
work=$(mktemp -d)
bundle=$(examples/round/package-linux.sh "$work/Signal Run")
```

The output must be a new directory under an existing parent. The script prints its absolute path. Distribute the entire directory, preserving executable permissions. It contains the launcher `signal-run`, the actual engine executable under `runtime/`, the runtime project and native extension under `game/`, and notices under `licenses/`. This is a stock engine running a loose project, **not an export template or a PCK export**.

```sh
mv -- "$bundle" "$work/Relocated Signal Run"
bundle="$work/Relocated Signal Run"
cd "$work"
"$bundle/signal-run"
```

The launcher resolves the project relative to itself, regardless of the working directory. Use Space to start, arrow keys or WASD to move, Escape to pause, and Space to transmit once the signal is collected. Close the window to quit.

The destination needs an x86-64 Linux host with the shared libraries required by the chosen Godot build and the native extension. The Arch Linux Godot build, for example, links distro libraries for fonts, image and audio codecs, OpenXR and Embree. These host libraries are not bundled; use `ldd` on `runtime/godot` and `game/bin/libround.so` on the destination to check that none are missing. Interactive play needs a display with a working OpenGL compatibility driver and, for audible playback, an audio backend. Terrane, Rust, an installed Godot command, and the source checkout are not required to launch the bundle.

Packaging generates the project settings, extension descriptor, scenes, and text resources from the same Terrane source as the development build. It includes the shader, texture and audio inputs, not a developer's staged project. The only file under `game/.godot/` is the extension discovery list, so stock Godot can register the extension before loading the first scene. No editor cache, source build artifacts, or test drivers are shipped. The Godot attribution and third-party notices come from the bundled binary. Native notices and dependency source links come from the pinned Rust toolchain and the generated release crate's locked Cargo resolution.

The Rust standard-library copyright report and its license texts are under `licenses/Rust-standard-library.html` and `licenses/licenses/`. They come from the exact Rust pin written into the generated release crate, even if your shell selects another toolchain.

## Verify after relocation

Headless startup uses the normal project main scene. The full Terrane playtest uses the same engine and project from the bundle, but builds and loads its test-only driver separately:

```sh
"$bundle/signal-run" --headless --quit-after 12
GODOT="$bundle/runtime/godot" "$source_tree/examples/round/playtest/test.sh" "$bundle/game"
```

For rendered captures, run the same playtest on a rendering display with `--capture`:

```sh
mkdir -p "$work/screenshots"
GODOT="$bundle/runtime/godot" "$source_tree/examples/round/playtest/test.sh" \
  "$bundle/game" --capture "$work/screenshots"
```

Run the focused proof scripts directly from the checkout, not by adding them to the bundle. Use a real-time mixer for the audio test, and use a rendering display for the optional shader pixel comparisons:

```sh
tests="$source_tree/examples/round/game/tests"
timeout 60 "$bundle/signal-run" --headless --fixed-fps 60 --script "$tests/feedback.gd"
timeout 60 "$bundle/signal-run" --headless --audio-driver Dummy --script "$tests/audio.gd"
timeout 60 "$bundle/signal-run" --audio-driver Dummy --fixed-fps 60 --script "$tests/feedback.gd" \
  -- --capture "$work/screenshots"
```
