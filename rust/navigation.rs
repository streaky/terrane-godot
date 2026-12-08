//! The build-cost profile omits World3D and NavigationServer3D. Typed queries
//! must retain live-owner checks and packed-point access; see `navigation` in
//! [adapter removal criteria](../docs/coverage.md#when-to-remove-the-remaining-adapters).

use godot::classes::{Engine, Object, RefCounted};
use godot::prelude::*;

use crate::{SceneVector3d, spatial};

fn call<T: FromGodot>(object: &mut Object, method: &str, args: &[Variant]) -> Result<T, String> {
    object
        .try_call(method, args)
        .map_err(|err| format!("{method}: {err}"))?
        .try_to::<T>()
        .map_err(|err| format!("{method} returned an unexpected value: {err}"))
}

fn engine_position(point: &SceneVector3d) -> Result<Vector3, String> {
    let point = Vector3::new(point.x as f32, point.y as f32, point.z as f32);
    if point.is_finite() {
        Ok(point)
    } else {
        Err("Navigation positions must be finite in Godot coordinates".into())
    }
}

pub(crate) fn path(
    owner: i64,
    from: &SceneVector3d,
    target: &SceneVector3d,
    layers: u32,
) -> Result<Option<PackedVector3Array>, String> {
    let mut owner = spatial::resolve_in_tree(owner)?;
    let from = engine_position(from)?;
    let target = engine_position(target)?;
    let mut world: Gd<RefCounted> = call(&mut owner, "get_world_3d", &[])?;
    let map: Rid = call(&mut world, "get_navigation_map", &[])?;
    let mut server = Engine::singleton()
        .get_singleton("NavigationServer3D")
        .ok_or("NavigationServer3D singleton is unavailable")?;
    let map_arg = map.to_variant();
    if call::<i64>(&mut server, "map_get_iteration_id", std::slice::from_ref(&map_arg))? == 0 {
        return Ok(None);
    }
    let path = call(
        &mut server,
        "map_get_path",
        &[
            map_arg,
            from.to_variant(),
            target.to_variant(),
            true.to_variant(),
            i64::from(layers).to_variant(),
        ],
    )?;
    Ok(Some(path))
}

pub(crate) fn point(value: &Vector3) -> SceneVector3d {
    SceneVector3d { x: value.x.into(), y: value.y.into(), z: value.z.into() }
}
