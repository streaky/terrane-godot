# Scene audio

Use `try-play-audio-stream; owner, player-path, stream-path` from `/streaky/godot` on the active Godot scene thread. The owner is a `scene-node-2d`. The player path is either `'.'` for the owner itself or a relative path such as `'Audio/Music'`. The target must be a live, in-tree `AudioStreamPlayer` or `AudioStreamPlayer2D`.

```terrane
from /streaky/godot import scene-node-2d, try-play-audio-stream

function start-audio; room scene-node-2d
    error = try-play-audio-stream; room, 'Music', 'res://audio/ambient.res'
    if error != none
        print; error.message
```

The asset is loaded as a Godot `AudioStream`. A successful call assigns the stream and starts from the beginning, replacing any current playback on that player, and returns `none`. Otherwise it returns a `resource-error`; inspect `kind` to tell an invalid target, missing asset, load failure, or wrong resource type apart. Failure to load or validate the asset leaves the player's existing stream intact. This operation does not create a player or add a bus. Author loops on the stream, mix routing and gain on the player, and the buses in the project. Playback follows the player's ordinary Godot process mode and tree lifetime.

Place music on its own non-positional player. Keep it outside the temporary emitter subtree: freeing a positional emitter stops that source without touching music. A one-shot emitter can connect its own `finished` signal to `queue_free` for normal cleanup and still be freed early when gameplay requires it.

## Signal Run

Each room owns a looping `Music` player routed to the `Music` bus; it continues while the room's game simulation is paused and stops when the room exits. A normal collection spawns `PickupChime` at the pickup's position, plays it through the `SFX` bus, and removes it when the 0.79-second chime finishes. Replaying the room starts a new music player and does not reuse the old one. The original synthesized telemetry bed and recovery chime are native `AudioStreamWAV` resources under `feedback/`; they require no editor import.

To verify actual signal on a server, run the staged project with `godot --headless --audio-driver Dummy` and a real-time `SceneTree` test driver. Add an `AudioEffectCapture` to `Music` and `SFX` via `AudioServer.add_bus_effect`, using `get_bus_index` to resolve each bus. Start the room and compare the peak absolute sample values returned by `get_buffer(get_frames_available())` (skip the read when no frames are available). `Music` should have nonzero samples before collection, while `SFX` should be silent. Trigger collection through movement, wait for nonzero `SFX` samples, then free `PickupChime` while it is still playing. Let the mixer drain queued samples, clear both capture buffers, and capture again: `Music` should still have nonzero samples and `SFX` should be silent. A `Master` capture can additionally check what reaches the output mix. Do not use a fixed-FPS game clock for this probe: the Dummy audio mixer runs in real time under normal headless operation.

Run the staged game's audio check with:

```sh
godot --headless --audio-driver Dummy --path .trn/game --script res://tests/audio.gd
```

## Native boundary

`rust/audio.rs` checks the live player and dispatches playback. The minimal gdext bindings omit the player and stream classes; the bridge shares the library's checked native resource loader instead of expanding the generated class list. The checked handle is used only for the call; the Godot player owns its assigned stream. No game assets or bus names are built into the library.
