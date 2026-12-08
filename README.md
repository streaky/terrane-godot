![Title screen concept: New Game and Quit against a mountain skyline.](docs/assets/main-menu.svg)

`streaky/godot` is for developers who want to write their games in [Terrane](https://github.com/streaky/terrane) and use [Godot](https://godotengine.org/) as the engine. The goal is to let your Terrane program start Godot, load the world, and decide what happens in it. Integration goes both ways: a Godot scene should also be able to call Terrane code when a physics tick arrives, a player presses a button, or a node emits a signal.

> **Early implementation · Linux x86-64.** Use stock Godot to run a Terrane behavior as an extension, or run the engine inside a Terrane executable using a matching Godot shared library. The broader API below is still a design goal.

## Run the headless checks

From this checkout, run `tools/test-all.sh`. It runs the Terrane rule tests and the headless engine contracts, including the editor save/reopen test. Have stock Godot on `PATH` and the [pinned embedded runtime](docs/embedded-host.md) built first (`tools/build-libgodot.sh`); use `GODOT_LIBRARY` to select its location. The runner reports the display-only checks separately. `terrane test .` alone does not run these example consumers.

## Play a round

The [playable example](examples/round/) uses stock Godot and a Terrane game extension. From the package root:

```sh
project=$(examples/round/build.sh)
godot --path "$project"
```

Press **Space** to start. Use **WASD** or the **arrow keys** to collect the signal and reach the transmitter. **Esc** pauses the room, and **Space** resumes from the focused button. At the transmitter, a fresh press of **Space** delivers the signal and takes the score into the result scene.

To play through the same scenes without opening a window, run `examples/round/playtest/test.sh "$project"`. The playtest is a separate Terrane consumer, not code linked into the game.

Watch the [recorded playthrough](examples/round/videos/signal-run.mp4), or run `examples/round/record.sh` to regenerate it from the same test with game audio. Recording opens a rendered Godot window and requires FFmpeg (including `ffprobe`); the ordinary headless test writes no video.

At pickup, watch the two relay lights: one flashes and returns to its original color while its neighbor stays unchanged. The scanner interrupts its sweep to confirm receipt, and a positional chime plays over the room music. The example owns these cues; the library provides [material controls](docs/materials.md), [animation playback](docs/animation.md), and [audio playback and routing](docs/audio.md).

For the focused checks, run `timeout 60 godot --headless --path "$project" --fixed-fps 60 --script res://tests/feedback.gd` and `timeout 60 godot --headless --path "$project" --script res://tests/audio.gd`. The audio test inspects actual mix samples on separate buses; run it without `--fixed-fps` so the audio mixer and simulation advance together.

## Ship Signal Run on Linux

See [build and launch a relocatable bundle](docs/shipping.md) for the player distribution and host requirements. The [coverage audit](docs/coverage.md) distinguishes operations the examples exercise from the low-level APIs and native boundaries still to tackle.

## Visit the 3D survey station

The [station](examples/station/) is a separate stock-Godot consumer. Watch the imported service drone ride a moving mount and the dock monitor show a live second view. On the deck, the navigator can reach its first target, but must stop at the edge when the next target is on a disconnected island.

```sh
station=$(examples/station/build.sh)
godot --path "$station"
```

The build imports the model into the staged project; the source asset directory needs no editor cache. See [spatial handles and reparenting](docs/spatial.md), [viewport textures](docs/viewport.md), and [navigation paths](docs/navigation.md) for the library operations behind the scene.

Run `godot --headless --path "$station" --fixed-fps 60 --script res://tests/model.gd` for the transform checks, or substitute `navigation.gd` for the route checks. `godot --path "$station" --fixed-fps 60 --script res://tests/monitor.gd` needs a real rendering display: it blanks the second camera and compares pixels on the monitor and on its unchanged bezel.

## Wire a Terrane behavior in the Godot editor

The [panel](examples/panel/) uses one Terrane callback for two independently configured nodes. Set a node's value in the Inspector, connect a button's `pressed` signal to its `activate` method, and connect `activated` to a label's `set_text`. The scene stores the values and connections; the game supplies the callback, without a Rust class per behavior.

See [editor behaviors](docs/editor-behaviors.md) for the authoring workflow. Run `examples/panel/tests/editor-roundtrip.sh` to exercise a save, a fresh editor reopen, and playback in a disposable project.

## Run the motion example

With `terrane` and Godot 4.7 (`godot`) on `PATH`, run these commands from the `terrane-godot` repository root:

```sh
project=$(examples/motion/build.sh)
godot --headless --path "$project" --fixed-fps 30 --script res://tests/motion.gd
```

The first command builds the consumer and stages the extension and scene under `examples/motion/.trn/game`. The second checks two moving nodes, removes one, and checks that the other continues moving. It also checks physics priority and tree order against sibling nodes in main-thread groups. Neither command needs a display. To see the two markers move, run `godot --path "$project"` on a display.

[Writing a physics behavior](docs/physics-behaviors.md) explains registration, scene binding, and what the callback receives.

## Start the engine from Terrane

The [embedded motion example](docs/embedded-host.md) opens the same game from a Terrane `main`, selects a new scene in response to the active scene, and returns to the caller when the game closes. This path needs **libgodot**, not the `godot` command. The package provides a local build recipe; it does not replace the system installation.

## Build a room from scene instances

The [room example](examples/room/src/main.trn) instantiates two collectibles from one saved scene and attaches a new child from Terrane. It collects one item, carries the other into the next room, and leaves the old room's score listener behind. To run its headless check:

```sh
engine=$(tools/build-libgodot.sh)
app=$(examples/room/build.sh)
python examples/room/test.py "$app" "$engine"
```

See [scene instances](docs/scene-instances.md) for node identity and lifetimes, and [scene signals](docs/scene-signals.md) for payloads and disconnection. For build-time authoring, Terrane can [describe the project, its extension and scenes](docs/scene-authoring.md), or [share a generated Theme resource between scenes](docs/resource-authoring.md). Each can be used alongside editor-authored files.

## Working with Godot from Terrane

The library aims to cover much of what [godot-rust](https://godot-rust.github.io/) can do, without making game authors write Rust or organize their code around Rust APIs. This includes working with scenes and individual nodes, handling input and signals, placing imported models, setting shader parameters on materials, and playing animations.

Convenience and direct control should work together. For example, you might load a character scene with a single helper, then use the nodes in that same scene to start a walk animation or change a material when the character takes damage. The library provides access to the engine; your game decides what a hit means and how the character reacts.

[Library design: what belongs in `streaky/godot`, and what belongs in a game](docs/library-boundary.md)

## License

[MIT](LICENSE)
