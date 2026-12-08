//! The build-cost profile omits the stream and player classes. Typed playback
//! must still revalidate the target after scene callbacks; see `audio` in
//! [adapter removal criteria](../docs/coverage.md#when-to-remove-the-remaining-adapters).

use godot::classes::Node;
use godot::prelude::*;

use crate::materials::{ResourceLoadError, load_typed_resource};
use crate::scene_runtime::{live_descendant, resolve, resolve_descendant};

pub(crate) fn play(owner: i64, player_path: &str, stream_path: &str) -> Result<(), ResourceLoadError> {
    let invalid_target = |detail: &str| {
        ResourceLoadError::invalid_target(
            stream_path,
            "AudioStream",
            format_args!("audio player '{player_path}': {detail}"),
        )
    };
    let player: Gd<Node> = if player_path == "." {
        resolve(owner).map_err(|detail| invalid_target(&detail))?.upcast()
    } else {
        resolve_descendant(owner, player_path).map_err(|detail| invalid_target(&detail))?
    };
    if !player.is_class("AudioStreamPlayer") && !player.is_class("AudioStreamPlayer2D") {
        return Err(invalid_target("expected AudioStreamPlayer or AudioStreamPlayer2D"));
    }
    if !player.is_inside_tree() {
        return Err(invalid_target("not inside the scene tree"));
    }
    let id = player.instance_id().to_i64();
    drop(player);
    let original_player = || {
        let root = resolve(owner).map_err(|detail| invalid_target(&detail))?;
        let player: Gd<Node> = if player_path == "." {
            root.upcast()
        } else {
            live_descendant(&root, id).ok_or_else(|| {
                invalid_target("the original player is stale or no longer a descendant")
            })?
        };
        if !player.is_inside_tree() {
            return Err(invalid_target("not inside the scene tree"));
        }
        Ok(player)
    };

    // Loading, assigning, and playing can all execute resource script code.
    let stream = load_typed_resource(stream_path, "AudioStream")?;
    original_player()?
        .try_call("set_stream", &[stream.to_variant()])
        .map_err(|error| invalid_target(&format!("could not assign the stream: {error}")))?;
    drop(stream);
    original_player()?
        .try_call("play", &[])
        .map_err(|error| invalid_target(&format!("could not request playback: {error}")))?;
    original_player()?;
    Ok(())
}
