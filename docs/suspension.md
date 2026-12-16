# Suspension Playground

Drop a chassis onto two uneven supports. The fixed pad meets one side first. Raise the platform under the other side and compare the motion with the dampers on and off. This is a four-point spring experiment, not a vehicle controller: there is no steering, tire friction model, or custom rigid-body solver.

## Where the physics runs

The [game](../examples/suspension/src/) places four mounts on a single rigid chassis. At each fixed physics step it samples ground contact and relative motion at each mount, calls the [engine-free Terrane model](../examples/suspension/model/src/suspension.trn), and applies the resulting compressive force at that mount. Applying all four forces at the body's center would lift it but lose the torque from an off-center landing. Godot integrates the forces and handles collisions; the demo owns the force law, tuning, and controls.

The model takes speeds projected along the same upward axis. Its elastic term is stiffness times compression; its damping term is damping times **surface speed minus chassis speed**. A rising platform adds support when it catches the chassis, not when both already move together. The output is force, not impulse: the caller does not multiply by the time step. With no hit within suspension travel the output is zero. On a fast rebound it clamps at zero instead of pulling the body toward the ground.

## Fixed-step rigid-body API

All five [operations](../src/rigid-physics.trn) require a live, in-tree **`RigidBody3D`** on the scene thread inside a `register-spatial-physics` callback. A `scene-node-3d` handle alone is not enough, even for the body that submits a ray. Invalid input or unavailable state throws `scene-error`. The caller receives values, not direct-state objects it could retain past the step.

| Operation | Contract |
| --- | --- |
| `rigid-point-3d` | Supply a **body-local** point; read its position and velocity in **world** coordinates, including motion due to rotation. |
| `cast-body-ray-3d` | Supply **world** endpoints and an unsigned 32-bit collision mask. The ray excludes its own body. A miss returns `none`; a hit returns the world point and the surface velocity **there**, not the origin velocity or the platform's pending target. |
| `apply-body-force-3d` | Supply a world force and a **world point**, not a local lever arm. This is force for the step, not impulse. |
| `reset-rigid-body-3d` | Teleport to a finite position and a proper rotation (no scaling, shear or reflection), zeroing linear and angular velocities without changing freeze mode. Reset before issuing forces for the new pose. |
| `set-rigid-body-frozen-3d` | Pass `true` to hold or `false` to release the body. It does not reset the pose. |

On reset, Terrane checks the pose at Godot's coordinate precision before moving the body. It uses the projected `Node3D` methods to set the global transform and flush the change so later samples in the same callback see the new pose. It then clears both velocities through checked calls because the minimal bindings omit `RigidBody3D`, and resets physics interpolation.

Use a collision layer mask that admits only surfaces with accessible direct body state. If the nearest hit is a `SoftBody3D`, the query raises `scene-error`; it cannot sample this deforming surface using a rigid body's point velocity. The same rule applies to a server-created collider whose RID has no direct body state. The query neither substitutes zero velocity nor skips ahead to a body behind the unsupported surface. Put those surfaces on a different layer if they should not participate.

These operations resolve the body and dispatch engine calls on each invocation. Each ray also constructs query parameters and consumes the engine's hit dictionary. The four-mount demo is not a throughput benchmark. If a real consumer casts many rays per tick, measure that workload before adding a batch or per-callback query object; either would still have to honor the same synchronization and lifetime limits.

## Test the law and the live rig

From the package root:

```sh
terrane test examples/suspension/model
rig=$(examples/suspension/build.sh)
examples/suspension/playtest/test.sh "$rig"
```

The first command needs no running Godot instance. It tests the same function the game calls, including equal nonzero chassis and surface speeds, compression and rebound, lost contact, and disabling damping without disabling the spring.

The [Terrain Workbench](terrain-workbench.md) uses the same spring model on editable ground. When changing the force law, run both games' drive tests: one checks a moving support, the other checks a restored ridge.

The [Terrane playtest](../examples/suspension/playtest/) runs as a separate extension against the staged game. It sends real keys and measures actual spatial motion over physics ticks. It does not call the spring model or change the chassis transform to make an expectation pass. These tests answer different questions: a numerical unit test catches the wrong damping sign; a correct formula can still be applied at the wrong point or to the wrong body in-game.

Run `godot --path "$rig"` to play. **Space** releases or resets the chassis, **Right** changes the platform target, and **Left** toggles damping. On a rendering display, pass `--capture DIRECTORY` to the playtest to capture the real viewport. Edit the [Terrane scene generator](../examples/suspension/configure/), not the disposable files in `.trn/game`.
