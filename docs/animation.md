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

The native boundary is retained because the minimal projection does not include `AnimationPlayer`, and Godot's receiver-linked `Callable` and its checked runtime handle lookup are not projected. The player owns the callback and the tracking metadata; destroying it does not leave an entry in a package-wide registry.

## Signal Run

The scanner begins a finite four-second scan when the room opens. Picking up the signal replaces it with a 0.42-second receipt pulse. An interrupted scan leaves an amber lamp; a naturally finished scan leaves a mint lamp. The receipt writes `RECEIPT CONFIRMED` only after its own natural finish.
