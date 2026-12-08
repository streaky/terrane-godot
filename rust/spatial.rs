//! Scene-thread-checked Node3D handles, tree mutation, and lifecycle dispatch.
//! Remove the native boundary once Terrane can project typed Gd resolution,
//! register Godot classes with virtuals, and retain scene-local callbacks.

use std::cell::RefCell;
use std::collections::HashMap;
use std::collections::hash_map::Entry;
use std::rc::Rc;
use std::sync::Arc;

use godot::classes::notify::Node3DNotification;
use godot::classes::{INode3D, Node, Node3D};
use godot::prelude::*;

use crate::SceneNode3d;
use crate::scene_runtime::{
    controller_leaving_tree, find, find_descendant, instantiate_under, is_dying,
    keep_controller_on_scene_thread, require_scene_thread, scene_active,
};

type ReadyHook = Arc<dyn Fn(SceneNode3d) + Send + Sync>;
type PhysicsHook = Arc<dyn Fn(SceneNode3d, f64) + Send + Sync>;

#[derive(Default)]
struct Hooks {
    ready: HashMap<StringName, ReadyHook>,
    physics: HashMap<StringName, Rc<Vec<PhysicsHook>>>,
}

thread_local! {
    static HOOKS: RefCell<Hooks> = RefCell::default();
}

fn registration_key(name: &str) -> Option<StringName> {
    require_scene_thread().ok()?;
    (!name.is_empty() && !name.contains('\0')).then(|| StringName::from(name))
}

pub(crate) fn register_ready(name: &str, callback: ReadyHook) -> bool {
    let Some(key) = registration_key(name) else {
        return false;
    };
    HOOKS.with_borrow_mut(|hooks| match hooks.ready.entry(key) {
        Entry::Vacant(entry) => {
            entry.insert(callback);
            true
        }
        Entry::Occupied(_) => false,
    })
}

pub(crate) fn register_physics(name: &str, callback: PhysicsHook) -> bool {
    let Some(key) = registration_key(name) else {
        return false;
    };
    HOOKS.with_borrow_mut(|hooks| {
        Rc::make_mut(hooks.physics.entry(key).or_default()).push(callback);
    });
    true
}

pub(crate) fn end() {
    HOOKS.with(|hooks| drop(hooks.take()));
}

#[derive(GodotClass)]
#[class(base = Node3D, init)]
struct TerraneSpatialController {
    base: Base<Node3D>,
    #[export]
    ready_key: StringName,
    #[export]
    physics_key: StringName,
    physics: Option<Rc<Vec<PhysicsHook>>>,
}

#[godot_api]
impl INode3D for TerraneSpatialController {
    fn on_notification(&mut self, what: Node3DNotification) {
        if !scene_active() {
            return;
        }
        if what == Node3DNotification::POST_ENTER_TREE {
            let id = self.base().instance_id().to_i64();
            let _guard = self.base_mut();
            keep_controller_on_scene_thread(id, "TerraneSpatialController");
        } else if what == Node3DNotification::EXIT_TREE {
            controller_leaving_tree(self.base().instance_id().to_i64());
        }
    }

    fn ready(&mut self) {
        if !scene_active() {
            return;
        }
        let (ready, physics) = HOOKS.with_borrow(|hooks| {
            (
                hooks.ready.get(&self.ready_key).cloned(),
                hooks.physics.get(&self.physics_key).cloned(),
            )
        });
        if ready.is_none() && !self.ready_key.is_empty() {
            godot_error!("TerraneSpatialController: unregistered ready key `{}`", self.ready_key);
        }
        if physics.is_none() && !self.physics_key.is_empty() {
            godot_error!("TerraneSpatialController: unregistered physics key `{}`", self.physics_key);
        }
        self.physics = physics;
        let has_physics = self.physics.is_some();
        self.base_mut().set_physics_process(has_physics);
        if let Some(ready) = ready {
            let id = self.base().instance_id().to_i64();
            // Permit native calls made through the callback's handle to reenter Godot.
            let _guard = self.base_mut();
            ready(SceneNode3d { id });
        }
    }

    fn physics_process(&mut self, delta: f64) {
        if !scene_active() {
            return;
        }
        let Some(physics) = self.physics.clone() else {
            return;
        };
        let id = self.base().instance_id().to_i64();
        let _guard = self.base_mut();
        let _step = crate::rigid_physics::enter_fixed_step();
        for tick in physics.iter() {
            if !is_live(id) {
                break;
            }
            tick(SceneNode3d { id }, delta);
        }
    }
}

pub(crate) fn is_live(id: i64) -> bool {
    require_scene_thread().is_ok() && live_node(id).is_some()
}

fn live_node(id: i64) -> Option<Gd<Node3D>> {
    find::<Node3D>(id).filter(|node| !is_dying(node))
}

pub(crate) fn resolve(id: i64) -> Result<Gd<Node3D>, String> {
    require_scene_thread()?;
    live_node(id).ok_or_else(|| format!("Node3D {id} is stale or queued for deletion"))
}

pub(crate) fn resolve_in_tree(id: i64) -> Result<Gd<Node3D>, String> {
    let node = resolve(id)?;
    if node.is_inside_tree() {
        Ok(node)
    } else {
        Err(format!("Node3D {id} is not in the scene tree"))
    }
}

pub(crate) fn resolve_descendant(owner: i64, path: &str) -> Result<Gd<Node>, String> {
    let owner = resolve(owner)?;
    find_descendant(&owner, path)?
        .ok_or_else(|| format!("descendant '{path}' is missing or queued for deletion"))
}

pub(crate) fn child(owner: i64, path: &str) -> Result<Option<i64>, String> {
    let owner = resolve(owner)?;
    let Some(node) = find_descendant(&owner, path)? else {
        return Ok(None);
    };
    if !node.is_dynamic_class_of::<Node3D>() {
        return Err(format!("child '{path}' is not a Node3D"));
    }
    Ok(Some(node.instance_id().to_i64()))
}

pub(crate) fn instantiate(packed_id: i64, parent_id: i64) -> Result<i64, String> {
    instantiate_under::<Node3D>(packed_id, resolve(parent_id)?.upcast())
}

pub(crate) fn reparent(id: i64, parent_id: i64, keep_world: bool) -> Result<(), String> {
    let mut node = resolve_in_tree(id)?;
    let parent = resolve_in_tree(parent_id)?;
    if id == parent_id || node.is_ancestor_of(&parent) {
        return Err("a node cannot be reparented under itself or one of its descendants".into());
    }
    let current = node.get_parent().ok_or("the Node3D has no parent")?;
    let target = parent.instance_id();
    if current.instance_id() == target {
        return Ok(());
    }
    node.reparent_ex(&parent).keep_global_transform(keep_world).done();
    if !node.is_instance_valid() || node.get_parent().map(|parent| parent.instance_id()) != Some(target) {
        return Err(format!("Godot could not reparent Node3D {id} under {parent_id}"));
    }
    Ok(())
}
