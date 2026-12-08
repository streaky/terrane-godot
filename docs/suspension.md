# Suspension Playground

Drop a chassis onto two uneven supports. The fixed pad meets one side first. Raise the platform under the other side and compare the motion with the dampers on and off. This is a four-point spring experiment, not a vehicle controller: there is no steering, tire friction model, or custom rigid-body solver.

## Where the physics runs

The [game](../examples/suspension/src/) places four mounts on a single rigid chassis. At each fixed physics step it samples ground contact and relative motion at each mount, calls the [engine-free Terrane model](../examples/suspension/model/src/suspension.trn), and applies the resulting compressive force at that mount. Applying all four forces at the body's center would lift it but lose the torque from an off-center landing. Godot integrates the forces and handles collisions; the demo owns the force law, tuning, and controls.

The reusable [3D physics API](../src/rigid-physics.trn) is not suspension-specific. Inside a `register-spatial-physics` callback, `rigid-point-3d` takes a **body-local** point and returns its **world** position and velocity. `cast-body-ray-3d` takes world endpoints and a collision mask, excludes the querying body and returns either no hit or a world contact point with the surface velocity there. `apply-body-force-3d` takes a world force and a **world point**, not a local offset. The adapter scopes access to Godot's physics state; Terrane callers retain values and node identities, not engine direct-state pointers.

The model takes speeds projected along the same upward axis. Its elastic term is stiffness times compression; its damping term is damping times **surface speed minus chassis speed**. A rising platform adds support when it catches the chassis, not when both already move together. The output is force, not impulse: the caller does not multiply by the time step. With no hit within suspension travel the output is zero. On a fast rebound it clamps at zero instead of pulling the body toward the ground.

## Test the law and the live rig

From the package root:

```sh
terrane test examples/suspension/model
rig=$(examples/suspension/build.sh)
examples/suspension/playtest/test.sh "$rig"
```

The first command needs no running Godot instance. It tests the same function the game calls, including equal nonzero chassis and surface speeds, compression and rebound, lost contact, and disabling damping without disabling the spring.

The [Terrane playtest](../examples/suspension/playtest/) runs as a separate extension against the staged game. It sends real keys and measures actual spatial motion over physics ticks. It does not call the spring model or change the chassis transform to make an expectation pass. These tests answer different questions: a numerical unit test catches the wrong damping sign; a correct formula can still be applied at the wrong point or to the wrong body in-game.

Run `godot --path "$rig"` to play. **Space** releases or resets the chassis, **Right** changes the platform target, and **Left** toggles damping. On a rendering display, pass `--capture DIRECTORY` to the playtest to capture the real viewport. Edit the [Terrane scene generator](../examples/suspension/configure/), not the disposable files in `.trn/game`.
