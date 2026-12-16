#![allow(unsafe_code, reason = "the minimal Godot bindings omit native mesh methods")]

//! Read and replace native surface slots without dispatching node scripts.
//! The mesh's virtual material getter can reenter the scene on either pass.

use godot::classes::Resource;
use godot::prelude::*;

use crate::ViewportSurface;
use crate::native_method::NativeMethod;
use crate::scene_runtime::live_descendant;
use crate::spatial::{resolve, resolve_in_tree};

struct SurfaceSlot {
    target: i64,
    surface: i64,
    index: Variant,
    get_material_override: NativeMethod,
    get_mesh: NativeMethod,
    get_surface_count: NativeMethod,
    get_surface_override: NativeMethod,
    set_surface_override: NativeMethod,
    get_asset_material: NativeMethod,
}

impl SurfaceSlot {
    fn bind(target: i64, surface: i64) -> Result<Self, String> {
        if !resolve_in_tree(target)?.is_class("MeshInstance3D") {
            return Err(format!("Node3D {target} is not a MeshInstance3D"));
        }
        // Use pinned extension API hashes even for getters: a node script may
        // shadow any of these names. Bind the setter before invoking scripts.
        let geometry = StringName::from("GeometryInstance3D");
        let mesh = StringName::from("MeshInstance3D");
        Ok(Self {
            target,
            surface,
            index: surface.to_variant(),
            get_material_override: NativeMethod::bind(&geometry, "get_material_override", 5_934_680)?,
            get_mesh: NativeMethod::bind(&mesh, "get_mesh", 1_808_005_922)?,
            get_surface_count: NativeMethod::bind(
                &mesh,
                "get_surface_override_material_count",
                3_905_245_786,
            )?,
            get_surface_override: NativeMethod::bind(
                &mesh,
                "get_surface_override_material",
                2_897_466_400,
            )?,
            set_surface_override: NativeMethod::bind(
                &mesh,
                "set_surface_override_material",
                3_671_737_478,
            )?,
            get_asset_material: NativeMethod::bind(
                &StringName::from("Mesh"),
                "surface_get_material",
                2_897_466_400,
            )?,
        })
    }

    fn state(&self, mesh: &Gd<Node3D>) -> Result<(Gd<Resource>, Variant), String> {
        let Self { target, surface, .. } = self;
        // SAFETY: All callers re-resolve the checked MeshInstance3D ID. These
        // native instance getters do not dispatch the asset's virtual methods.
        if !unsafe { self.get_material_override.call(mesh, []) }?.is_nil() {
            return Err(format!(
                "MeshInstance3D {target} has a whole-mesh material override hiding its surface materials"
            ));
        }
        let no_surface = || format!("MeshInstance3D {target} has no surface {surface}");
        let asset = unsafe { self.get_mesh.call(mesh, []) }?
            .try_to::<Gd<Resource>>()
            .map_err(|_| no_surface())?;
        let count = unsafe { self.get_surface_count.call(mesh, []) }?
            .try_to::<i64>()
            .map_err(|error| error.to_string())?;
        if !(0..count).contains(surface) {
            return Err(no_surface());
        }
        let instance_material = unsafe { self.get_surface_override.call(mesh, [&self.index]) }?;
        Ok((asset, instance_material))
    }

    fn active_material(&self, asset: &Gd<Resource>, instance: &Variant) -> Result<Gd<Resource>, String> {
        // Read the instance slot first: get_active_material would call the
        // asset's virtual surface count even when the slot has an override.
        let from_asset;
        let selected = if instance.is_nil() {
            // SAFETY: The retained Mesh came from the native get_mesh above.
            // Its native getter still honors _surface_get_material.
            from_asset = unsafe { self.get_asset_material.call(asset, [&self.index]) }?;
            &from_asset
        } else {
            instance
        };
        selected
            .try_to::<Gd<Resource>>()
            .ok()
            .filter(|material| material.is_class("BaseMaterial3D"))
            .ok_or_else(|| {
                format!("surface {} of MeshInstance3D {} needs a BaseMaterial3D", self.surface, self.target)
            })
    }

    fn changed(&self) -> String {
        format!(
            "the mesh or active material on surface {} of MeshInstance3D {} changed while binding the viewport",
            self.surface, self.target
        )
    }

    fn checked_mesh(&self, expected: &Gd<Resource>, slot: &Variant) -> Result<Gd<Node3D>, String> {
        let mesh = resolve_in_tree(self.target)?;
        let (asset, instance) = self.state(&mesh)?;
        if &asset != expected || &instance != slot {
            return Err(self.changed());
        }
        Ok(mesh)
    }
}

pub(crate) fn snapshot(target: i64, surface: i64) -> Result<ViewportSurface, String> {
    let slot = SurfaceSlot::bind(target, surface)?;
    let (asset, instance_material) = slot.state(&resolve_in_tree(target)?)?;
    let material = slot.active_material(&asset, &instance_material)?;
    slot.checked_mesh(&asset, &instance_material)?;
    Ok(ViewportSurface::terrane_construct(asset, instance_material, material))
}

pub(crate) fn install(
    target: i64,
    surface: i64,
    (asset, instance, material): (&Gd<Resource>, &Variant, &Gd<Resource>),
    private: &Gd<Resource>,
    owner: i64,
    viewport: i64,
    path: &str,
) -> Result<(), String> {
    let slot = SurfaceSlot::bind(target, surface)?;
    slot.checked_mesh(asset, instance)?;
    if slot.active_material(asset, instance)?.instance_id() != material.instance_id() {
        return Err(slot.changed());
    }
    // The asset getter may have edited either node while returning the same
    // material. Recheck the viewport, then only the non-virtual instance slots.
    let owner = resolve(owner)?;
    live_descendant(&owner, viewport)
        .filter(|node| node.is_inside_tree())
        .ok_or_else(|| format!("the original SubViewport at '{path}' is unavailable"))?;
    let mesh = slot.checked_mesh(asset, instance)?;
    // SAFETY: No script call intervenes between the checked slot and this write.
    unsafe { slot.set_surface_override.call(&mesh, [&slot.index, &private.to_variant()]) }?;
    Ok(())
}
