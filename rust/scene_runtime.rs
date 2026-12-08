//! Scene-thread ownership and typed instance-ID resolution. Terrane cannot
//! project `Gd::try_from_instance_id`, nor express thread-local custody of
//! engine handles. Remove this boundary when both can be expressed in source,
//! including checked `Gd` downcasts and deterministic engine-stage teardown.

use std::cell::RefCell;
use std::collections::{HashMap, HashSet};

use godot::classes::node::ProcessThreadGroup;
use godot::classes::{Engine, Node, Node2D, PackedScene, SceneTree};
use godot::prelude::*;

use crate::GodotSceneOutcome;
use crate::scene_signals::link_scene_lifecycle;

#[derive(Default)]
struct SceneState {
    // Nodes are manually allocated: dropping Gd<Node> does not free them.
    // We record which parentless roots this package must explicitly delete.
    detached: HashSet<i64>,
    packed: HashMap<i64, Gd<PackedScene>>,
    next_packed: i64,
    controllers: HashMap<i64, ControllerGroup>,
    exiting_controller_groups: HashMap<i64, (u64, ProcessThreadGroup)>,
    next_controller_exit: u64,
}

thread_local! {
    static STATE: RefCell<Option<SceneState>> = const { RefCell::new(None) };
}

pub(crate) fn begin() {
    STATE.replace(Some(SceneState::default()));
}

pub(crate) fn end() {
    // Invalidate scene operations before dropping Godot objects, which may
    // synchronously run engine callbacks. No borrow spans an engine call.
    if let Some(state) = STATE.take() {
        for id in state.detached {
            free_if_orphan(id);
        }
    }
}

pub(crate) fn scene_active() -> bool {
    STATE.try_with(|state| state.try_borrow().is_ok_and(|state| state.is_some()))
        .unwrap_or(false)
}

pub(crate) fn require_scene_thread() -> Result<(), String> {
    if scene_active() {
        Ok(())
    } else {
        Err("scene operations require the active Godot scene thread".into())
    }
}

pub(crate) fn find<T: GodotClass>(id: i64) -> Option<Gd<T>> {
    Gd::<T>::try_from_instance_id(InstanceId::try_from_i64(id)?).ok()
}

const PROPERTY_LIST_CHANGED: &str = "property_list_changed";

struct ControllerGroup {
    class_name: &'static str,
    // Only record settings that Terrane itself replaced.
    overridden: Option<ProcessThreadGroup>,
    watcher: Callable,
    ancestors: Vec<i64>,
}

// Godot emits property_list_changed synchronously after moving a group. Listen
// before the parent's ready callback, and repair later edits before the engine
// can dispatch to a worker. A check inside the physics virtual would be too
// late: godot-rust's notification/virtual trampolines already use Godot.
pub(crate) fn keep_controller_on_scene_thread(id: i64, class_name: &'static str) {
    let Some(mut node) = find::<Node>(id) else {
        return;
    };
    // A synchronous re-entry can precede the deferred restoration.
    let overridden = STATE.with_borrow_mut(|state| {
        state.as_mut().unwrap().exiting_controller_groups.remove(&id).map(|(_, group)| group)
    });
    let watcher = link_scene_lifecycle(id, update_controller_group);
    let mut ancestors = Vec::new();
    let mut parent = node.get_parent();
    while let Some(mut ancestor) = parent {
        parent = ancestor.get_parent();
        ancestor.connect(PROPERTY_LIST_CHANGED, &watcher);
        ancestors.push(ancestor.instance_id().to_i64());
    }
    node.connect(PROPERTY_LIST_CHANGED, &watcher);
    STATE.with_borrow_mut(|state| {
        state.as_mut().unwrap().controllers.insert(
            id,
            ControllerGroup { class_name, overridden, watcher, ancestors },
        );
    });
    update_controller_group(id);
}

pub(crate) fn controller_leaving_tree(id: i64) {
    let Some(controller) = STATE.with_borrow_mut(|state| state.as_mut()?.controllers.remove(&id))
    else {
        return;
    };
    // Stop watching before Godot removes the process group. An ancestor may
    // change groups during node_removed, while the controller is half-detached.
    if let Some(mut node) = find::<Node>(id) {
        node.disconnect(PROPERTY_LIST_CHANGED, &controller.watcher);
    }
    for id in controller.ancestors {
        if let Some(mut ancestor) = find::<Node>(id) {
            ancestor.disconnect(PROPERTY_LIST_CHANGED, &controller.watcher);
        }
    }
    if let Some(original) = controller.overridden {
        let exit = STATE.with_borrow_mut(|state| {
            let state = state.as_mut().unwrap();
            state.next_controller_exit += 1;
            let exit = state.next_controller_exit;
            state.exiting_controller_groups.insert(id, (exit, original));
            exit
        });
        // Restore only once Godot has finished removing the native group.
        // Neither blocked signals nor freeing the node can cancel this cleanup.
        Callable::from_fn("restore_controller_group", move |_| {
            restore_controller_group(id, exit);
            Variant::nil()
        })
        .call_deferred(&[]);
    }
}

fn restore_controller_group(id: i64, exit: u64) {
    let original = STATE.with_borrow_mut(|state| {
        let groups = &mut state.as_mut()?.exiting_controller_groups;
        let &(pending_exit, original) = groups.get(&id)?;
        if pending_exit != exit {
            return None;
        }
        groups.remove(&id);
        Some(original)
    });
    if let Some(original) = original
        && let Some(mut node) = find::<Node>(id)
        && !node.is_inside_tree()
        && node.get_process_thread_group() == ProcessThreadGroup::MAIN_THREAD
    {
        node.set_process_thread_group(original);
    }
}

fn update_controller_group(id: i64) {
    use ProcessThreadGroup as Group;

    let Some(mut node) = find::<Node>(id).filter(|node| node.is_inside_tree()) else {
        return;
    };

    let current = node.get_process_thread_group();
    let Some((original, class_name)) = STATE.with_borrow(|state| {
        let controller = state.as_ref()?.controllers.get(&id)?;
        let original = if current == Group::MAIN_THREAD {
            controller.overridden.unwrap_or(current)
        } else {
            current
        };
        Some((original, controller.class_name))
    }) else {
        return;
    };
    let mut inherited = Group::INHERIT;
    if original == Group::INHERIT {
        let mut parent = node.get_parent();
        while let Some(ancestor) = parent {
            inherited = ancestor.get_process_thread_group();
            if inherited != Group::INHERIT {
                break;
            }
            parent = ancestor.get_parent();
        }
    }
    let needs_override = original == Group::SUB_THREAD || inherited == Group::SUB_THREAD;
    let target = if needs_override { Group::MAIN_THREAD } else { original };
    // The setter will synchronously signal again (also to child controllers).
    // Publish the override first and never hold the runtime borrow across it.
    STATE.with_borrow_mut(|state| {
        state.as_mut().unwrap().controllers.get_mut(&id).unwrap().overridden =
            needs_override.then_some(original);
    });
    if current != target {
        node.set_process_thread_group(target);
        if needs_override {
            godot_warn!("{class_name}: Sub Thread process group is unsupported; using Main Thread");
        }
    }
}

pub(crate) fn is_dying(node: &Node) -> bool {
    if node.is_queued_for_deletion() {
        return true;
    }
    let mut ancestor = node.get_parent();
    while let Some(node) = ancestor {
        if node.is_queued_for_deletion() {
            return true;
        }
        ancestor = node.get_parent();
    }
    false
}

fn stale(id: i64) -> String {
    format!("Node2D {id} is stale or queued for deletion")
}

fn live_node(id: i64) -> Option<Gd<Node2D>> {
    find::<Node2D>(id).filter(|node| !is_dying(node))
}

pub(crate) fn is_live(id: i64) -> bool {
    scene_active() && live_node(id).is_some()
}

// Shared by scene and signal operations; the returned Gd is never retained in
// a Terrane node handle or sent across threads.
pub(crate) fn resolve(id: i64) -> Result<Gd<Node2D>, String> {
    require_scene_thread()?;
    live_node(id).ok_or_else(|| stale(id))
}

pub(crate) fn resolve_descendant(owner: i64, path: &str) -> Result<Gd<Node>, String> {
    let owner = resolve(owner)?;
    find_descendant(&owner, path)?
        .ok_or_else(|| format!("descendant '{path}' is missing or queued for deletion"))
}

pub(crate) fn bind_view_node(root_id: i64, path: &str, expected: &str) -> Result<i64, String> {
    require_scene_thread()?;
    let root = live_scene_node(root_id)
        .ok_or_else(|| format!("scene view root {root_id} is stale or queued for deletion"))?;
    let node = find_relative_descendant(&root, path)?
        .ok_or_else(|| format!("scene view path '{path}' is missing (expected {expected})"))?;
    if is_dying(&node) {
        return Err(format!(
            "scene view path '{path}' is stale or queued for deletion (expected {expected})"
        ));
    }
    if !node.is_class(expected) {
        let actual = node.get_class();
        return Err(format!("scene view path '{path}' expected {expected}, found {actual}"));
    }
    Ok(node.instance_id().to_i64())
}

// Call only after checking that the scene runtime is active on this thread.
pub(crate) fn live_scene_node(id: i64) -> Option<Gd<Node>> {
    find::<Node>(id).filter(|node| !is_dying(node))
}

pub(crate) fn find_descendant(owner: &Node, path: &str) -> Result<Option<Gd<Node>>, String> {
    Ok(find_relative_descendant(owner, path)?.filter(|node| !is_dying(node)))
}

fn find_relative_descendant(owner: &Node, path: &str) -> Result<Option<Gd<Node>>, String> {
    // Preserve strict spelling for separators and NUL, which the parser can discard.
    if path.split('/').any(str::is_empty) || path.contains([':', '\0']) {
        return Err(format!("'{path}' is not a relative descendant path"));
    }
    let parsed = NodePath::from(path);
    let names = parsed.get_name_count();
    if parsed.is_absolute()
        || names == 0
        || parsed.get_subname_count() != 0
        || (0..names).any(|index| {
            let name = parsed.get_name(index).to_string();
            matches!(name.as_str(), "." | "..") || name.starts_with('%')
        })
    {
        return Err(format!("'{path}' is not a relative descendant path"));
    }
    Ok(owner
        .get_node_or_null(&parsed)
        .filter(|node| owner.is_ancestor_of(node)))
}

// Reacquire the same descendant after user code, never a replacement at its path.
pub(crate) fn live_descendant(owner: &Node, id: i64) -> Option<Gd<Node>> {
    find::<Node>(id).filter(|node| owner.is_ancestor_of(node) && !is_dying(node))
}

pub(crate) fn outcome<T>(result: Result<T, String>) -> GodotSceneOutcome<T> {
    match result {
        Ok(value) => GodotSceneOutcome::Success(value),
        Err(failure) => GodotSceneOutcome::Failure(failure),
    }
}

pub(crate) fn current_room() -> Result<Option<i64>, String> {
    require_scene_thread()?;
    let Some(scene) = Engine::singleton()
        .get_main_loop()
        .and_then(|main_loop| main_loop.try_cast::<SceneTree>().ok())
        .and_then(|tree| tree.get_current_scene())
    else {
        return Ok(None);
    };
    let room = scene
        .try_cast::<Node2D>()
        .map_err(|_| "the current scene root is not a Node2D")?;
    Ok((!is_dying(&room)).then(|| room.instance_id().to_i64()))
}

pub(crate) fn child(id: i64, path: &str) -> Result<Option<i64>, String> {
    let owner = resolve(id)?;
    child_of::<Node2D>(&owner, path)
}

pub(crate) fn child_of<T: GodotClass>(owner: &Node, path: &str) -> Result<Option<i64>, String> {
    let Some(found) = find_descendant(owner, path)? else {
        return Ok(None);
    };
    if !found.is_dynamic_class_of::<T>() {
        return Err(format!("child '{path}' is not a {}", T::class_id()));
    }
    Ok(Some(found.instance_id().to_i64()))
}

pub(crate) fn load(path: &str) -> Result<i64, String> {
    require_scene_thread()?;
    let packed = godot::tools::try_load::<PackedScene>(path)
        .map_err(|error| format!("could not load PackedScene '{path}': {error}"))?;
    let id = STATE.with_borrow_mut(|state| {
        let state = state.as_mut().expect("active scene state");
        state.next_packed += 1;
        state.packed.insert(state.next_packed, packed);
        state.next_packed
    });
    Ok(id)
}

pub(crate) fn release(id: i64) -> Result<(), String> {
    require_scene_thread()?;
    // Drop the native resource outside the state borrow.
    let packed = STATE.with_borrow_mut(|state| {
        state.as_mut().expect("active scene state").packed.remove(&id)
    });
    drop(packed.ok_or_else(|| format!("PackedScene handle {id} was released"))?);
    Ok(())
}

pub(crate) fn instantiate(packed_id: i64, parent_id: i64) -> Result<i64, String> {
    instantiate_under::<Node2D>(packed_id, resolve(parent_id)?.upcast())
}

pub(crate) fn instantiate_under<T: GodotClass>(
    packed_id: i64,
    parent: Gd<Node>,
) -> Result<i64, String> {
    let packed = STATE
        .with_borrow(|state| {
            state
                .as_ref()
                .expect("active scene state")
                .packed
                .get(&packed_id)
                .cloned()
        })
        .ok_or_else(|| format!("PackedScene handle {packed_id} was released"))?;
    let root = packed
        .instantiate()
        .ok_or("could not instantiate the PackedScene")?;
    let root_id = root.instance_id().to_i64();
    let orphan = NewRoot(root_id);
    if !root.is_dynamic_class_of::<T>() {
        return Err(format!("the PackedScene root is not a {}", T::class_id()));
    }
    add(parent, &root)?;
    // Once attached, Godot owns the subtree. `NewRoot` is only needed to
    // release the instance if casting or attaching fails.
    std::mem::forget(orphan);
    Ok(root_id)
}

pub(crate) fn construct(parent_id: i64, name: &str) -> Result<i64, String> {
    let parent = resolve(parent_id)?;
    if name.is_empty() || name.contains(['.', ':', '@', '/', '"', '%', '\0']) {
        return Err("node name must be nonempty and contain no reserved Godot characters".into());
    }
    let mut node = Node2D::new_alloc();
    let id = node.instance_id().to_i64();
    let orphan = NewRoot(id);
    node.set_name(&StringName::from(name));
    add(parent.upcast(), &node.upcast())?;
    std::mem::forget(orphan);
    Ok(id)
}

fn free_if_orphan(id: i64) {
    if let Some(node) = find::<Node>(id) {
        if node.get_parent().is_none() {
            node.free();
        }
    }
}

// Godot does not return a status from add_child; it can reject the operation
// e.g. during a tree notification. Clean up a new allocation even on unwind.
struct NewRoot(i64);

impl Drop for NewRoot {
    fn drop(&mut self) {
        free_if_orphan(self.0);
    }
}

fn add(mut parent: Gd<Node>, node: &Gd<Node>) -> Result<(), String> {
    if !parent.is_instance_valid() {
        return Err("the parent was freed before attaching".into());
    }
    let parent_id = parent.instance_id();
    if is_dying(&parent) {
        return Err(format!("parent {parent_id} is queued for deletion"));
    }
    let id = node.instance_id().to_i64();
    parent.add_child_ex(node).force_readable_name(true).done();
    if !node.is_instance_valid()
        || node.get_parent().map(|parent| parent.instance_id()) != Some(parent_id)
    {
        return Err(format!(
            "Godot could not attach node {id} to parent {parent_id}"
        ));
    }
    Ok(())
}

pub(crate) fn detach(id: i64) -> Result<(), String> {
    let node = resolve(id)?;
    let mut parent = node
        .get_parent()
        .ok_or_else(|| format!("Node2D {id} has no parent"))?;
    parent.remove_child(&node);
    if !node.is_instance_valid() {
        return Err(stale(id));
    }
    if node.get_parent().is_some() {
        return Err(format!("Godot could not detach Node2D {id}"));
    }
    STATE.with_borrow_mut(|state| {
        state.as_mut().expect("active scene state").detached.insert(id)
    });
    Ok(())
}

pub(crate) fn attach(id: i64, parent_id: i64) -> Result<(), String> {
    let node = resolve(id)?;
    let parent = resolve(parent_id)?;
    if node.get_parent().is_some() {
        return Err(format!("Node2D {id} already has a parent; detach it first"));
    }
    if id == parent_id || node.is_ancestor_of(&parent) {
        return Err("a node cannot be attached to itself or one of its descendants".into());
    }
    add(parent.upcast(), &node.upcast())?;
    release_detached(id);
    Ok(())
}

pub(crate) fn queue_free(id: i64) -> Result<(), String> {
    let mut node = resolve(id)?;
    node.queue_free();
    if !node.is_queued_for_deletion() {
        return Err(format!("Godot could not queue Node2D {id} for deletion"));
    }
    // Godot's SceneTree owns the delete queue, including off-tree nodes.
    release_detached(id);
    Ok(())
}

fn release_detached(id: i64) {
    STATE.with_borrow_mut(|state| {
        state.as_mut().expect("active scene state").detached.remove(&id)
    });
}
