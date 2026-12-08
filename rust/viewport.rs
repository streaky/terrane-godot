//! Bind an engine-owned SubViewportTexture to a private 3D surface material.

use godot::classes::Resource;
use godot::prelude::*;

use crate::spatial::{resolve, resolve_descendant};

// BaseMaterial3D.TextureParam.TEXTURE_ALBEDO (omitted by minimal gdext).
const TEXTURE_ALBEDO: i64 = 0;

pub(crate) fn bind_private_surface(
    target: i64,
    surface: i64,
    owner: i64,
    viewport_path: &str,
) -> Result<(), String> {
    let mut mesh = resolve(target)?;
    if !mesh.is_class("MeshInstance3D") {
        return Err(format!("Node3D {target} is not a MeshInstance3D"));
    }
    let count = mesh
        .try_call("get_surface_override_material_count", &[])
        .map_err(|error| error.to_string())?
        .try_to::<i64>()
        .map_err(|error| error.to_string())?;
    if !(0..count).contains(&surface) {
        return Err(format!("MeshInstance3D {target} has no surface {surface}"));
    }
    if !mesh
        .try_call("get_material_override", &[])
        .map_err(|error| error.to_string())?
        .is_nil()
    {
        return Err(format!(
            "MeshInstance3D {target} has a whole-mesh material override hiding its surface materials"
        ));
    }
    let surface_arg = surface.to_variant();
    let mut material = mesh
        .try_call("get_active_material", std::slice::from_ref(&surface_arg))
        .map_err(|error| error.to_string())?
        .try_to::<Gd<Resource>>()
        .ok()
        .filter(|material| material.is_class("BaseMaterial3D"))
        .ok_or_else(|| {
            format!("surface {surface} of MeshInstance3D {target} needs a BaseMaterial3D")
        })?;

    let mut viewport = resolve_descendant(owner, viewport_path)?;
    if !viewport.is_class("SubViewport") || !viewport.is_inside_tree() {
        return Err(format!(
            "'{viewport_path}' is not a SubViewport in the scene tree"
        ));
    }
    let texture = viewport
        .try_call("get_texture", &[])
        .map_err(|error| error.to_string())?;

    // Copy only the material: mesh, other textures, and other instances stay shared.
    let mut private = material
        .try_call("duplicate", &[false.to_variant()])
        .map_err(|error| error.to_string())?
        .try_to::<Gd<Resource>>()
        .map_err(|_| {
            format!("could not duplicate surface {surface} material on MeshInstance3D {target}")
        })?;
    private
        .try_call("set_texture", &[TEXTURE_ALBEDO.to_variant(), texture])
        .map_err(|error| error.to_string())?;
    mesh.try_call(
        "set_surface_override_material",
        &[surface_arg, private.to_variant()],
    )
    .map_err(|error| error.to_string())?;
    Ok(())
}
