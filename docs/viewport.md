# Show a viewport on a 3D mesh

Author a `SubViewport` with a nonzero size, 3D rendering enabled, and a current `Camera3D`. Give the receiving `MeshInstance3D` a mesh surface with a `StandardMaterial3D` or `ORMMaterial3D` and UVs. To show the feed without scene lighting or tint, use an unshaded material with white albedo. In the scene-ready callback, bind the viewport to that surface:

```terrane
from /streaky/godot import bind-private-viewport-surface

screen = root.child; 'Displays/Screen'
if screen != none
    bind-private-viewport-surface; screen, 0, root, 'Cameras/Feed'
```

The arguments are the receiving `scene-node-3d`, the zero-based surface index, the lookup owner, and the `SubViewport`'s relative descendant path. The operation shallow-copies the active surface material, assigns the viewport's live texture to its albedo slot, and installs the copy as a per-surface override on the receiving instance. It leaves the shared mesh, authored material, and other surfaces untouched. Bind once per screen or when switching feeds, not each frame; Godot updates the texture itself. Keep the viewport alive while displaying it.

The mesh and `SubViewport` must both be in the scene tree. The operation throws `scene-error` if either original node becomes unavailable, the surface or its active material is invalid, the mesh or selected material changes during binding, or a whole-mesh material override would hide the new surface material. Validation and copy failures do not install an override. The operation does not roll back changes made by resource scripts or other callbacks.

The operation uses the receiving node's native mesh and material slots. Without an instance surface override, it uses the mesh resource's native surface material getter. Declaring a script method with the same name does not intercept these operations, but custom meshes can still provide their surface materials through Godot's `_surface_get_material` virtual.

Camera pose, viewport update mode, and render layers are scene-authoring choices. If both cameras share a 3D world, exclude the receiving surface from the feed camera's cull mask so the camera does not sample its own output.

[Station](../examples/station) uses a second camera looking across the same moving model from the side. Its monitor and a bezel detail share an authored mesh and material; only the monitor receives the camera image.

## Native boundary

Terrane resolves the viewport, copies the material, and assigns the texture. The minimal godot-rust class set omits these operations, so the individual calls use Godot's dynamic API. The native mesh boundary snapshots the selected resources and checks them again before writing the override. It uses fixed engine methods so a node script cannot substitute a different mesh, material, or setter. No Godot object pointer crosses the public Terrane API or is stored in a public Terrane handle.
