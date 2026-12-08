#![allow(unsafe_code, reason = "the minimal Godot bindings omit native mesh methods")]

//! Bind an engine-owned SubViewportTexture to a private 3D surface material.
//! The build-cost profile omits typed material calls; replacement must bind a live
//! texture without mutating a shared material. See `viewport` in
//! [adapter removal criteria](../docs/coverage.md#when-to-remove-the-remaining-adapters).

use godot::classes::Resource;
use godot::prelude::*;
use godot::sys::{self, GodotFfi};

use crate::scene_runtime::live_descendant;
use crate::spatial::{resolve, resolve_descendant, resolve_in_tree};

// BaseMaterial3D.TextureParam.TEXTURE_ALBEDO (omitted by minimal gdext).
const TEXTURE_ALBEDO: i64 = 0;

struct MeshMethod {
    name: &'static str,
    bind: sys::GDExtensionMethodBindPtr,
}

impl MeshMethod {
    fn bind(class: &StringName, name: &'static str, hash: i64) -> Result<Self, String> {
        let method = StringName::from(name);
        // SAFETY: Both names are live and the scene extension has initialized the interface.
        let bind = unsafe {
            sys::interface_fn!(classdb_get_method_bind)(class.string_sys(), method.string_sys(), hash)
        };
        if bind.is_null() {
            return Err(format!("Godot does not bind {class}.{name}"));
        }
        Ok(Self { name, bind })
    }

    // The receiver must be live and an instance of the bind's declaring class.
    // Godot validates the Variant arguments.
    unsafe fn call<T: GodotClass, const N: usize>(
        &self,
        receiver: &Gd<T>,
        args: [&Variant; N],
    ) -> Result<Variant, String> {
        let args = args.map(Variant::var_sys);
        let mut error = sys::default_call_error();
        // SAFETY: The caller checks the receiver and bind. The argument array
        // stays live and the varcall initializes the returned Variant even on error.
        let value = unsafe {
            Variant::new_with_uninit(|result| {
                sys::interface_fn!(object_method_bind_call)(
                    self.bind,
                    receiver.obj_sys(),
                    args.as_ptr(),
                    N as i64,
                    result.cast(),
                    &mut error,
                )
            })
        };
        if error.error != sys::GDEXTENSION_CALL_OK {
            return Err(format!(
                "Godot rejected native mesh method {} (code {})",
                self.name, error.error
            ));
        }
        Ok(value)
    }
}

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
    // Use the pinned extension API method hashes. Name dispatch on the node
    // would let a script replace any of these operations, even the final write.
    let geometry_class = StringName::from("GeometryInstance3D");
    let mesh_class = StringName::from("MeshInstance3D");
    let get_material_override = MeshMethod::bind(&geometry_class, "get_material_override", 5_934_680)?;
    let get_mesh = MeshMethod::bind(&mesh_class, "get_mesh", 1_808_005_922)?;
    let get_surface_count =
        MeshMethod::bind(&mesh_class, "get_surface_override_material_count", 3_905_245_786)?;
    let get_surface_override =
        MeshMethod::bind(&mesh_class, "get_surface_override_material", 2_897_466_400)?;
    let set_surface_override =
        MeshMethod::bind(&mesh_class, "set_surface_override_material", 3_671_737_478)?;
    let get_asset_material =
        MeshMethod::bind(&StringName::from("Mesh"), "surface_get_material", 2_897_466_400)?;

    let surface_arg = surface.to_variant();
    let surface_state = |mesh: &Gd<Node3D>| {
        // SAFETY: Every input is resolved from target's checked MeshInstance3D ID.
        if !unsafe { get_material_override.call(mesh, []) }?.is_nil() {
            return Err(format!(
                "MeshInstance3D {target} has a whole-mesh material override hiding its surface materials"
            ));
        }
        let no_surface = || format!("MeshInstance3D {target} has no surface {surface}");
        // SAFETY: Same live receiver; these binds are native MeshInstance3D getters.
        let asset = unsafe { get_mesh.call(mesh, []) }?
            .try_to::<Gd<Resource>>()
            .map_err(|_| no_surface())?;
        let count = unsafe { get_surface_count.call(mesh, []) }?
            .try_to::<i64>()
            .map_err(|error| error.to_string())?;
        if !(0..count).contains(&surface) {
            return Err(no_surface());
        }
        let surface_override = unsafe { get_surface_override.call(mesh, [&surface_arg]) }?;
        Ok((asset, surface_override))
    };
    let active_material = |(asset, surface_override): &(Gd<Resource>, Variant)| {
        // Godot's get_active_material calls the mesh's virtual surface count
        // before reading the instance's override slot. Read the checked slot
        // first and only run the resource's material getter when needed.
        let from_asset;
        let selected = if surface_override.is_nil() {
            // SAFETY: The native get_mesh returned this retained Mesh. Calling
            // the native getter still honors the _surface_get_material virtual.
            from_asset = unsafe { get_asset_material.call(asset, [&surface_arg]) }?;
            &from_asset
        } else {
            surface_override
        };
        selected
            .try_to::<Gd<Resource>>()
            .ok()
            .filter(|material| material.is_class("BaseMaterial3D"))
            .ok_or_else(|| {
                format!("surface {surface} of MeshInstance3D {target} needs a BaseMaterial3D")
            })
    };
    let changed = || {
        format!(
            "the mesh or active material on surface {surface} of MeshInstance3D {target} changed while binding the viewport"
        )
    };
    let check_surface = |mesh: &Gd<Node3D>, expected: &(Gd<Resource>, Variant)| {
        if &surface_state(mesh)? != expected {
            return Err(changed());
        }
        Ok(())
    };
    let original = surface_state(&live_mesh()?)?;
    let mut material = active_material(&original)?;
    check_surface(&live_mesh()?, &original)?;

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
        .ok()
        .filter(|material| material.is_class("BaseMaterial3D"))
        .ok_or_else(|| {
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
    check_surface(&live_mesh()?, &original)?;
    if active_material(&original)?.instance_id() != material.instance_id() {
        return Err(changed());
    }
    live_viewport()?;
    let mesh = live_mesh()?;
    // The asset getter can edit the instance even while returning the original
    // material. Re-read the instance state without querying the mesh again.
    check_surface(&mesh, &original)?;
    // SAFETY: The final native snapshot confirmed the live mesh and slot. The
    // setter writes the native instance slot without dispatching a node script.
    unsafe { set_surface_override.call(&mesh, [&surface_arg, &private.to_variant()]) }?;
    live_mesh()?;
    live_viewport()?;
    Ok(())
}
