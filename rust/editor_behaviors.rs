//! The Inspector properties, method, and signal need Godot class registration.
//! Remove this bridge when Terrane can generate that registration and marshal
//! source callbacks with no live node or registry borrow across dispatch.

use std::cell::RefCell;
use std::collections::{HashMap, hash_map::Entry};
use std::sync::Arc;

use godot::classes::Node2D;
use godot::prelude::*;

use crate::godot_bridge::{godot_text, nonempty_name};
use crate::scene_runtime::{require_scene_thread, scene_active};

type Behavior = Arc<dyn Fn(String) -> String + Send + Sync>;

thread_local! {
    static BEHAVIORS: RefCell<HashMap<StringName, Behavior>> = RefCell::default();
}

pub(crate) fn register(key: &str, callback: Behavior) -> bool {
    if require_scene_thread().is_err() {
        return false;
    }
    let Some(key) = nonempty_name(key) else {
        return false;
    };
    BEHAVIORS.with_borrow_mut(|behaviors| match behaviors.entry(key) {
        Entry::Occupied(_) => Some(callback),
        Entry::Vacant(entry) => {
            entry.insert(callback);
            None
        }
    })
    .is_none()
}

pub(crate) fn end() {
    drop(BEHAVIORS.with_borrow_mut(std::mem::take));
}

#[derive(GodotClass)]
#[class(init, tool, base = Node2D)]
struct TerraneBehavior2D {
    _base: Base<Node2D>,
    #[export]
    behavior: StringName,
    #[export]
    value: GString,
}

#[godot_api]
impl TerraneBehavior2D {
    #[signal]
    fn activated(result: GString);

    #[func(gd_self)]
    // The tool class exposes Inspector state in the editor, not gameplay.
    fn activate(node: Gd<Self>) {
        if !scene_active() || !node.is_inside_tree() || !node.is_node_ready() {
            return;
        }
        // Snapshot the configuration and keep the callback alive without
        // holding either borrow across game code or synchronous signal delivery.
        let (callback, value) = {
            let state = node.bind();
            let callback = BEHAVIORS.with_borrow(|behaviors| behaviors.get(&state.behavior).cloned());
            let Some(callback) = callback else {
                let key = state.behavior.clone();
                drop(state);
                godot_error!("TerraneBehavior2D: unregistered editor behavior `{key}`");
                return;
            };
            (callback, state.value.to_string())
        };
        let result = callback(value);
        if result.contains('\0') {
            godot_error!("TerraneBehavior2D: behavior returned text containing NUL");
            return;
        }
        if node.is_instance_valid() {
            node.signals().activated().emit(&godot_text(&result));
        }
    }
}
