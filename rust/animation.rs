//! The build-cost profile omits AnimationPlayer. Typed playback alone won't
//! replace the receiver-linked finish observer; see the `animation` row in
//! [adapter removal criteria](../docs/coverage.md#when-to-remove-the-remaining-adapters).

use std::sync::Arc;

use godot::classes::Node;
use godot::global::Error;
use godot::prelude::*;

use crate::scene_runtime::{is_dying, resolve_descendant};
use crate::scene_signals::{link_variant, linked_serial};

type EndHook = Arc<dyn Fn(bool) + Send + Sync>;

const FINISHED: &str = "animation_finished";
// Private editor-hidden metadata: the player owns the connection and its
// pending callback, without a separate registry to clean up on scene exit.
const PLAYBACK: &str = "_terrane_animation_playback";

pub(crate) fn play(owner: i64, path: &str, clip: &str, on_end: EndHook) -> Result<(), String> {
    let mut player = player_at(owner, path)?;
    if clip.is_empty() || clip.contains('\0') {
        return Err("an animation clip name must be nonempty and contain no NUL".into());
    }
    let name = StringName::from(clip);
    let name_arg = name.to_variant();
    if !player.call("has_animation", std::slice::from_ref(&name_arg)).to::<bool>() {
        return Err(format!("AnimationPlayer '{path}' has no clip '{clip}'"));
    }

    let id = player.instance_id();
    let observer = link_variant(owner, move |serial, payload| {
        let Ok(mut player) = Gd::<Node>::try_from_instance_id(id) else {
            return;
        };
        if is_dying(&player) {
            return;
        }
        if let Ok(finished) = payload.try_to::<bool>() {
            on_end(finished);
        } else if payload.try_to::<StringName>().is_ok_and(|ended| ended == name)
            && let Some(current) = playback(&player)
            && linked_serial(&current) == Some(serial)
        {
            // Claim the finish synchronously: a later replacement must not
            // report interruption while this delivery is waiting for idle.
            disconnect(&mut player, &current);
            // Do not reenter the mixer from inside animation_finished.
            current.call_deferred(&[true.to_variant()]);
        }
    });
    if player.connect(FINISHED, &observer) != Error::OK {
        return Err(format!("could not connect to AnimationPlayer '{path}'"));
    }

    let previous = take_playback(&mut player);
    // Godot's play(same_clip) can keep the old position. Reset playback but
    // leave the last visual state intact until the replacement's first frame.
    player.call("stop", &[true.to_variant()]);
    player.set_meta(PLAYBACK, &observer.to_variant());
    player.call("play", &[name_arg]);
    if let Some(previous) = previous {
        previous.call_deferred(&[false.to_variant()]);
    }
    Ok(())
}

pub(crate) fn stop(owner: i64, path: &str) -> Result<bool, String> {
    let mut player = player_at(owner, path)?;
    let Some(previous) = take_playback(&mut player) else {
        return Ok(false);
    };
    player.call("stop", &[true.to_variant()]);
    previous.call_deferred(&[false.to_variant()]);
    Ok(true)
}

fn playback(player: &Node) -> Option<Callable> {
    if player.has_meta(PLAYBACK) {
        player.get_meta(PLAYBACK).try_to::<Callable>().ok()
    } else {
        None
    }
}

fn take_playback(player: &mut Node) -> Option<Callable> {
    let previous = playback(player)?;
    disconnect(player, &previous);
    Some(previous)
}

fn disconnect(player: &mut Node, observer: &Callable) {
    player.remove_meta(PLAYBACK);
    player.disconnect(FINISHED, observer);
}

fn player_at(owner: i64, path: &str) -> Result<Gd<Node>, String> {
    let node = resolve_descendant(owner, path)?;
    if !node.is_class("AnimationPlayer") {
        return Err(format!("node at '{path}' is not an AnimationPlayer"));
    }
    if !node.is_inside_tree() {
        return Err(format!("AnimationPlayer '{path}' is detached"));
    }
    Ok(node)
}
