# Live grid chunks

`update-grid-chunk` replaces the render surface and collision shape of one live regular grid. It does not own terrain data, choose which chunks to rebuild, or update neighboring chunks.

```terrane
from /core/collections import list
from /streaky/godot import update-grid-chunk

# Four heights in row-major order: (0,0), (1,0), (0,1), (1,1).
heights list of float64 = list; 0.0, 0.25, 0.0, 0.5
update-grid-chunk; mesh, shape, 2, 2, 1.0, heights
```

- `mesh` and `shape` are `scene-node-3d` handles to a `MeshInstance3D` and a `CollisionShape3D`, respectively. Both must be live in the same `World3D`, with the same global transform. The shape must inherit its transform from its direct `StaticBody3D` parent. Usually the mesh and the body are siblings under a chunk origin, with identity transforms on the mesh, body, and shape. Use unit scale for collision; change `spacing` to size the grid.
- Width and depth count **samples**, not cells, and must each be at least two. Supply exactly `width * depth` heights; X varies fastest. The sample at `(x, z)` becomes `(x * spacing, heights[z * width + x], z * spacing)` in chunk-local coordinates. Spacing must be positive and finite, and geometry must be representable in Godot's mesh format.
- Each cell's triangles share the diagonal from `(x + 1, z)` to `(x, z + 1)`, with their fronts facing upward. The render mesh has smooth normals computed from the chunk's faces and UVs spanning `0..1` independently along X and Z. The collision shape uses the same triangles as the mesh, not a separate heightmap interpolation.
- Adjacent chunks should share the same border samples and place those vertices at identical world positions. Rebuild every chunk that contains a changed border sample. Normals and UVs are local to each chunk; use world-space material mapping if the mapping must continue across borders.

An authored mesh is optional and must have at most one surface. Its surface material is carried onto the replacement. The instance's material and surface overrides are retained, and neither its old mesh nor the old collision resource is edited in place. Collision layers, masks, and the shape's disabled state are unchanged.

Call on the scene thread, such as from a scene-ready or spatial physics callback. Do not call while Godot is flushing physics queries (for example, directly from a collision-entered signal). The operation throws `scene-error` for invalid inputs or targets. It prepares both resources before replacing either one, so validation failures leave the live resources unchanged.

Terrane checks the targets, passes the packed arrays by reference to `ArrayMesh.add_surface_from_arrays`, and rechecks the targets after preparing the replacement. A custom mesh can change the scene when Godot reads its material. The native code fills packed arrays in place and uses checked engine method bindings for the missing mesh and shape operations, including comparing the original mesh before installing either resource.
