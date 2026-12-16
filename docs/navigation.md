# 3D navigation paths

`query-navigation-path-3d; world-owner, start, target, layers, target-tolerance` queries the `World3D` of a live `scene-node-3d` inside the scene tree. Pass world-space `scene-vector-3d` positions, the Godot navigation layer bitmask (`1` for the default layer), and the distance from the requested target within which an endpoint counts as exact. Use a small tolerance to account for Godot coordinate precision; a tolerance of `0.0` requires identical coordinates. Stale or detached owners, invalid coordinates or tolerances, and engine call failures throw `scene-error`.

The result is a `navigation-path-3d` with `points` and a `navigation-path-status-3d` in `status`:

| Result | Meaning |
| --- | --- |
| `waiting-for-map` | The world's map has never synchronized. Retry on a later physics tick. |
| `no-route` | The map is synchronized, but the engine returned no points for this query. |
| `reaches-target` | The last point is within tolerance of the requested target. |
| `partial` | The engine supplied a reachable endpoint, but it is outside the target tolerance. This includes targets that project onto the mesh away from the requested position. |

Exact and partial paths provide the actual ordered world-space points, starting at the engine's projected start. The other statuses have no points. A path describes one synchronized map snapshot, not a navigation agent, physics movement, or an arrival notification. Query during physics and allow the map to publish changed regions or links. Even an initialized map can return `no-route` while regions are still pending: retry if geometry is expected to become available.

Follow the points using game-owned movement. Advance past a point only when the actor is close to it, and use its actual position relative to the requested target before reporting arrival. In [Survey Station](../examples/station/src/route.trn), the player's waypoint order can be delivered. An island order instead takes the rover to the last safe point and reports the destination as unreachable.

The pinned minimal Godot projection does not include `World3D` or `NavigationServer3D`. Terrane resolves the same scene-thread-checked handle as the spatial API, reads the world's map, checks its iteration, and requests an optimized path through checked engine calls. It uses the spatial API's vector conversions for both query endpoints and the returned points. The packed path is copied once into Terrane-owned values. Endpoint classification uses the original target, not its rounded Godot coordinates.
