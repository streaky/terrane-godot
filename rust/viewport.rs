//! Bind an engine-owned SubViewportTexture to a private 3D surface material.

use godot::classes::Resource;
use godot::prelude::*;

use crate::scene_runtime::live_descendant;
use crate::spatial::{resolve, resolve_descendant, resolve_in_tree};

// BaseMaterial3D.TextureParam.TEXTURE_ALBEDO (omitted by minimal gdext).
const TEXTURE_ALBEDO: i64 = 0;

pub(crate) fn bind_private_surface(
    target: i64,
    surface: i64,
    owner: i64,
    viewport_path: &str,
) -> Result<(), String> {
    let live_mesh = || resolve_in_tree(target);
    let mesh = live_mesh()?;
    if !mesh.is_class("MeshInstance3D") {
        return Err(format!("Node3D {target} is not a MeshInstance3D"));
    }
    drop(mesh);
    let surface_arg = surface.to_variant();
    let active_material = || {
        let count = live_mesh()?
            .try_call("get_surface_override_material_count", &[])
            .map_err(|error| error.to_string())?
            .try_to::<i64>()
            .map_err(|error| error.to_string())?;
        if !(0..count).contains(&surface) {
            return Err(format!("MeshInstance3D {target} has no surface {surface}"));
        }
        if !live_mesh()?
            .try_call("get_material_override", &[])
            .map_err(|error| error.to_string())?
            .is_nil()
        {
            return Err(format!(
                "MeshInstance3D {target} has a whole-mesh material override hiding its surface materials"
            ));
        }
        live_mesh()?
            .try_call("get_active_material", std::slice::from_ref(&surface_arg))
            .map_err(|error| error.to_string())?
            .try_to::<Gd<Resource>>()
            .ok()
            .filter(|material| material.is_class("BaseMaterial3D"))
            .ok_or_else(|| {
                format!("surface {surface} of MeshInstance3D {target} needs a BaseMaterial3D")
            })
    };
    let mut material = active_material()?;

    let viewport = resolve_descendant(owner, viewport_path)?;
    if !viewport.is_class("SubViewport") || !viewport.is_inside_tree() {
        return Err(format!(
            "'{viewport_path}' is not a SubViewport in the scene tree"
        ));
    }
    let viewport_id = viewport.instance_id().to_i64();
    drop(viewport);
    let live_viewport = || {
        let owner = resolve(owner)?;
        live_descendant(&owner, viewport_id)
            .filter(|viewport| viewport.is_inside_tree())
            .ok_or_else(|| format!("the original SubViewport at '{viewport_path}' is unavailable"))
    };

    // Copy only the material: mesh, other textures, and other instances stay shared.
    let mut private = material
        .try_call("duplicate", &[false.to_variant()])
        .map_err(|error| error.to_string())?
        .try_to::<Gd<Resource>>()
        .map_err(|_| {
            format!("could not duplicate surface {surface} material on MeshInstance3D {target}")
        })?;
    live_mesh()?;
    let texture = live_viewport()?
        .try_call("get_texture", &[])
        .map_err(|error| error.to_string())?;
    live_viewport()?;
    if texture.is_nil() {
        return Err(format!("SubViewport '{viewport_path}' has no texture"));
    }
    private
        .try_call("set_texture", &[TEXTURE_ALBEDO.to_variant(), texture])
        .map_err(|error| error.to_string())?;
    if active_material()?.instance_id() != material.instance_id() {
        return Err(format!(
            "the active material on surface {surface} of MeshInstance3D {target} changed while binding the viewport"
        ));
    }
    live_viewport()?;
    live_mesh()?
        .try_call(
            "set_surface_override_material",
            &[surface_arg, private.to_variant()],
        )
        .map_err(|error| error.to_string())?;
    live_mesh()?;
    live_viewport()?;
    Ok(())
}
