//! Fixed-tick dispatch and event routing require GDExtension virtual hooks.
//! The build-cost profile omits body, collision and overlap calls. Typed access
//! can replace those independently of the virtual hooks; see `playable_physics` in
//! [adapter removal criteria](../docs/coverage.md#when-to-remove-the-remaining-adapters).

use std::cell::RefCell;
use std::collections::HashMap;
use std::sync::Arc;

use godot::classes::notify::CanvasItemNotification;
use godot::classes::{Engine, INode2D, Input, InputEvent, Node2D, RefCounted};
use godot::global::Error;
use godot::prelude::*;

use crate::{PhysicsPosition2d, SceneNode2d, scene_runtime};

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
    joy_connection: Option<Callable>,
}

struct MovementAction {
    name: StringName,
    // Keep each accepted source separately. Releasing one key must not cancel
    // another key (or controller) still holding down the same action.
    sources: Vec<HeldSource>,
}

struct HeldSource {
    event: Gd<InputEvent>,
    key: Option<KeySource>,
    strength: f32,
}

#[derive(Clone, Copy)]
struct KeySource {
    physical: i64,
    location: i64,
}

impl KeySource {
    // Godot's KEY_LOCATION_UNSPECIFIED, exposed by the dynamic getter as an integer.
    const UNSPECIFIED_LOCATION: i64 = 0;

    fn from_event(event: &mut Gd<InputEvent>) -> Option<Self> {
        if !event.is_class("InputEventKey") {
            return None;
        }
        Some(Self {
            physical: event.try_call("get_physical_keycode", &[]).ok()?.try_to().ok()?,
            location: event.try_call("get_location", &[]).ok()?.try_to().ok()?,
        })
    }
}

impl ActivePlayer {
    fn release_key(&mut self, event: &Gd<InputEvent>, key: &KeySource) {
        if key.location != KeySource::UNSPECIFIED_LOCATION {
            let mut matched = false;
            for action in &mut self.actions {
                action.sources.retain(|held| {
                    let exact = held.matches(event, Some(key));
                    matched |= exact;
                    !exact
                });
            }
            if matched {
                return;
            }
        }

        // One key may hold several actions. Check all of them before releasing
        // anything, counting the same source only once.
        let mut candidate: Option<&HeldSource> = None;
        for held in self.actions.iter().flat_map(|action| &action.sources) {
            if !held.matches_key_release(event, key) {
                continue;
            }
            if let Some(previous) = candidate
                && !held.matches(&previous.event, previous.key.as_ref())
            {
                return;
            }
            // Keep the physical identity if any report supplied it so a
            // logical-only report cannot equate two distinct physical keys.
            if candidate.is_none_or(|previous| previous.key.is_some_and(|key| key.physical == 0)) {
                candidate = Some(held);
            }
        }
        if candidate.is_some() {
            for action in &mut self.actions {
                action.sources.retain(|held| !held.matches_key_release(event, key));
            }
        }
    }
}

impl HeldSource {
    fn matches(&self, event: &Gd<InputEvent>, key: Option<&KeySource>) -> bool {
        self.key.map(|key| key.location) == key.map(|key| key.location)
            && self.matches_identity(event, key)
    }

    fn matches_key_release(&self, event: &Gd<InputEvent>, key: &KeySource) -> bool {
        self.key.is_some_and(|held| {
            (held.location == KeySource::UNSPECIFIED_LOCATION
                || key.location == KeySource::UNSPECIFIED_LOCATION)
                && self.matches_identity(event, Some(key))
        })
    }

    fn matches_identity(&self, event: &Gd<InputEvent>, key: Option<&KeySource>) -> bool {
        if self.event.get_device() != event.get_device() {
            return false;
        }
        if let (Some(held), Some(incoming)) = (&self.key, key) {
            // Prefer the physical identity over a layout-dependent keycode.
            if held.physical != 0 && incoming.physical != 0 {
                return held.physical == incoming.physical;
            }
        }
        self.event.is_match_ex(event).exact_match(false).done()
            // InputEventAction can match physical events asymmetrically.
            && event.is_match_ex(&self.event).exact_match(false).done()
    }
}

impl MovementAction {
    fn release(&mut self, event: &Gd<InputEvent>, key: Option<&KeySource>, canceled: bool) {
        if !self.sources.is_empty() && (canceled || event.get_action_strength(&self.name) == 0.0) {
            self.sources.retain(|held| !held.matches(event, key));
        }
    }

    fn press(&mut self, event: &Gd<InputEvent>, key: Option<&KeySource>) {
        if self.name.is_empty() {
            return;
        }
        let strength = event.get_action_strength(&self.name);
        if strength > 0.0 {
            if let Some(held) = self.sources.iter_mut().find(|held| held.matches(event, key)) {
                held.strength = strength;
            } else {
                self.sources.push(HeldSource {
                    event: event.clone(),
                    key: key.copied(),
                    strength,
                });
            }
        }
    }

    fn strength(&self) -> f64 {
        f64::from(
            self.sources
                .iter()
                .map(|held| held.strength)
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
        let joy_connection = if actions.iter().any(|action| !action.is_empty()) {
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
            actions: actions.map(|name| MovementAction {
                name: name.clone(),
                sources: Vec::new(),
            }),
            joy_connection,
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
impl TerranePlayerPhysics2D {
    #[func]
    fn _terrane_joy_connection_changed(&mut self, device: i64, connected: bool) {
        if connected || !scene_runtime::scene_active() {
            return;
        }
        if let Some(active) = &mut self.active {
            for action in &mut active.actions {
                action.sources.retain(|held| {
                    i64::from(held.event.get_device()) != device
                        || !(held.event.is_class("InputEventJoypadButton")
                            || held.event.is_class("InputEventJoypadMotion"))
                });
            }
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
            for action in &mut active.actions {
                action.sources.clear();
            }
        }
    }

    fn input(&mut self, mut event: Gd<InputEvent>) {
        if !scene_runtime::scene_active() {
            return;
        }
        let Some(active) = &mut self.active else {
            return;
        };
        // End a held action even if its release is about to be consumed by GUI.
        if active.actions.iter().all(|action| action.sources.is_empty()) {
            return;
        }
        let key = KeySource::from_event(&mut event);
        let canceled = event.is_canceled();
        if let Some(key) = &key
            && (canceled || !event.is_pressed())
        {
            active.release_key(&event, key);
            return;
        }
        for action in &mut active.actions {
            action.release(&event, key.as_ref(), canceled);
        }
    }

    fn unhandled_input(&mut self, mut event: Gd<InputEvent>) {
        if !scene_runtime::scene_active() {
            return;
        }
        let Some(active) = &mut self.active else {
            return;
        };
        if !event.is_echo() && !event.is_canceled() {
            let key = KeySource::from_event(&mut event);
            for action in &mut active.actions {
                action.press(&event, key.as_ref());
            }
        }
    }

    fn physics_process(&mut self, delta: f64) {
        if !scene_runtime::scene_active() {
            return;
        }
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
