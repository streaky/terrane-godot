# Fixed player physics and mapped movement

Register a behavior in the Terrane dynamic-library application's `main`. The callback receives the player body, the fixed timestep in seconds, and a movement vector. Choose the speed, what to do on collision, and when to change scenes in Terrane.

```terrane
from /streaky/godot import move-body-and-collide, physics-position-2d, scene-error
from /streaky/godot import register-player-physics-2d, scene-node-2d

function walk; body scene-node-2d, seconds float64, direction physics-position-2d
    if direction.x == 0.0 and direction.y == 0.0
        return
    distance = 160.0 * seconds
    motion = instance physics-position-2d; direction.x * distance, direction.y * distance
    try
        hit = move-body-and-collide; body, motion
        if hit != none
            print; (hit.name;)
    catch scene-error as error
        print; error.message

function main;
    register-player-physics-2d; 'walk', walk
```

Pass a function of type `function from scene-node-2d, float64, physics-position-2d to none` to `register-player-physics-2d`. A single behavior can serve multiple scene instances. Each callback receives the body for that particular instance, not a global player.

Register on the active Godot scene thread. See [process thread groups](physics-behaviors.md#process-thread-groups) for how the controller preserves main-thread physics ordering and responds to ancestor changes.

## Author the body and input map

1. Add a stock `CharacterBody2D` and a `CollisionShape2D` with a shape. Give the body the collision layers and mask appropriate to your game.
2. Add a `TerranePlayerPhysics2D` as a direct child of the body. Set `behavior` to the name registered by `main`. Bind `action_left`, `action_right`, `action_up`, and `action_down` to actions in **Project Settings → Input Map**. Leave an axis direction's name empty if it is unused. These properties are read on entry into the scene tree.
3. For a following camera, add and enable a stock `Camera2D` as another child of the body. Camera limits, smoothing, and zoom remain scene settings; no camera callback is required.

The vector's X component is right minus left, and Y is down minus up. Its length is limited to one, so moving diagonally cannot raise the speed. Analog action strengths are retained; keys and buttons count as held until released. The controller tracks held sources independently, including left and right modifiers when events report their location. Releasing one of two sources bound to the same action does not drop the other. Disconnecting a joypad clears only that joypad's held axes and buttons.

A key release with a matching left or right location clears that source. If either side of the match has no location, the release only clears a single identifiable key, even if that key holds several actions. An ambiguous unlocated Shift release, for example, leaves both held Shift keys alone. Matches require the same device and use the physical keycode when both events supply it; otherwise Godot's non-exact key matching applies.

Only an event reaching Godot's unhandled-input stage can start movement or raise an action strength. Confirmation that is [consumed by a focused control](game-ui.md#keyboard-input-and-gui-focus) does not also start player movement. A release can clear previously held input in `_input`, even if a later GUI handler consumes it. Do not consume mapped movement releases or axis neutral events in an `_input` listener that runs before the controller; the controller cannot see them. Echoes do not start actions. The controller clears held input on pause, disable, window/application focus loss, and scene exit. Use the default inherited or pausable process mode for gameplay that stops when the scene tree is paused. For injected test input, send events through Godot's input dispatch; changing a global action state without dispatching an event is not enough.

## Apply motion and inspect collisions

In the fixed callback, multiply the movement vector by speed (pixels per second) and the timestep. Pass that displacement to `move-body-and-collide`. Unlike setting a position, this stops the body when its motion encounters a solid collision. The function returns a `scene-node-2d` for a Node2D collider, or `none` if no such node was hit. An engine collision without a Node2D object can still stop motion. You can compare the returned handle's `identity` with an authored node handle or inspect its `name`. As with other scene handles, this handle does not keep a freed node alive.

For a nonblocking pickup or exit, author a monitoring `Area2D` with a shape and a collision mask that includes the player's layer. `area-overlaps-body; area, body` reports whether that specific body is in the area's latest physics overlap snapshot. It is not an immediate query of the transform following a move. Poll it on fixed ticks; score, one-time collection, and exit eligibility stay in the application. Scene operations report invalid/stale handles and wrong engine types as `scene-error`.

The [Signal Run game logic](../examples/round/runtime/src/game.trn) combines solid movement with nonblocking sensors. The generated relay keeps its identity as it passes from the pickup to the player and then to the delivery receipt.

## Native boundary

[`src/playable-physics.trn`](../src/playable-physics.trn) tracks each player’s held sources, handles interruptions, and calculates the movement vector. It also validates the bodies and sensors used for movement and overlap queries. The minimal bindings omit `InputMap`, `InputEventKey`, `PhysicsBody2D`, `KinematicCollision2D`, and `Area2D`, so those operations use checked dynamic dispatch on the scene thread.

[`rust/playable_physics.rs`](../rust/playable_physics.rs) registers the GDExtension class, decodes key properties and routes Godot’s virtual hooks to Terrane. It releases the player state and callback on tree exit and clears the named registry on extension shutdown. Removing this adapter requires projected key properties and Terrane support for engine virtual hooks that can safely reenter the controller during a tick.

## Move a 3D character

Author a `CharacterBody3D` with a collision shape and set its collision layers, mask, and `motion_mode` in the scene. In a [spatial physics callback](spatial.md#ready-and-physics-callbacks), pass the body handle and desired world-space velocity to `move-character-and-slide-3d`. The velocity is a `scene-vector-3d` in world units per second. Do not multiply it by the timestep; Godot applies it during the move.

```terrane
from /streaky/godot import move-character-and-slide-3d, scene-node-3d, scene-vector-3d, scene-error

function advance scene-vector-3d throws scene-error; body scene-node-3d
    velocity = instance scene-vector-3d; 3.0, 0.0, 1.0
    return move-character-and-slide-3d; body, velocity
```

The returned `scene-vector-3d` is the body's actual world-space displacement for that call, including any slide along obstacles. Use it to drive effects such as walk animation from distance traveled, rather than from the requested velocity. The call sets the body's velocity and lets Godot resolve the motion; it does not change the scene's `motion_mode`.

Call only on the active scene thread during a physics frame. A wrong-class, detached, stale, or queued-for-deletion handle, a call outside a physics frame, or a velocity with a component that is not finite in Godot's coordinate precision raises `scene-error` before changing the body's velocity or position.
