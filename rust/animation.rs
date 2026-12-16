//! Receiver-linked finish delivery and player-owned playback metadata.

use std::sync::Arc;

use godot::classes::Node;
use godot::prelude::*;

use crate::scene_runtime::is_dying;
use crate::scene_signals::{link_variant, linked_serial};

type EndHook = Arc<dyn Fn(bool) + Send + Sync>;

pub(crate) const FINISHED: &str = "animation_finished";
// Private editor-hidden metadata: the player owns the connection and its
// pending callback, without a separate registry to clean up on scene exit.
pub(crate) const PLAYBACK: &str = "_terrane_animation_playback";

pub(crate) fn finish_observer(
    owner: i64,
    player: &Gd<Node>,
    name: StringName,
    on_end: EndHook,
) -> Callable {
    let id = player.instance_id();
    link_variant(owner, move |serial, payload| {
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
    })
}

fn playback(player: &Node) -> Option<Callable> {
    if player.has_meta(PLAYBACK) {
        player.get_meta(PLAYBACK).try_to::<Callable>().ok()
    } else {
        None
    }
}

pub(crate) fn take_playback(player: &mut Node) -> Option<Callable> {
    let previous = playback(player)?;
    disconnect(player, &previous);
    Some(previous)
}

fn disconnect(player: &mut Node, observer: &Callable) {
    player.remove_meta(PLAYBACK);
    player.disconnect(FINISHED, observer);
}
