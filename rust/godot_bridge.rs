#![allow(unsafe_code, reason = "Godot requires an unsafe ExtensionLibrary implementation")]

//! Godot extension entrypoint and physics dispatch. Terrane cannot yet generate
//! the `gdextension`, `GodotClass`, or `godot_api` registrations or their
//! lifecycle hooks. Remove this bridge once Terrane can declare those hooks
//! and register the extension and its physics class.

use std::cell::RefCell;
use std::collections::HashMap;
use std::sync::Arc;

use godot::classes::notify::CanvasItemNotification;
use godot::classes::{INode2D, Node2D, Object};
use godot::init::is_editor_hint;
use godot::prelude::*;

use crate::PhysicsPosition2d;
use crate::scene_runtime::{
    controller_leaving_tree, keep_controller_on_scene_thread, require_scene_thread, scene_active,
};

pub(crate) fn nonempty_name(name: &str) -> Option<StringName> {
    if name.is_empty() || name.contains('\0') {
        return None;
    }
    Some(if name.starts_with('\u{feff}') {
        StringName::from(&godot_text(name))
    } else {
        StringName::from(name)
    })
}

pub(crate) fn godot_text(text: &str) -> GString {
    // The engine's UTF-8 constructor treats a leading U+FEFF as a BOM.
    // Use its code-point constructor when this is part of the source text.
    if text.starts_with('\u{feff}') {
        GString::from(text.chars().collect::<Vec<_>>().as_slice())
    } else {
        GString::from(text)
    }
}

// Keep argument slices on the stack for classes omitted by minimal codegen.
// These conversions disappear when their typed methods are available.
pub(crate) fn invoke(object: &mut Object, method: &str, args: &[Variant]) -> Result<Variant, String> {
    object.try_call(method, args).map_err(|err| format!("{method}: {err}"))
}

pub(crate) fn read<T: FromGodot>(object: &mut Object, method: &str, args: &[Variant]) -> Result<T, String> {
    invoke(object, method, args)?
        .try_to::<T>()
        .map_err(|err| format!("{method} returned an unexpected value: {err}"))
}

type PhysicsTick = Arc<dyn Fn(PhysicsPosition2d, f64) -> PhysicsPosition2d + Send + Sync>;

// Registration and resolution happen on the scene thread. After ready, the node
// owns its chosen callback share; no registry lookup occurs on physics ticks.
thread_local! {
    static PHYSICS_BEHAVIORS: RefCell<HashMap<StringName, PhysicsTick>> = RefCell::default();
}

pub(crate) fn register_physics_2d(name: String, tick: PhysicsTick) {
    if let Err(error) = require_scene_thread() {
        eprintln!("TerranePhysicsNode2D: cannot register physics behavior `{name}`: {error}");
        return;
    }
    PHYSICS_BEHAVIORS.with_borrow_mut(|behaviors| {
        behaviors.insert(StringName::from(name.as_str()), tick);
    });
}

struct TerraneGodotExtension;

#[gdextension(entry_symbol = terrane_godot_init)]
// SAFETY: The godot-rust macro supplies the ABI entrypoint. These hooks only
// register callbacks during game startup and drop the registry on scene teardown.
unsafe impl ExtensionLibrary for TerraneGodotExtension {
    fn on_stage_init(stage: InitStage) {
        if stage == InitStage::Scene && !is_editor_hint() {
            crate::scene_runtime::begin();
            #[cfg(target_os = "linux")]
            if crate::embedded_host::initialize_behaviors() {
                return;
            }
            initialize_consumer();
        }
    }

    fn on_stage_deinit(stage: InitStage) {
        if stage == InitStage::Scene && !is_editor_hint() {
            crate::editor_behaviors::end();
            crate::playable_physics::end();
            crate::playable_ui::end();
            crate::spatial::end();
            crate::scene_runtime::end();
            PHYSICS_BEHAVIORS.with_borrow_mut(HashMap::clear);
        }
    }
}

#[cfg(target_os = "linux")]
pub(crate) const EMBEDDED_ENTRYPOINT: godot::sys::GDExtensionInitializationFunction =
    Some(terrane_godot_init);

fn initialize_consumer() {
    // Terrane emits `main` at the crate root for the consuming application.
    // This inner glob finds the generated main when present. A standalone
    // library check has no application main and cannot load in Godot.
    #[allow(dead_code, reason = "a consumer's crate-root main takes precedence")]
    fn main() {
        panic!("the Godot extension requires a Terrane dynamic-library application");
    }
    {
        #[allow(unused_imports, reason = "a standalone library check has no main")]
        use crate::*;
        main();
    }
}

#[derive(GodotClass)]
#[class(base = Node2D)]
struct TerranePhysicsNode2D {
    base: Base<Node2D>,
    #[export]
    behavior: StringName,
    tick: Option<PhysicsTick>,
}

#[godot_api]
impl INode2D for TerranePhysicsNode2D {
    fn init(base: Base<Node2D>) -> Self {
        Self {
            base,
            behavior: StringName::default(),
            tick: None,
        }
    }

    fn on_notification(&mut self, what: CanvasItemNotification) {
        if !scene_active() {
            return;
        }
        if what == CanvasItemNotification::POST_ENTER_TREE {
            let id = self.base().instance_id().to_i64();
            let _guard = self.base_mut();
            keep_controller_on_scene_thread(id, "TerranePhysicsNode2D");
        } else if what == CanvasItemNotification::EXIT_TREE {
            controller_leaving_tree(self.base().instance_id().to_i64());
        }
    }

    fn ready(&mut self) {
        if !scene_active() {
            return;
        }
        self.tick = PHYSICS_BEHAVIORS.with_borrow(|behaviors| behaviors.get(&self.behavior).cloned());
        let bound = self.tick.is_some();
        if !bound {
            godot_error!(
                "TerranePhysicsNode2D: unregistered physics behavior `{}`",
                self.behavior
            );
        }
        self.base_mut().set_physics_process(bound);
    }

    fn physics_process(&mut self, delta: f64) {
        if !scene_active() {
            return;
        }
        let Some(tick) = &self.tick else {
            return;
        };
        // `base()`/`base_mut()` lend Godot's engine base from the registered
        // class. Terrane handles position I/O on those scoped node borrows.
        let position = crate::read_physics_position(&self.base());
        let next = tick(position, delta);
        crate::write_physics_position(&mut self.base_mut(), next);
    }
}
