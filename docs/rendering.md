# Live 3D lighting and environment

Use a `scene-node-3d` for a `DirectionalLight3D`. Aim the light with the existing [3D pose operations](spatial.md); the rendering API does not choose a light direction, colors, or timing. A `WorldEnvironment` is not a `Node3D`: bind it with `bind-view-world-environment; (root.identity;), 'WorldEnvironment'`, using its relative path from the scene root. The returned `scene-world-environment` names that node, not the path or its resource.

All these functions are exported by `/streaky/godot`. Pass a light or world environment handle as the first argument. Add the `set-` prefix and pass a new value as the second argument to write the corresponding property:

| Read function | Value | Godot property |
| --- | --- | --- |
| `directional-light-color` | `render-color` | `DirectionalLight3D.light_color` |
| `directional-light-energy` | `float64` | `DirectionalLight3D.light_energy` |
| `environment-ambient-color` | `render-color` | `Environment.ambient_light_color` |
| `environment-ambient-energy` | `float64` | `Environment.ambient_light_energy` |
| `environment-background-color` | `render-color` | `Environment.background_color` |
| `environment-background-energy` | `float64` | `Environment.background_energy_multiplier` |

Construct a `render-color` from red, green, and blue components in Godot's color encoding. Reads return RGB only; writes use opaque alpha. Setters require finite, nonnegative components and energy values within `float32` range; values above `1.0` are allowed. Energy is a multiplier, not a physical unit. The calls change only the listed properties: for a visibly changing solid background, author the environment with a custom color background; for explicit ambient color and energy, select the color ambient source and set its sky contribution below `1.0`. A camera's environment override may take precedence over the world environment.

The environment calls use the resource **currently assigned** to the node. Writes mutate that resource in place, so all nodes or cameras sharing it see the change. They do not modify saved assets or copy the resource on each write. For independent runtime values, assign separate resources in the scene, or mark the resource **Local to Scene** when each packed-scene instance should get its own copy. Changing properties on a shared resource and replacing the resource on a node are distinct operations.

All operations must run on the active scene thread and report failures as `scene-error`: incorrect native class, invalid or unavailable binding path, missing assigned `Environment`, stale identity, queued deletion (including deletion of an ancestor), invalid value, or engine-call failure. Binding a `WorldEnvironment` does not require it to have a resource yet. A handle never starts targeting a different node that reuses its former path. Each setter acts independently; a later failure does not undo a previous successful setter.

## Native boundary

Terrane validates component and energy ranges, constructs opaque Godot `Color` values, and checks the scene thread, node identity and concrete class before accessing a property. It resolves the current `Environment` for each operation. The minimal Godot build profile omits typed `DirectionalLight3D`, `WorldEnvironment` and `Environment` calls, so those calls use fallible `Variant` dispatch.

Run the independent engine contracts from the package root with `bash tests/rendering/test.sh`.

## Generated type name collisions

A consumer can declare its own `render-color` in another namespace and import the Godot type as an alias (for example, `from /streaky/godot import render-color as godot-render-color`). Other native adapters still rely on unqualified generated Rust type names, such as `PhysicsPosition2d`. A consumer declaration that lowers to the same Rust name can break the adapter build even in a different Terrane namespace; a Terrane import alias does not change the generated Rust name. Until those adapters stop relying on the short names or the compiler provides stable namespace-qualified references for native code, give the consumer declaration a distinct name.
