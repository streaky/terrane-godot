# Author a saved scene in Terrane

The motion example builds a Godot `.tscn` from [a Terrane scene description](../examples/motion/generator/src/main.trn). No Godot session is needed to generate it. The [motion rule](../examples/motion/rules/src/motion.trn) is an ordinary public function: it takes a `physics-position-2d` and a delta in seconds (`float64`), and returns the new local `physics-position-2d`.

## Build and inspect the example

From the package root:

```sh
project=$(examples/motion/build.sh)
cat "$project/motion.tscn"
godot --headless --path "$project" --script res://tests/motion.gd
```

The [embedded host build](embedded-host.md#build-and-run-the-motion-host) uses the same generator, scene, and registration. By default each build stages into its own `.trn/game`. The stock-engine build also accepts `MOTION_STAGE` to select a disposable project directory; the headless suite uses separate directories to play both scene variants without touching your staged scene. Pass `--authored` to either build script to use `examples/motion/game/motion.tscn` instead of the generated scene. You can independently use the editor or register a named callback by calling `register-physics-2d` yourself; generated registration is opt-in.

The build replaces only its own unchanged staged scene. If a previous build was interrupted while replacing the scene, the next build can still recognize and replace the unchanged staged copy. If a scene in `.trn/game` was edited or came from another tool, the build refuses to replace different bytes. Move that scene aside or move your edits into `game/motion.tscn` and build with `--authored`.

For scene bytes alone, run `terrane run examples/motion/generator`. Its stdout is the scene, not a new file in the project. The compiler writes the registration source under each configured package's `.trn/generated/physics/registration.trn`.

## Bind behaviors and place markers

The declaration consumer is exported by the separate `streaky/godot-authoring` package. Add a dependency on that package and select the callback declarations in each package that needs the generated bindings:

```toml
[consumers.physics]
tool = "streaky/godot-authoring::physics"
declarations = ["/example/motion-rules::slide-right"]
```

The consumer derives a key from each function's name and emits both `<name>-binding` and `register-physics-behaviors` in `/generated/godot-physics`. The editor-facing key comes from the same binding that registration uses. The function's name must be unique among the selected callbacks. It must be a public, safe, synchronous, non-throwing standalone function with the physics signature; the compiler checks the generated registration calls against the actual callback type before either entry point can run.

Call `register-physics-behaviors` in the extension's initialization or pass it as the embedded host's setup function. In the generator, call `slide-right-binding` and use that typed value for each physics node that moves this way. There is no separately authored key in the generated scene or game registration. When renaming a behavior, update the declaration selectors and binding references; the generated scene and registration pick up the new key together. Hand-authored scenes still use the registered name explicitly.

`write-scene-2d` takes a text sink (`function from string to none throws scene-authoring-error`) and an ordered list of `authored-node-2d` values. Each node has a name, a kind, an optional local position, and a parent path. The supported kinds are plain `Node2D`, `TerranePhysicsNode2D` with a typed behavior binding, and `Polygon2D` with color and vertices. These are independent building blocks: the motion example puts polygons under physics nodes, but a physics node has no required children.

List the root first with no parent. Use `.` for root children and `/`-separated root-relative paths (such as `Room/Decoration`) for deeper parents; each parent must appear before its children. Siblings must have distinct names. Names and behavior keys use nonempty ASCII letters, digits, `_` and `-`; coordinates and colors must be finite, and polygons need at least three vertices. The writer validates the tree before calling the sink. The example writes fragments to UTF-8 stdout; the writer itself does not publish files and is not a general serializer for arbitrary Godot resources.

The writer preserves small nonzero components with exponent notation. The loaded positions, colors, and vertices are still subject to Godot's component precision and range.

The two steps solve different problems: declaration metadata supplies the function identity while the ordinary Terrane type checker validates the callback; the typed writer expresses scene geometry as executable Terrane rather than encoding positions and vertices into annotations. Run `python3 examples/motion/tests/generation.py` to check reproducible output, rejection of incompatible callbacks, and recovery after interrupted staging. This test also starts Godot headlessly to check that position, color, and polygon components survive loading at Godot's component precision, including values outside the signed 64-bit integer range and tiny nonzero values of both signs.
