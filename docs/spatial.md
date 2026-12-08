# 3D scene nodes and fixed behavior

The `streaky/godot` package provides `scene-node-3d`, a non-owning handle to a Godot `Node3D` (including derived classes). Copies name the same node. `identity;` returns its instance ID, and `is-live;` checks whether it still resolves on the active Godot scene thread. Other node operations throw `scene-error` if the handle is stale, the node or an ancestor is queued for deletion, or the caller is off that thread.

`node.child; 'Mount/Model'` looks down from a handle and returns `none` if that descendant is absent or queued for deletion. Paths must consist of relative child names, without parent traversal, unique-name shortcuts, or property subpaths. A live result must be a `Node3D`.

## Loading scenes and changing pose

Use `load-packed-scene; 'res://models/asset.gltf'` with Godot's original imported resource path, or pass a `.tscn` path. Run the Godot import step first for imported assets. Then call `instantiate-scene-3d; packed, parent` for each independent instance. It attaches the scene's `Node3D` root under `parent`, or throws if the resource is released, the root is not a `Node3D`, or the engine rejects attachment. This is the same `scene-packed-resource` lease used for 2D scenes. `packed.release;` frees the lease, not its spawned nodes; use `finally` to release even if instantiation fails.

- `local-pose;` / `set-local-pose; pose` read and write the node transform relative to its parent (or its own transform when it does not inherit a parent transform).
- `world-pose;` / `set-world-pose; pose` read and write the global transform. `world-position;` / `set-world-position; position` touch only the global translation. World operations require a node in the scene tree.
- `set-visible; visible` sets the node's local visibility flag; the node still inherits its ancestors' visibility.

A `scene-pose-3d` carries three `scene-vector-3d` basis **columns** (`basis-x`, `basis-y`, `basis-z`) and a `position`. These describe the full affine transform, including rotation, scale, and shear, without converting through Euler angles. Vectors expose `x`, `y`, and `z` as `float64`, subject to the engine's own precision on write. A world-space write under an inherited parent transform requires an invertible parent basis.

Call `node.reparent; new-parent, mode` with an explicit `scene-reparent-mode`:

- `instance scene-reparent-mode::keep-world;` keeps the model's pose in the room. For a node that inherits its parent transform, its local pose becomes relative to the new mount; that mount controls subsequent movement.
- `instance scene-reparent-mode::keep-local;` leaves the relative transform unchanged. The model takes the same offset, orientation, and scale at the new mount.

Both nodes must be live and in the tree. The node cannot parent itself or move under one of its descendants. Reparenting to the current parent leaves the pose untouched. As with world-space writes, keeping world pose under an inherited parent transform requires an invertible parent basis.

## Ready and physics callbacks

In a stock Godot scene, use `TerraneSpatialController` (a `Node3D`) and set its `ready_key` and/or `physics_key` to the names registered from the Terrane application's `main`:

- `register-spatial-ready; key, callback` accepts a `function from scene-node-3d to none`. The controller calls it in Godot's ready phase, after its children are ready. A second ready registration for the same key returns `false` and keeps the original.
- `register-spatial-physics; key, callback` accepts a `function from scene-node-3d, float64 to none`. It receives the controller and elapsed seconds on Godot's fixed tick; multiple callbacks for one key run in registration order.

Register before the controller becomes ready; it binds its physics callback list then. Empty exported keys disable that hook. Nonempty keys with no registration are scene errors logged by the engine. Both registration functions return `false` for invalid keys or when called outside the active scene thread. Keep scene state in Terrane and use the callback's handle to reach nodes authored in the scene, rather than storing native engine objects.

When entering the running scene, `TerraneSpatialController` selects **Main Thread** even under a **Sub Thread** ancestor. An explicit **Sub Thread** setting on the controller logs a warning naming the class. Do not change the controller's process thread group while it is in the tree.

The native boundary registers the Godot class and virtual methods, keeps callbacks on the scene thread, validates and resolves typed instance IDs/relative paths, and performs checked tree changes. Terrane uses the projected `Node3D` methods on short-lived native borrows for pose and visibility, with a narrow native conversion for reading the affine basis columns. Remove each part once the equivalent lifecycle, handle ownership, tree transactions, and value projections are expressible in Terrane.

The [station example](../examples/station) imports an original service drone, lets it ride an animated carrier, then hands it off with each reparent mode. In its staged project, `godot --headless --path .trn/game --script res://tests/model.gd` observes the spawned mesh, movement, and complete world/local transforms on the handoff ticks.
