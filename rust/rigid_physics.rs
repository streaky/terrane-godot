//! Physics state is borrowed, never retained past the fixed-step callback. In
//! Godot 4.7 `Main::iteration` syncs PhysicsServer3D before scene physics
//! processing and steps it afterward. Both bundled backends allow direct-space
//! and direct-body access in that synchronized window, including threaded mode.
//! The completed step defines the hit and its point velocity; an AnimatableBody3D
//! transform submitted in this callback supplies a target for the upcoming step.
//!
//! The minimal godot-rust profile omits RigidBody3D, the world/direct-state
//! classes and ray query parameters. Replace the checked dynamic calls when
//! those can be projected. Terrane owns the live-tree and fixed-step checks.

use std::cell::Cell;

use godot::classes::Engine;
use godot::prelude::*;

thread_local! {
    static FIXED_STEP: Cell<bool> = const { Cell::new(false) };
}

pub(crate) struct FixedStep(bool);

pub(crate) fn enter_fixed_step() -> FixedStep {
    FixedStep(FIXED_STEP.replace(Engine::singleton().is_in_physics_frame()))
}

impl Drop for FixedStep {
    fn drop(&mut self) {
        FIXED_STEP.set(self.0);
    }
}

pub(crate) fn in_fixed_step() -> bool {
    FIXED_STEP.get()
}

pub(crate) fn ray_field<T: FromGodot>(hit: &VarDictionary, name: &str) -> Result<T, String> {
    hit.get(name)
        .and_then(|value| value.try_to().ok())
        .ok_or_else(|| format!("Godot ray hit did not return a valid {name}"))
}
