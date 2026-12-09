# 3D world ray queries

Use [`cast-world-ray-3d`](../src/world-query.trn) inside a `register-spatial-physics` callback to find the nearest collision body along a world-space segment. Pass any live, in-tree `scene-node-3d` in the world to query. The anchor selects the world; its transform does not change the endpoints.

```terrane
hit = cast-world-ray-3d; anchor, start, end, mask, excluded-body
if hit != none
    collider = hit.collider-id
    point = hit.position
    normal = hit.normal
```

- `mask` selects collision layers for physics bodies, not `Area3D` nodes. Use an unsigned 32-bit value (`0` selects no layers). Pass `none` for no exclusion, or pass a live in-tree `PhysicsBody3D` (such as a `CharacterBody3D`) or `SoftBody3D` to omit that one body. The anchor is not excluded automatically.
- `none` means the segment did not hit a matching body. A hit contains the world-space point and surface normal, plus a collider ID you can compare with `node.identity;`. A server-created body without an associated scene object can still block the ray but has no scene identity (`collider-id` is `0`). The result describes the physics snapshot at query time; it does not keep the collider alive.
- Endpoints must be finite in Godot coordinates. A nonfinite endpoint, an out-of-range mask, an invalid anchor or exclusion, or a call outside the registered physics callback raises `scene-error`. The query never exposes direct physics state or requires rigid-body velocity. Use [`cast-body-ray-3d`](suspension.md) instead if you need the surface velocity at the hit.

The [headless physics fixture](../tests/rigid-physics/) covers nearest-body occlusion, area filtering, layer masks, body exclusion, misses, world-space hit normals, and invalid queries.
