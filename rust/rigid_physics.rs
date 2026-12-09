//! Physics state is borrowed, never retained past the fixed-step callback. In
//! Godot 4.7 `Main::iteration` syncs PhysicsServer3D before scene physics
//! processing and steps it afterward. Both bundled backends allow direct-space
//! and direct-body access in that synchronized window, including threaded mode.
//! The completed step defines the hit and its point velocity; an AnimatableBody3D
//! transform submitted in this callback supplies a target for the upcoming step.
//!
//! The minimal godot-rust profile omits RigidBody3D, the world/direct-state
//! classes and ray query parameters. Replace the checked dynamic calls when
//! those can be projected; retain the live-tree and fixed-step checks. Use the
//! projected Node3D transform/interpolation methods and native vector math.

use std::cell::Cell;

use godot::classes::{ClassDb, Engine, Node3D, Object, RefCounted};
use godot::prelude::*;

use crate::{
    PhysicsPoint3d, PhysicsRayHit3d, WorldRayHit3d, from_native_vector_3d, scene_runtime, spatial,
};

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

fn require_fixed_step(operation: &str) -> Result<(), String> {
    scene_runtime::require_scene_thread()?;
    if !FIXED_STEP.get() {
        return Err(format!("{operation} require a registered spatial physics callback"));
    }
    Ok(())
}

fn resolve_body(id: i64) -> Result<Gd<Node3D>, String> {
    require_fixed_step("Rigid physics operations")?;
    let body = spatial::resolve_in_tree(id)?;
    if !body.is_class("RigidBody3D") {
        return Err(format!("Node3D {id} is not a RigidBody3D"));
    }
    Ok(body)
}

fn invoke(object: &mut Object, method: &str, args: &[Variant]) -> Result<Variant, String> {
    object.try_call(method, args).map_err(|err| format!("{method}: {err}"))
}

fn read<T: FromGodot>(object: &mut Object, method: &str, args: &[Variant]) -> Result<T, String> {
    invoke(object, method, args)?
        .try_to::<T>()
        .map_err(|err| format!("{method} returned an unexpected value: {err}"))
}

fn finite(vector: Vector3, name: &str) -> Result<(), String> {
    if !vector.is_finite() {
        return Err(format!("{name} must be finite in Godot coordinates"));
    }
    Ok(())
}

fn direct_body(rid: Rid) -> Result<Gd<Object>, String> {
    let mut server = Engine::singleton()
        .get_singleton("PhysicsServer3D")
        .ok_or("PhysicsServer3D singleton is unavailable")?;
    let state = invoke(&mut server, "body_get_direct_state", &[rid.to_variant()])?;
    if state.is_nil() {
        return Err("Physics body has no direct body state".into());
    }
    state.try_to().map_err(|err| format!("body_get_direct_state returned an unexpected value: {err}"))
}

fn velocity_at_offset(state: &mut Object, offset: Vector3) -> Result<Vector3, String> {
    // Godot's "local position" here means a world-oriented offset from the
    // body origin. The backend accounts for its actual center of mass and
    // angular velocity, as well as moving or conveyor surfaces.
    read(state, "get_velocity_at_local_position", &[offset.to_variant()])
}

pub(crate) fn rigid_point(id: i64, local_point: Vector3) -> Result<PhysicsPoint3d, String> {
    let mut body = resolve_body(id)?;
    finite(local_point, "Rigid-body local point")?;
    let mut state = direct_body(read(&mut body, "get_rid", &[])?)?;
    let pose: Transform3D = read(&mut state, "get_transform", &[])?;
    let offset = pose.basis * local_point;
    let velocity = velocity_at_offset(&mut state, offset)?;
    Ok(PhysicsPoint3d::terrane_construct(
        from_native_vector_3d(pose.origin + offset),
        from_native_vector_3d(velocity),
    ))
}

fn ray_mask(from: Vector3, to: Vector3, mask: i64) -> Result<u32, String> {
    finite(from, "Ray start")?;
    finite(to, "Ray end")?;
    u32::try_from(mask).map_err(|_| "Ray mask must fit 32 unsigned bits".into())
}

fn query_ray(
    anchor: &mut Node3D,
    from: Vector3,
    to: Vector3,
    mask: u32,
    excluded: Option<Rid>,
) -> Result<VarDictionary, String> {
    let mut world: Gd<RefCounted> = read(anchor, "get_world_3d", &[])?;
    let mut space: Gd<Object> = read(&mut world, "get_direct_space_state", &[])?;
    let mut query = ClassDb::singleton()
        .instantiate("PhysicsRayQueryParameters3D")
        .try_to::<Gd<RefCounted>>()
        .map_err(|err| format!("Could not construct PhysicsRayQueryParameters3D: {err}"))?;
    query.set("from", &from.to_variant());
    query.set("to", &to.to_variant());
    query.set("collision_mask", &i64::from(mask).to_variant());
    if let Some(rid) = excluded {
        let mut exclude = Array::<Rid>::new();
        exclude.push(rid);
        query.set("exclude", &exclude.to_variant());
    }
    read(&mut space, "intersect_ray", &[query.to_variant()])
}

fn ray_field<T: FromGodot>(hit: &VarDictionary, name: &str) -> Result<T, String> {
    hit.get(name)
        .and_then(|value| value.try_to().ok())
        .ok_or_else(|| format!("Godot ray hit did not return a valid {name}"))
}

fn collision_body_rid(id: i64) -> Result<Rid, String> {
    let mut body = spatial::resolve_in_tree(id)?;
    if body.is_class("PhysicsBody3D") {
        read(&mut body, "get_rid", &[])
    } else if body.is_class("SoftBody3D") {
        read(&mut body, "get_physics_rid", &[])
    } else {
        Err(format!("Node3D {id} is not a 3D collision body"))
    }
}

pub(crate) fn cast_world_ray(
    id: i64,
    from: Vector3,
    to: Vector3,
    mask: i64,
    excluded: Option<i64>,
) -> Result<Option<WorldRayHit3d>, String> {
    require_fixed_step("World ray queries")?;
    let mut anchor = spatial::resolve_in_tree(id)?;
    let mask = ray_mask(from, to, mask)?;
    let excluded = excluded.map(collision_body_rid).transpose()?;
    let hit = query_ray(&mut anchor, from, to, mask, excluded)?;
    if hit.is_empty() {
        return Ok(None);
    }
    Ok(Some(WorldRayHit3d::terrane_construct(
        ray_field(&hit, "collider_id")?,
        from_native_vector_3d(ray_field(&hit, "position")?),
        from_native_vector_3d(ray_field(&hit, "normal")?),
    )))
}

pub(crate) fn cast_ray(
    id: i64,
    from: Vector3,
    to: Vector3,
    mask: i64,
) -> Result<Option<PhysicsRayHit3d>, String> {
    let mut body = resolve_body(id)?;
    let mask = ray_mask(from, to, mask)?;
    let own_rid = read(&mut body, "get_rid", &[])?;
    let hit = query_ray(&mut body, from, to, mask, Some(own_rid))?;
    if hit.is_empty() {
        return Ok(None);
    }
    // SoftBody3D can supply a ray hit but has no PhysicsDirectBodyState3D.
    // A server-created collider may have no associated Object; in that case
    // only the direct-state lookup can tell us whether the RID is supported.
    if hit
        .get("collider")
        .and_then(|value| value.try_to::<Gd<Object>>().ok())
        .is_some_and(|object| object.is_class("SoftBody3D"))
    {
        return Err("Ray hit a SoftBody3D; exclude its collision layer from the ray mask".into());
    }
    let position: Vector3 = ray_field(&hit, "position")?;
    let collider: Rid = ray_field(&hit, "rid")?;
    let mut state = direct_body(collider)?;
    let pose: Transform3D = read(&mut state, "get_transform", &[])?;
    let velocity = velocity_at_offset(&mut state, position - pose.origin)?;
    Ok(Some(PhysicsRayHit3d::terrane_construct(
        from_native_vector_3d(position),
        from_native_vector_3d(velocity),
    )))
}

pub(crate) fn apply_force(id: i64, force: Vector3, point: Vector3) -> Result<(), String> {
    let mut body = resolve_body(id)?;
    finite(force, "Rigid-body force")?;
    finite(point, "World force point")?;
    // Use the origin the solver sees, not a pending SceneTree transform.
    let mut state = direct_body(read(&mut body, "get_rid", &[])?)?;
    let pose: Transform3D = read(&mut state, "get_transform", &[])?;
    let offset = point - pose.origin;
    invoke(&mut body, "apply_force", &[force.to_variant(), offset.to_variant()])?;
    Ok(())
}

pub(crate) fn reset(id: i64, pose: Transform3D) -> Result<(), String> {
    let mut body = resolve_body(id)?;
    let tolerance = 1e-4;
    let (x, y, z) = (pose.basis.col_a(), pose.basis.col_b(), pose.basis.col_c());
    if !pose.is_finite()
        || (x.dot(x) - 1.0).abs() > tolerance
        || (y.dot(y) - 1.0).abs() > tolerance
        || (z.dot(z) - 1.0).abs() > tolerance
        || x.dot(y).abs() > tolerance
        || x.dot(z).abs() > tolerance
        || y.dot(z).abs() > tolerance
        || pose.basis.determinant() <= 0.0
    {
        return Err("Rigid-body reset requires a finite pose with a proper orthonormal basis".into());
    }
    body.set_global_transform(pose);
    // Flush the Node3D notification so the server sees the teleport now;
    // otherwise it can still report the previous transform in this callback.
    body.force_update_transform();
    let zero = [Vector3::ZERO.to_variant()];
    invoke(&mut body, "set_linear_velocity", &zero)?;
    invoke(&mut body, "set_angular_velocity", &zero)?;
    body.reset_physics_interpolation();
    Ok(())
}

pub(crate) fn set_frozen(id: i64, frozen: bool) -> Result<(), String> {
    let mut body = resolve_body(id)?;
    invoke(&mut body, "set_freeze_enabled", &[frozen.to_variant()])?;
    Ok(())
}
