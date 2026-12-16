//! Fixed-tick dispatch and event routing require GDExtension virtual hooks.
//! Keep engine-owned callbacks and the reentrant tick guard here. Movement
//! state and input rules live in `src/playable-physics.trn`.

use std::cell::RefCell;
use std::collections::HashMap;
use std::sync::Arc;

use godot::classes::notify::CanvasItemNotification;
use godot::classes::{Engine, INode2D, Input, InputEvent, Node2D};
use godot::global::Error;
use godot::prelude::*;

use crate::{PhysicsPosition2d, PlayerInputKey, PlayerMovement, SceneNode2d, scene_runtime};

type PlayerTick = Arc<dyn Fn(SceneNode2d, f64, PhysicsPosition2d) + Send + Sync>;

const JOY_CONNECTION_CHANGED: &str = "joy_connection_changed";

thread_local! {
    static BEHAVIORS: RefCell<HashMap<StringName, PlayerTick>> = RefCell::default();
}

pub(crate) fn register(name: String, tick: PlayerTick) {
    if !scene_runtime::scene_active() {
        eprintln!("TerranePlayerPhysics2D: registration requires the active Godot scene thread");
        return;
    }
    BEHAVIORS.with_borrow_mut(|behaviors| {
        behaviors.insert(StringName::from(name.as_str()), tick);
    });
}

pub(crate) fn end() {
    BEHAVIORS.with_borrow_mut(HashMap::clear);
}

#[derive(GodotClass)]
#[class(base = Node2D)]
struct TerranePlayerPhysics2D {
    base: Base<Node2D>,
    #[export]
    behavior: StringName,
    #[export]
    action_left: StringName,
    #[export]
    action_right: StringName,
    #[export]
    action_up: StringName,
    #[export]
    action_down: StringName,
    active: Option<ActivePlayer>,
}

struct ActivePlayer {
    body: i64,
    tick: PlayerTick,
    movement: PlayerMovement,
    joy_connection: Option<Callable>,
}

impl PlayerInputKey {
    // The minimal bindings omit InputEventKey. Preserve non-key handling if
    // either dynamic property is unavailable.
    pub(crate) fn from_event(event: &mut Gd<InputEvent>) -> Option<Self> {
        if !event.is_class("InputEventKey") {
            return None;
        }
        Some(Self {
            physical: event.try_call("get_physical_keycode", &[]).ok()?.try_to().ok()?,
            location: event.try_call("get_location", &[]).ok()?.try_to().ok()?,
        })
    }
}

impl TerranePlayerPhysics2D {
    fn bind(&self) -> Result<ActivePlayer, String> {
        let body = self
            .base()
            .get_parent()
            .filter(|node| node.is_class("PhysicsBody2D"))
            .ok_or("the parent must be a PhysicsBody2D")?;
        let tick = BEHAVIORS.with_borrow(|behaviors| behaviors.get(&self.behavior).cloned())
            .ok_or_else(|| format!("unregistered physics behavior `{}`", self.behavior))?;
        let mut input_map = Engine::singleton()
            .get_singleton("InputMap")
            .ok_or("InputMap is not available")?;
        let movement = PlayerMovement::terrane_construct(
            self.action_left.clone(),
            self.action_right.clone(),
            self.action_up.clone(),
            self.action_down.clone(),
        );
        if let Some(error) = crate::validate_player_actions(&movement, &mut input_map) {
            return Err(error);
        }
        let joy_connection = if crate::player_uses_input(&movement) {
            let callable = self.base().callable("_terrane_joy_connection_changed");
            if Input::singleton().connect(JOY_CONNECTION_CHANGED, &callable) != Error::OK {
                return Err("could not connect to Input.joy_connection_changed".into());
            }
            Some(callable)
        } else {
            None
        };
        Ok(ActivePlayer {
            body: body.instance_id().to_i64(),
            tick,
            movement,
            joy_connection,
        })
    }

    fn configure_processing(&mut self) {
        let enabled = self.active.is_some();
        let input = self.active.as_ref().is_some_and(|active| active.joy_connection.is_some());
        let mut base = self.base_mut();
        base.set_physics_process(enabled);
        base.set_process_input(input);
        base.set_process_unhandled_input(input);
    }
}

#[godot_api]
impl TerranePlayerPhysics2D {
    #[func]
    fn _terrane_joy_connection_changed(&mut self, device: i64, connected: bool) {
        if connected || !scene_runtime::scene_active() {
            return;
        }
        if let Some(active) = &mut self.active {
            crate::disconnect_player_joypad(&mut active.movement, device);
        }
    }
}

#[godot_api]
impl INode2D for TerranePlayerPhysics2D {
    fn init(base: Base<Node2D>) -> Self {
        Self {
            base,
            behavior: StringName::default(),
            action_left: StringName::default(),
            action_right: StringName::default(),
            action_up: StringName::default(),
            action_down: StringName::default(),
            active: None,
        }
    }

    fn enter_tree(&mut self) {
        if !scene_runtime::scene_active() {
            return;
        }
        if !godot::init::is_editor_hint() {
            match self.bind() {
                Ok(active) => self.active = Some(active),
                Err(err) => {
                    godot_error!("TerranePlayerPhysics2D: {err}");
                }
            }
        }
        self.configure_processing();
    }

    fn ready(&mut self) {
        if !scene_runtime::scene_active() {
            return;
        }
        // Godot detects overridden virtuals on first ready. Keep invalid
        // instances (and unused input hooks) disabled after this pass.
        self.configure_processing();
    }

    fn exit_tree(&mut self) {
        if let Some(connection) = self.active.take().and_then(|active| active.joy_connection) {
            Input::singleton().disconnect(JOY_CONNECTION_CHANGED, &connection);
        }
    }

    fn on_notification(&mut self, what: CanvasItemNotification) {
        use CanvasItemNotification as Notice;
        if !scene_runtime::scene_active() {
            return;
        }
        if what == Notice::POST_ENTER_TREE {
            let id = self.base().instance_id().to_i64();
            let _guard = self.base_mut();
            scene_runtime::keep_controller_on_scene_thread(id, "TerranePlayerPhysics2D");
        } else if what == Notice::EXIT_TREE {
            scene_runtime::controller_leaving_tree(self.base().instance_id().to_i64());
        }
        if matches!(
            what,
            Notice::PAUSED
                | Notice::DISABLED
                | Notice::WM_WINDOW_FOCUS_OUT
                | Notice::APPLICATION_FOCUS_OUT
        ) && let Some(active) = &mut self.active
        {
            crate::reset_player_input(&mut active.movement);
        }
    }

    fn input(&mut self, mut event: Gd<InputEvent>) {
        if !scene_runtime::scene_active() {
            return;
        }
        let Some(active) = &mut self.active else {
            return;
        };
        crate::release_player_input(&mut active.movement, &mut event);
    }

    fn unhandled_input(&mut self, mut event: Gd<InputEvent>) {
        if !scene_runtime::scene_active() {
            return;
        }
        let Some(active) = &mut self.active else {
            return;
        };
        crate::press_player_input(&mut active.movement, &mut event);
    }

    fn physics_process(&mut self, delta: f64) {
        if !scene_runtime::scene_active() {
            return;
        }
        let Some(active) = &self.active else {
            return;
        };
        let movement = crate::player_direction(&active.movement);
        let body = SceneNode2d { id: active.body };
        let tick = Arc::clone(&active.tick);
        // Game code may pause or change scenes synchronously, reentering this
        // extension through the notification/exit hooks while the tick runs.
        let _base = self.base_mut();
        tick(body, delta, movement);
    }
}
