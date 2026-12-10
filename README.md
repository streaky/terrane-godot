![Title screen concept: New Game and Quit against a mountain skyline.](docs/assets/main-menu.svg)

`streaky/godot` is for developers who want to write their games in [Terrane](https://github.com/streaky/terrane) and use [Godot](https://godotengine.org/) as the engine. The goal is to let your Terrane program start Godot, load the world, and decide what happens in it. Integration goes both ways: a Godot scene should also be able to call Terrane code when a physics tick arrives, a player presses a button, or a node emits a signal.

> **Early implementation · Linux x86-64.** Use stock Godot to run a Terrane behavior as an extension, or run the engine inside a Terrane executable using a matching Godot shared library. The broader API below is still a design goal.

## Playable examples

Start with [Signal Run](#play-signal-run-in-2d) for a 2D pickup-and-delivery round, [Survey Station](#dispatch-a-survey-in-3d) for navigation, the [Suspension Playground](#drop-a-four-point-suspension-rig) for rigid-body physics, the [Observatory](#watch-a-day-at-the-observatory) for daylight, [Courier Handoff](#pass-a-lantern-between-couriers) for animated characters, or [Light Relay](#play-a-light-relay-duel) for a networked first-person duel. The [coverage guide](docs/coverage.md) maps their capabilities.

The [Terrain Workbench](#sculpt-and-drive-a-persistent-track) combines live terrain editing with suspension physics and per-player saves.

The examples build every `.tscn`, `.tres`, `project.godot`, and `.gdextension` they use from [Terrane source](docs/scene-authoring.md). The stages are disposable: edit the generators, not the generated files. Static versions live in regression fixtures, not in the example projects. This is an example policy, not a requirement for games using the library.

## Play Signal Run in 2D

Launch [Signal Run](examples/round/) with stock Godot and its Terrane extension. From the package root:

```sh
project=$(examples/round/build.sh)
godot --path "$project"
```

Or launch the same game from Terrane, without a game extension in the project:

```sh
app=$(examples/round/host/build.sh)
"$app" .trn/engine/libgodot.so examples/round/host/.trn/game
```

The host replaces its disposable `examples/round/host/.trn/game` by default. Set `SIGNAL_RUN_HOST_STAGE` to an absolute path to stage elsewhere, and pass that same path to `"$app"` instead. A custom destination must be absent or empty; the host will not replace an existing project there.

This path requires the [pinned embedded runtime](docs/embedded-host.md). The stock build and embedded executable share the game's registration and rules.

Press **Space** to start. Use **WASD** or the **arrow keys** to collect the signal and reach the transmitter. **Esc** pauses the room, and **Space** resumes from the focused button. At the transmitter, a fresh press of **Space** delivers the signal and takes the score into the result scene.

To play through the same scenes without opening a window, run `examples/round/playtest/test.sh "$project"`. The playtest is a separate Terrane consumer, not code linked into the game.

Watch the [recorded playthrough](examples/round/videos/signal-run.mp4), or run `examples/round/record.sh` to regenerate it from the same test with game audio. Recording opens a rendered Godot window and requires FFmpeg (including `ffprobe`); the ordinary headless test writes no video.

At pickup, watch the two relay lights: one flashes and returns to its original color while its neighbor stays unchanged. The scanner interrupts its sweep to confirm receipt, and a positional chime plays over the room music. The example owns these cues; the library provides [material controls](docs/materials.md), [animation playback](docs/animation.md), and [audio playback and routing](docs/audio.md).

For the focused checks, run `timeout 60 godot --headless --path "$project" --fixed-fps 60 --script res://tests/feedback.gd` and `timeout 60 godot --headless --path "$project" --script res://tests/audio.gd`. The audio test inspects actual mix samples on separate buses; run it without `--fixed-fps` so the audio mixer and simulation advance together.

## Ship Signal Run on Linux

See [build and launch a relocatable bundle](docs/shipping.md) for the player distribution and host requirements. The [coverage audit](docs/coverage.md) distinguishes operations the examples exercise from the low-level APIs and native boundaries still to tackle.

## Dispatch a survey in 3D

In [Survey Station](examples/station/), choose a cargo destination on the dispatch console. **Space** selects the focused green waypoint; **Right**, then **Space**, selects the red island instead. Watch the dock camera during loading. The rover can deliver to the waypoint, but on the island route it must stop at the gap without claiming delivery. **Space** on Replay opens a fresh dispatch.

```sh
station=$(examples/station/build.sh)
godot --path "$station"
```

The build generates the station, navigation and monitor scenes, project settings and extension descriptor, then imports the model into the staged project. The source assets need no editor cache. See [model handoffs](docs/spatial.md), [viewport textures](docs/viewport.md), and [navigation paths](docs/navigation.md) for the operations behind the game.

Station builds and imports in a temporary sibling directory. If generation or import fails, the previous project stays playable. `STATION_STAGE` selects the destination (default: `examples/station/.trn/game`; relative overrides are resolved from `examples/station`). Start with an absent or empty directory outside your source files. A successful rebuild replaces the entire Station-owned stage, **including local edits**; it refuses an unfamiliar nonempty destination. The old default stage is recognized for migration, but an old custom stage without the ownership marker must be moved aside first.

Run `examples/station/playtest/test.sh "$station"` for a keyboard-driven test of both orders and replay, or watch the [recorded dispatches](examples/station/videos/survey-station.mp4).

Run `godot --headless --path "$station" --fixed-fps 60 --script res://tests/model.gd` for the transform checks, or substitute `navigation.gd` for the route checks. `godot --path "$station" --fixed-fps 60 --script res://tests/monitor.gd` needs a real rendering display: it blanks the second camera and compares pixels on the monitor and on its unchanged bezel.

## Drop a four-point suspension rig

```sh
rig=$(examples/suspension/build.sh)
godot --path "$rig"
```

Press **Space** to drop the chassis or reset it to the release position, **Right** to raise or lower the platform, and **Left** to switch damping on or off. Watch which side contacts first, then compare how long the chassis rocks after landing. The [suspension model](examples/suspension/model/src/suspension.trn) computes the four support forces; Godot integrates the resulting motion. See [how the playground works](docs/suspension.md) for the physics boundary and both kinds of Terrane tests.

## Watch a day at the Observatory

```sh
project=$(examples/observatory/build.sh)
godot --path "$project"
```

Watch the copper post cast a shadow in sunlight and moonlight. Pause the clock and change longitude to compare two sites at the same instant. The [Observatory guide](docs/observatory.md) describes the calendar, controls and rendered checks.

## Pass a lantern between couriers

```sh
project=$(examples/courier/build.sh)
godot --path "$project"
```

Move up to the waiting courier and start a handoff. Back away before release and the lantern stays in your hand. The [courier guide](docs/courier.md) explains how two instances of one imported character can share clips without sharing a pose.

## Play a Light Relay duel

In one terminal, start the dedicated Terrane server:

```sh
server=$(terrane build examples/target-room/server)
"$server" 127.0.0.1:47070
```

In another, start the game. Open a second client and choose **Join** in both:

```sh
project=$(examples/target-room/build.sh)
godot --path "$project"
```

Both players see the same arena, but the server decides whose bolt connected. See the [Light Relay guide](docs/target-room.md) for controls, network tests, and the two-client playtest.

## Sculpt and drive a persistent track

```sh
project=$(examples/terrain/build.sh)
godot --path "$project"
```

In the [Terrain Workbench](docs/terrain-workbench.md), press **E** at the starting brush position to raise the ground where two chunks meet. Hold **D** to drive the suspension rig over the bump. Press **2** to see Bob's terrain, then **1** to return to Alice's.

Both players use the same [immutable Terrane base map](examples/terrain/model/src/base-map.trn). Each player's file stores only the coordinates and replacement heights that differ from that map. Reopening the game restores Alice's edits to both the visible track and its collision surface; it doesn't restore the rig's position.

## Run the regression checks

`tools/test-all.sh` runs the examples and the narrower regression fixtures under `tests/`. Have stock Godot on `PATH` and the [pinned embedded runtime](docs/embedded-host.md) built first (`tools/build-libgodot.sh`); use `GODOT_LIBRARY` to select its location. The runner reports display-only checks separately.

Use the fixtures when investigating a specific engine contract: [physics ordering](docs/physics-behaviors.md), [editor save and reopen](docs/editor-behaviors.md), [scene identity](docs/scene-instances.md), [signal lifetime](docs/scene-signals.md), or [generated versus static resources](docs/resource-authoring.md). They are not additional games to build or ship.

## Working with Godot from Terrane

The library aims to cover much of what [godot-rust](https://godot-rust.github.io/) can do, without making game authors write Rust or organize their code around Rust APIs. This includes working with scenes and individual nodes, handling input and signals, placing imported models, setting shader parameters on materials, and playing animations.

Convenience and direct control should work together. For example, you might load a character scene with a single helper, then use the nodes in that same scene to start a walk animation or change a material when the character takes damage. The library provides access to the engine; your game decides what a hit means and how the character reacts.

When gameplay needs particular nodes, [declare a named scene view](docs/scene-authoring.md#named-scene-views). Terrane code can then work with a button or spatial node by its gameplay name, without knowing where the artist placed it in the tree. The view holds live node identities, not paths to look up again on each operation.

For player saves and other per-user data, import `user-data-directory` from `/streaky/godot` and call it while the project is running. It returns the absolute host path for the project's `user://` directory, or `none` if Godot does not provide an absolute path. It neither creates the directory nor falls back to the working directory; the caller chooses the file layout and handles filesystem errors.

[Library design: what belongs in `streaky/godot`, and what belongs in a game](docs/library-boundary.md)

## License

[MIT](LICENSE)
