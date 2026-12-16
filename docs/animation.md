# Animation playback

Author an `AnimationPlayer` and its `AnimationLibrary` and `Animation` resources in Godot. The clips can stay shared across scene instances; playback and its callbacks belong to the individual player node.

Import `play-animation-clip` and `stop-animation-clip` from `/streaky/godot`. Pass a live scene owner (`scene-node-2d`) and a relative descendant path to its `AnimationPlayer`. Use the full clip key, e.g. `scanner/scan` for the `scan` clip in the `scanner` library, or `scan` for the default library.

```terrane
ended = function; finished bool
    if finished
        print; 'clip finished'
    else
        print; 'clip interrupted'
play-animation-clip; room, 'Scanner/Player', 'scanner/scan', ended
```

- `play-animation-clip; owner, player-path, clip, on-end` starts at the beginning. Replacing an active clip, even with the same clip name, interrupts the previous playback. Paths or clips that cannot be resolved raise `scene-error` without interrupting a running clip.
- `stop-animation-clip; owner, player-path` interrupts the active Terrane playback, leaving its current visual state in place. It returns `false` if the player has no active Terrane playback. An unavailable player raises `scene-error`.
- Each playback delivers at most one outcome. `true` comes from the player's actual `animation_finished` signal. A replacement or explicit stop delivers `false`, never `true`. Looping clips do not finish naturally. Both outcomes are delivered at idle time outside the mixer's signal dispatch, so a callback can start another clip. A natural finish stays a finish even if another clip is started before its callback is delivered.
- Use these operations on the scene thread and as the sole playback controller for that player. Configure the player without autoplay, automatic successor clips, or tracks/scripts that control playback on that same player. If the owner or player is freed or queued for deletion, there is no further callback; tearing down the scene is not an interruption event.

Terrane checks the player and clip and connects the new observer before interrupting an existing playback. The minimal projection omits `AnimationPlayer`, so playback calls use Godot's dynamic API. The native finish observer links delivery to the receiver and checks the player's current playback serial. The player owns the callback and tracking metadata; destroying it does not leave an entry in a package-wide registry.

## Signal Run

The scanner begins a finite four-second scan when the room opens. Picking up the signal replaces it with a 0.42-second receipt pulse. An interrupted scan leaves an amber lamp; a naturally finished scan leaves a mint lamp. The receipt writes `RECEIPT CONFIRMED` only after its own natural finish.

## Blending and live attachments

Give each animated actor its own active `AnimationTree`, pointing at its `AnimationPlayer` and the same animation root as that player. Use a `BlendTree` with an `AnimationNodeBlend2` for locomotion, then connect the locomotion output to the base input of an `AnimationNodeOneShot`. The scene owns the graph, clip keys, blend filters, and fade times. Author idle and walk as looping clips and reach as a finite clip without autorestart. For an imported model, check the clip keys and loop modes on the imported player: a glTF channel does not specify loop behavior. Keep locomotion in place if game code moves the actor.

Pass a live `scene-node-3d` owner and a relative descendant path to its `AnimationTree`. `parameter` is the graph node name (for example, `Locomotion`), not a property path.

- `set-animation-blend; owner, tree-path, parameter, amount` requires a named `AnimationNodeBlend2` in the tree's root `BlendTree`. It sets `blend_amount` in `[0, 1]`, from the first input to the second. Other node types, including `AnimationNodeBlend3`, raise `scene-error` without changing any parameters. Convert measured movement speed to this range in game code. Intermediate values blend the two inputs without seeking or starting either clip.
- `start-animation-one-shot; owner, tree-path, parameter` requests the shot. `cancel-animation-one-shot; owner, tree-path, parameter` fades it out using the authored duration without changing the base blend. The engine consumes the last request written before it next evaluates the tree. These calls do not report completion; keep handoff timing and eligibility in game code.
- Invalid, missing, detached or queued-for-deletion targets and incompatible parameter names raise `scene-error` without writing a parameter. Clip and graph wiring fall under scene authoring; these calls neither activate a tree nor modify any graph resource. Sharing clips and graph resources does not share the blend or shot state between tree instances.

For a held object, author a `BoneAttachment3D` on the hand with pose override disabled, and a child `Node3D` for its grip offset. With an instanced rig, the attachment may live in the actor scene and reference the imported `Skeleton3D` using an external skeleton path. Bind the grip and prop as `scene-node-3d` handles. To transfer the same live prop, call `prop.reparent; grip, scene-reparent-mode::keep-world` to preserve its world pose at the transfer, then use `prop.set-local-pose` for the authored gripping offset. As a child of the grip it follows the evaluated hand, not a sampled copy of the pose. Keep the prop handle across the move; its old relative path is no longer valid.

Terrane resolves the live tree and checks the parameter type and blend node before writing a single instance parameter. The minimal projection omits `AnimationTree` and its animation graph classes, so individual graph operations use Godot's dynamic API. Scene authoring configures the attachment; projected `Node3D` transform methods perform pose operations, and the checked spatial reparent operation moves the prop. There is no native animation clock, bone transform cache, or handoff policy.
