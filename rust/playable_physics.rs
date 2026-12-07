//! Fixed-tick dispatch and event routing require GDExtension virtual hooks.
//! The minimal bindings also omit PhysicsBody2D, Area2D and KinematicCollision2D;
//! check the engine classes and call those methods without full code generation.

use std::cell::RefCell;
use std::collections::HashMap;
use std::sync::Arc;

use godot::classes::notify::CanvasItemNotification;
use godot::classes::{Engine, INode2D, InputEvent, Node2D, RefCounted};
use godot::prelude::*;

use crate::{PhysicsPosition2d, SceneNode2d, scene_runtime};

type PlayerTick = Arc<dyn Fn(SceneNode2d, f64, PhysicsPosition2d) + Send + Sync>;

thread_local! {
    static BEHAVIORS: RefCell<HashMap<StringName, PlayerTick>> = RefCell::default();
}

pub(crate) fn register(name: String, tick: PlayerTick) {
    BEHAVIORS.with_borrow_mut(|behaviors| {
        behaviors.insert(StringName::from(name.as_str()), tick);
    });
}

pub(crate) fn end() {
    BEHAVIORS.with_borrow_mut(HashMap::clear);
}

pub(crate) fn move_and_collide(id: i64, motion: Vector2) -> Result<Option<i64>, String> {
    let mut body = scene_runtime::resolve(id)?;
    if !body.is_class("PhysicsBody2D") {
        return Err(format!("Node2D {id} is not a PhysicsBody2D"));
    }
    if !body.is_inside_tree() {
        return Err(format!("PhysicsBody2D {id} is not in the scene tree"));
    }
    let collision = body
        .try_call("move_and_collide", &[motion.to_variant()])
        .map_err(|err| format!("move_and_collide on PhysicsBody2D {id}: {err}"))?;
    if collision.is_nil() {
        return Ok(None);
    }
    let mut collision = collision
        .try_to::<Gd<RefCounted>>()
        .map_err(|err| format!("move_and_collide did not return a collision object: {err}"))?;
    let collider = collision
        .try_call("get_collider", &[])
        .map_err(|err| format!("get_collider on KinematicCollision2D: {err}"))?;
    Ok(collider
        .try_to::<Gd<Node2D>>()
        .ok()
        .map(|node| node.instance_id().to_i64()))
}

pub(crate) fn area_overlaps_body(area_id: i64, body_id: i64) -> Result<bool, String> {
    let mut area = scene_runtime::resolve(area_id)?;
    if !area.is_class("Area2D") {
        return Err(format!("Node2D {area_id} is not an Area2D"));
    }
    let body = scene_runtime::resolve(body_id)?;
    if !body.is_class("PhysicsBody2D") {
        return Err(format!("Node2D {body_id} is not a PhysicsBody2D"));
    }
    area.try_call("overlaps_body", &[body.to_variant()])
        .map_err(|err| format!("overlaps_body on Area2D {area_id}: {err}"))?
        .try_to::<bool>()
        .map_err(|err| format!("overlaps_body did not return a bool: {err}"))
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
    actions: [MovementAction; 4],
}

struct MovementAction {
    name: StringName,
    // Keep each accepted source separately. Releasing one key must not cancel
    // another key (or controller) still holding down the same action.
    sources: Vec<(Gd<InputEvent>, f32)>,
}

impl MovementAction {
    fn is_same_source(held: &Gd<InputEvent>, event: &Gd<InputEvent>) -> bool {
        held.get_device() == event.get_device()
            && held.is_match_ex(event).exact_match(false).done()
            // InputEventAction can match physical events asymmetrically.
            && event.is_match_ex(held).exact_match(false).done()
    }

    fn release(&mut self, event: &Gd<InputEvent>, canceled: bool) {
        if !self.sources.is_empty() && (canceled || event.get_action_strength(&self.name) == 0.0) {
            self.sources.retain(|(held, _)| !Self::is_same_source(held, event));
        }
    }

    fn press(&mut self, event: &Gd<InputEvent>) {
        if self.name.is_empty() {
            return;
        }
        let strength = event.get_action_strength(&self.name);
        if strength > 0.0 {
            if let Some((_, previous)) = self
                .sources
                .iter_mut()
                .find(|(held, _)| Self::is_same_source(held, event))
            {
                *previous = strength;
            } else {
                self.sources.push((event.clone(), strength));
            }
        }
    }

    fn strength(&self) -> f64 {
        f64::from(
            self.sources
                .iter()
                .map(|(_, strength)| *strength)
                .fold(0.0, f32::max),
        )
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
        let actions = [&self.action_left, &self.action_right, &self.action_up, &self.action_down];
        for action in actions {
            if action.is_empty() {
                continue;
            }
            let found = input_map
                .try_call("has_action", &[action.to_variant()])
                .map_err(|err| format!("InputMap.has_action: {err}"))?
                .try_to::<bool>()
                .map_err(|err| format!("InputMap.has_action did not return a bool: {err}"))?;
            if !found {
                return Err(format!("unregistered input action `{action}`"));
            }
        }
        Ok(ActivePlayer {
            body: body.instance_id().to_i64(),
            tick,
            actions: actions.map(|name| MovementAction {
                name: name.clone(),
                sources: Vec::new(),
            }),
        })
    }

    fn configure_processing(&mut self) {
        let enabled = self.active.is_some();
        let input = self.active.as_ref().is_some_and(|active| {
            active.actions.iter().any(|action| !action.name.is_empty())
        });
        let mut base = self.base_mut();
        base.set_physics_process(enabled);
        base.set_process_input(input);
        base.set_process_unhandled_input(input);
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
        // Godot detects overridden virtuals on first ready. Keep invalid
        // instances (and unused input hooks) disabled after this pass.
        self.configure_processing();
    }

    fn exit_tree(&mut self) {
        self.active = None;
    }

    fn on_notification(&mut self, what: CanvasItemNotification) {
        use CanvasItemNotification as Notice;
        if matches!(
            what,
            Notice::PAUSED
                | Notice::DISABLED
                | Notice::WM_WINDOW_FOCUS_OUT
                | Notice::APPLICATION_FOCUS_OUT
        ) && let Some(active) = &mut self.active
        {
            for action in &mut active.actions {
                action.sources.clear();
            }
        }
    }

    fn input(&mut self, event: Gd<InputEvent>) {
        let Some(active) = &mut self.active else {
            return;
        };
        // End a held action even if its release is about to be consumed by GUI.
        let canceled = event.is_canceled();
        for action in &mut active.actions {
            action.release(&event, canceled);
        }
    }

    fn unhandled_input(&mut self, event: Gd<InputEvent>) {
        let Some(active) = &mut self.active else {
            return;
        };
        if !event.is_echo() && !event.is_canceled() {
            for action in &mut active.actions {
                action.press(&event);
            }
        }
    }

    fn physics_process(&mut self, delta: f64) {
        let Some(active) = &self.active else {
            return;
        };
        let [left, right, up, down] = active.actions.each_ref().map(MovementAction::strength);
        let x = right - left;
        let y = down - up;
        let length_squared = x * x + y * y;
        let movement = if length_squared > 1.0 {
            let scale = length_squared.sqrt().recip();
            PhysicsPosition2d { x: x * scale, y: y * scale }
        } else {
            PhysicsPosition2d { x, y }
        };
        let body = SceneNode2d { id: active.body };
        let tick = Arc::clone(&active.tick);
        // Game code may pause or change scenes synchronously, reentering this
        // extension through the notification/exit hooks while the tick runs.
        let _base = self.base_mut();
        tick(body, delta, movement);
    }
}
