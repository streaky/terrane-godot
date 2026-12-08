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

Follow the points using game-owned movement. Advance past a point only when the actor is close to it, and use the actor's actual position relative to the requested target before reporting arrival. Reaching the last point of a partial path is not arrival. The Survey Station example in `examples/station/src/route.trn` moves a rover to a waypoint, then follows a partial path as far as it can toward an isolated beacon and stops.

The pinned minimal Godot projection does not include `World3D` or `NavigationServer3D`. The native adapter resolves the same scene-thread-checked handle as the spatial API, reads the world's map, checks its iteration, and calls the engine for an optimized path. The engine's packed points are copied once into Terrane-owned values; endpoint classification and all movement policy are written in Terrane.
