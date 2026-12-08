# Author scenes, project settings, extensions and resources in Terrane

The public games generate their Godot text artifacts from ordinary Terrane code. See [Signal Run's generator](../examples/round/generator/src/) for a 2D game with controls, shader materials, animations and sound buses; see [Survey Station's generator](../examples/station/configure/src/) for a 3D world, camera feed and navigation geometry. Their builds read no static versions of those files. The [comparison fixtures](../tests/game-authoring/) load the generated and independently authored files with Godot.

Use the higher-level scene, Theme, project and descriptor builders when they express what you need. For other scene and resource types, `godot-text-writer` emits sections, nodes, instance and signal connections, and structured property values. This keeps scene construction in Terrane functions without embedding a `.tscn` or `.tres` document in a string. Godot still validates engine class and property semantics when it loads the file.

Survey Station's [console declarations](../examples/station/layout/src/console.trn) describe where its dispatch buttons belong. Start at `scene-root-ref` and use `child` to declare one name at a time. For any resulting reference, `scene-path` names it from the scene root, `parent-path` and `node-name` specify its placement, and `target.relative-to; origin` names the target from another declaration in the same scene. The generator uses the waypoint button's path from its sibling for keyboard navigation and its path from the root for the `pressed` connection. Gameplay focuses the bound `waypoint` handle; the playtest uses the console-relative path to check which control actually has focus.

These references describe authored structure, not live engine objects. They neither keep a previous scene instance alive nor guarantee that an editor-authored or runtime-modified tree matches the declaration. Regular path-based APIs still work for those trees.

## Named scene views

A scene view is the part of a scene that gameplay expects to use. Give each member a Terrane name, a `scene-node-ref` for its placement, and a kind: `button` or `node-3d`. For example, a member called `waypoint` can refer to a `Button` named `Waypoint` under `Overlay/Console/Orders`. The gameplay name need not change when the node moves or the artist renames it. Leave nodes that gameplay does not need out of the view.

Use `place-view-member` when writing a generated scene: it writes the node header from the member, so placement cannot accidentally specify a different class. Write ordinary properties afterward. To use an existing editor-authored scene, skip this step entirely. The same contract can bind either scene; no parser, generated replacement, or annotations in the editor file are required.

`generate-scene-view` writes ordinary Terrane source for a named class and a binder. Give the generator the root reference from which gameplay will bind: for a console callback, that's the console, not necessarily the root of the whole scene. At build time the Terrane compiler checks member access and method signatures. Removing a public member breaks a caller that still uses it. Moving the node within the view changes the generated lookup, not the caller.

Use lowercase identifiers for member, class and binder names; keywords and primitive type names are reserved. Namespace segments follow different rules: `when` is legal in `generated/when`.

Station wires its [layout consumer](../examples/station/layout/consumer/src/main.trn) into the [game manifest](../examples/station/package.toml). Ordinary `terrane check examples/station` and `terrane build examples/station` run that consumer as needed; neither requires first running a scene generator by hand. In a ready callback the [game](../examples/station/src/main.trn) calls `bind-station-console` and takes its named `waypoint` and `replay` handles for later callbacks. This keeps the generated view local instead of needing a generated class name in an authored field declaration.

At runtime pass the identity of the actual root instance to the generated binder. Binding checks every member against that instance and throws `scene-error` for a missing node or incompatible engine class. Compatible subclasses work. Bind a fresh view when loading a replacement scene: the previous view does not keep it alive or silently follow a reused path.

`bind-view-button` and `bind-view-spatial` in `/streaky/godot` are public so generated Terrane modules can import them. They are generator support, not a second recommended lookup API: call your named view binder in gameplay, or use the path-based operations for nodes chosen at runtime.

From a `scene-node-3d` handle, use `root.child; 'Rig/Wheel'` to look up a `Node3D`, or `root.child-node-2d; 'Overlay/Marker'` to look up a `Node2D`. Both accept subclasses and take relative paths made of child names separated by `/`, without parent traversal, unique-name shortcuts, or property subpaths. They return `none` for missing or queued descendants and throw `scene-error` for invalid paths, live nodes of the wrong class, or an unusable root. These lookups must run on the scene thread.

The identity belongs to the target, not its original parent. Moving a still-live target does not invalidate it, and putting a new node at its old path does not redirect it. A queued or freed target is not usable.

Button members support focus, visibility and connecting a pressed callback. A spatial member **is the existing `scene-node-3d`**, not a second set of generated Godot methods. Its pose operations use the library's existing projection on the bound node. Generation supplies knowledge of *which object* the game meant; it doesn't broaden the compiled Godot bindings or statically verify arbitrary editor edits.

Run `tests/scene-views/test.sh` from the package root for the [standalone contract fixture](../tests/scene-views/); it uses stock Godot and does not need either demo or the embedded runtime.

## Inspect the focused Motion fixture

From the package root:

```sh
project=$(tests/motion/build.sh)
cat "$project/motion.tscn"
godot --headless --path "$project" --script res://tests/motion.gd
```

The [embedded host build](embedded-host.md#build-and-run-the-motion-host) uses the same scene and project settings, but does not need a descriptor: the host registers its behaviors itself. By default each build stages into its own `.trn/game`. Set `MOTION_STAGE` for stock Godot or `MOTION_HOST_STAGE` for the host to choose a fresh absolute staging directory.

Each artifact is independently optional. Pass `--authored` for the editor-authored Motion scene, `--authored-project` for `game/project.godot`, or `--authored-extension` for `game/motion.gdextension` (stock build only). Combine flags as needed. The build writes to the staging directory, not the source assets. It refuses to replace edited or unfamiliar staged files with different bytes; use a fresh stage or move the edited files aside. Matching files need no write and do not become generator-owned simply by matching.

For scene bytes alone, run `terrane run tests/motion/generator`. Pass `-- project` or `-- extension` to emit the corresponding file instead. Stdout is the artifact; compiling the declaration consumer separately writes registration source under `.trn/generated/physics/registration.trn`.

## Share references across files

A `project-file-ref` names a file by its logical `res://` path, regardless of whether it came from the editor or a generator. Motion gives the same reference to the [project settings](../tests/motion/generator/src/settings.trn) and to the build script that stages the main scene. Likewise, the [extension descriptor](../tests/motion/generator/src/extension.trn) and the binary installer use one library reference. A different main-scene filename or library location therefore does not require synchronized edits to the generated files. Static files retain their own references.

Choose the library's path relative to the right directory. `extension-library-path::project` takes a `project-file-ref` and emits its `res://` path. For a library shipped beside the descriptor, use `extension-library-path::descriptor-relative` with `driver.so` (or `bin/driver.so` for a subdirectory). Godot resolves this path from the descriptor, not the project root. Use `/` between names; the writer rejects schemes, backslashes, and empty, `.` or `..` components.

Use `write-project-settings` for the title, main scene, feature tags, window, physics and rendering settings. Use `write-extension-descriptor` for the entry symbol, minimum version and ordered feature-tag-to-library mappings. Both accept a caller-provided text sink; neither opens files nor requires ownership of the rest of the project. For settings outside these models, continue using an authored file. See [resource authoring](resource-authoring.md) for `.tres` and shared theme references.

## Bind behaviors and place markers

The declaration consumer is exported by the separate `streaky/godot-authoring` package. Add a dependency on that package and select the callback declarations in each package that needs the generated bindings:

```toml
[consumers.physics]
tool = "streaky/godot-authoring::physics"
declarations = ["/example/motion-rules::slide-right"]
```

The consumer derives a key from each function's name and emits both `<name>-binding` and `register-physics-behaviors` in `/generated/godot-physics`. The editor-facing key comes from the same binding that registration uses. The function's name must be unique among the selected callbacks. It must be a public, safe, synchronous, non-throwing standalone function with the physics signature; the compiler checks the generated registration calls against the actual callback type before either entry point can run.

Call `register-physics-behaviors` in the extension's initialization or pass it as the embedded host's setup function. In the generator, call `slide-right-binding` and use that typed value for each physics node that moves this way. There is no separately authored key in the generated scene or game registration. When renaming a behavior, update the declaration selectors and binding references; the generated scene and registration pick up the new key together. Hand-authored scenes still use the registered name explicitly.

`write-scene-2d` takes a text sink (`function from string to none throws scene-authoring-error`) and an ordered list of `authored-node-2d` values. Each node has a name, a kind, an optional local position, and a parent path. Motion uses plain `Node2D`, `TerranePhysicsNode2D` with a typed behavior binding, and `Polygon2D` with color and vertices. These are independent building blocks: the motion example puts polygons under physics nodes, but a physics node has no required children.

List the root first with no parent. Use `.` for root children and `/`-separated root-relative paths (such as `Room/Decoration`) for deeper parents; each parent must appear before its children. Siblings must have distinct names. Node names must be nonempty and cannot contain `.`, `:`, `@`, `/`, `"`, `%`, or ASCII control characters (including DEL). Behavior keys must be nonempty and use only ASCII letters, digits, `_` and `-`; coordinates and colors must be finite, and polygons need at least three vertices. The writer validates the tree before calling the sink. The example writes fragments to UTF-8 stdout; the writer itself does not publish files and is not a general serializer for arbitrary Godot resources.

The writer preserves small nonzero components with exponent notation. The loaded positions, colors, and vertices are still subject to Godot's component precision and range.

The two steps solve different problems: declaration metadata supplies the function identity while the ordinary Terrane type checker validates the callback; the typed writer expresses scene geometry as executable Terrane rather than encoding positions and vertices into annotations. Run `python3 tests/motion/tests/generation.py` to check reproducible output, rejection of incompatible callbacks, and recovery after interrupted staging. This test also starts Godot headlessly to check that position, color, and polygon components survive loading at Godot's component precision, including values outside the signed 64-bit integer range and tiny nonzero values of both signs.
