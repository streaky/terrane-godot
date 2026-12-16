# Godot playtests in Terrane

Use `streaky/godot-playtest` (namespace `/streaky/godot-playtest`) from a test-only Terrane `dynamic-library` package. Do not add the gameplay binding or the game as a dependency: Godot loads the game's extension and the playtest extension separately. The latter exports `terrane_godot_playtest_init` and registers `TerranePlaytestDriver`.

1. In the test library's `main`, queue steps on a `playtest-timeline` and register one `on-frame` callback. Pass each frame kind to `timeline.advance`, catch any `throwable`, and fail the test with its message.
2. Build the test library and generate its `.gdextension` with the [companion descriptor writer](configure/src/main.trn). The [shared runner](run.sh) stages both together outside the game. Its library path is relative to the descriptor, so the player project and distribution need no test hooks or binaries.
3. Run Godot with the game as the project and pass the bootstrap and descriptor as absolute paths:

   ```sh
   timeout 60 godot --path "$game" --script "$playtest/bootstrap.gd" -- "$test/driver.gdextension" "$output"
   ```

   The bootstrap consumes the first user argument as the descriptor path, attaches the frame driver beside the current scene, and loads the configured project main scene if present. `user-args` exposes all arguments after `--`, including the descriptor, to the Terrane test. Running the game without the bootstrap does not load the test.

Use `action` for input and assertions, `physics` for simulated ticks (including while paused), `until` for bounded condition polling, and `scene` to wait for a scene path. `tap` presses and releases an ordinary Godot key event with physics waits between the edges. Call `quit; 0` after the last assertion. Test code runs on the scene thread; Godot frees the callback with its root driver at shutdown. Drivers that need finer control can use the primitive API directly and compare the callback's `int64` with `process-frame`, `physics-frame`, and `draw-frame`.

Use `set-paused; true` and `set-paused; false` to exercise real pause notifications on the active game tree. `paused;` reads its current state. The playtest driver continues receiving frames while the game is paused.

Use `type-text` to enter characters in the focused control. It sends a press and release for each Unicode character with keycode zero; it neither chooses a target nor clears its text. The [Observatory playtest](../examples/observatory/playtest/src/main.trn) tabs to a `LineEdit` whose scene sets `select_all_on_focus`, so typing replaces the selected contents. Use `key` or `tap` for physical keys such as Tab and Space.

`set-mouse-mode` changes Godot's mouse mode independently of the game. Use `mouse-mode::visible`, `mouse-mode::hidden` or `mouse-mode::captured` and check the result with `mouse-hidden` or `mouse-captured`. `application-focus-out` sends a focus-loss notification to a node and its descendants without a window manager. To interrupt just one listener, use `child-of-class` to find the first direct child of the given class (`0` if absent).

`set-position-3d` places a Node3D at a world-space `playtest-vector-3d`. The [Courier playtest](../examples/courier/playtest/src/main.trn) restores a previously observed position so it can retry an interaction before a lockout expires.

Tick limits count only the requested frame kind. Keep a wall-clock watchdog on the engine process too: a renderer that never sends a draw notification cannot advance a draw-frame deadline.

Scene, node, focus, and active 2D camera identities do not keep engine objects alive. `0` means none; use `is-live` to check whether a previous object still exists. `audio-playback` similarly returns an identity so a test can wait for a mixer voice to be released after leaving a scene. Use `monotonic-ms` for mixer deadlines independent of simulated time.

`screenshot` writes `<label>.png` after the viewport finishes rendering. Pass an existing output directory for rendered tests or an empty directory argument to skip screenshots in headless tests. When driving frames directly, call `capture` on `draw-frame`, not during physics or process callbacks.

See [the round playtest](../examples/round/playtest/) for a driver that uses gameplay input and observes the shipped scenes, without adding hooks to the game.

The native bridge owns GDExtension registration, frame subscriptions, checked handle lookup and dynamic call conversion. Terrane drives the test operations, including input delivery and viewport capture. The bootstrap has no test logic. See [the measured binding tradeoff and bridge removal criteria](../docs/coverage.md#why-the-package-uses-minimal-bindings).
