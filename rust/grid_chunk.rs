#![allow(unsafe_code, reason = "the minimal Godot bindings omit mesh and shape methods")]

use godot::classes::{ClassDb, Node3D, Resource};
use godot::prelude::*;

use crate::{native_method::NativeMethod, scene_runtime, spatial};

// Mesh.PrimitiveType and Mesh.ArrayType in the pinned extension API.
const TRIANGLES: i64 = 3;
const ARRAY_VERTEX: usize = 0;
const ARRAY_NORMAL: usize = 1;
const ARRAY_TEX_UV: usize = 4;
const ARRAY_INDEX: usize = 12;
const ARRAY_MAX: usize = 13;

fn surface_arrays(width: i64, depth: i64, spacing: f64, heights: &[f64]) -> Result<VarArray, String> {
    let dim = |n, axis| {
        usize::try_from(n)
            .ok()
            .filter(|n| *n >= 2)
            .ok_or_else(|| format!("Grid {axis} must be at least 2 samples"))
    };
    let width = dim(width, "width")?;
    let depth = dim(depth, "depth")?;
    let samples = width.checked_mul(depth).ok_or("Grid sample count overflows")?;
    let cells = (width - 1) * (depth - 1);
    let index_count = cells
        .checked_mul(6)
        .filter(|n| *n <= i32::MAX as usize)
        .ok_or("Grid exceeds Godot's mesh index limits")?;
    if heights.len() != samples {
        return Err(format!("Grid needs {samples} height samples, got {}", heights.len()));
    }
    if !spacing.is_finite() || spacing <= 0.0 {
        return Err("Grid spacing must be finite and positive".into());
    }

    let mut positions = PackedVector3Array::new();
    let mut normals = PackedVector3Array::new();
    let mut uvs = PackedVector2Array::new();
    let mut indices = PackedInt32Array::new();
    positions.resize(samples);
    normals.resize(samples);
    uvs.resize(samples);
    indices.resize(index_count);
    let positions_slice = positions.as_mut_slice();
    let uv_slice = uvs.as_mut_slice();
    let normal_slice = normals.as_mut_slice();
    normal_slice.fill(Vector3::ZERO);
    for (i, height) in heights.iter().enumerate() {
        let x = (i % width) as f64;
        let z = (i / width) as f64;
        let position = Vector3::new((x * spacing) as _, *height as _, (z * spacing) as _);
        if !position.is_finite() {
            return Err(format!("Grid sample {i} is not finite in Godot coordinates"));
        }
        positions_slice[i] = position;
        uv_slice[i] = Vector2::new((x / (width - 1) as f64) as _, (z / (depth - 1) as f64) as _);
    }

    let mut triangles = indices.as_mut_slice().chunks_exact_mut(3);
    for z in 0..depth - 1 {
        for x in 0..width - 1 {
            let a = z * width + x;
            let b = a + 1;
            let c = a + width;
            let d = c + 1;
            // Godot's front faces are clockwise; reverse the cross product for
            // the upward normal. The b--c diagonal is the same in every cell.
            for [i, j, k] in [[a, b, c], [b, d, c]] {
                let origin = positions_slice[i];
                let normal = (positions_slice[k] - origin).cross(positions_slice[j] - origin);
                let squared = normal.length_squared();
                if !squared.is_finite() || squared <= 0.0 || normal.y <= 0.0 {
                    return Err(format!("Grid cell ({x}, {z}) has an unrepresentable triangle"));
                }
                let normal = normal / squared.sqrt();
                normal_slice[i] += normal;
                normal_slice[j] += normal;
                normal_slice[k] += normal;
                triangles
                    .next()
                    .expect("two triangles per cell")
                    .copy_from_slice(&[i as i32, j as i32, k as i32]);
            }
        }
    }
    for (i, normal) in normal_slice.iter_mut().enumerate() {
        let length = normal.length();
        if length == 0.0 {
            return Err(format!("Grid sample {i} has an unrepresentable normal"));
        }
        *normal /= length;
    }
    let mut arrays = VarArray::new();
    arrays.resize(ARRAY_MAX, &Variant::nil());
    arrays.set(ARRAY_VERTEX, &positions.to_variant());
    arrays.set(ARRAY_NORMAL, &normals.to_variant());
    arrays.set(ARRAY_TEX_UV, &uvs.to_variant());
    arrays.set(ARRAY_INDEX, &indices.to_variant());
    Ok(arrays)
}

fn targets(mesh_id: i64, shape_id: i64, world: &NativeMethod) -> Result<(Gd<Node3D>, Gd<Node3D>), String> {
    let mesh = spatial::resolve_in_tree(mesh_id)?;
    let shape = spatial::resolve_in_tree(shape_id)?;
    if !mesh.is_class("MeshInstance3D") {
        return Err(format!("Node3D {mesh_id} is not a MeshInstance3D"));
    }
    if !shape.is_class("CollisionShape3D") {
        return Err(format!("Node3D {shape_id} is not a CollisionShape3D"));
    }
    if !shape.get_parent().is_some_and(|body| body.is_class("StaticBody3D") && !scene_runtime::is_dying(&body)) {
        return Err(format!("CollisionShape3D {shape_id} must be a child of a live StaticBody3D"));
    }
    if shape.is_set_as_top_level() {
        return Err("Grid CollisionShape3D must inherit its StaticBody3D transform".into());
    }
    // SAFETY: Both receivers are checked live Node3D instances.
    let (mesh_world, shape_world) = unsafe { (world.call(&mesh, [])?, world.call(&shape, [])?) };
    if mesh_world.is_nil() || mesh_world != shape_world {
        return Err("Grid mesh and collision shape must share a World3D".into());
    }
    let transform = mesh.get_global_transform();
    if !transform.is_finite() || transform != shape.get_global_transform() {
        return Err("Grid mesh and collision shape must have the same finite global transform".into());
    }
    let determinant = transform.basis.determinant();
    if !determinant.is_finite() || determinant <= 0.0 {
        return Err("Grid transform must be nondegenerate and orientation-preserving".into());
    }
    Ok((mesh, shape))
}

pub(crate) fn update(mesh_id: i64, shape_id: i64, width: i64, depth: i64, spacing: f64, heights: &[f64]) -> Result<(), String> {
    scene_runtime::require_scene_thread()?;
    let node_class = StringName::from("Node3D");
    let mesh_instance_class = StringName::from("MeshInstance3D");
    let mesh_class = StringName::from("Mesh");
    let world = NativeMethod::bind(&node_class, "get_world_3d", 317_588_385)?;
    let (mesh, _) = targets(mesh_id, shape_id, &world)?;
    let arrays = surface_arrays(width, depth, spacing, heights)?;

    let get_mesh = NativeMethod::bind(&mesh_instance_class, "get_mesh", 1_808_005_922)?;
    let get_slots = NativeMethod::bind(&mesh_instance_class, "get_surface_override_material_count", 3_905_245_786)?;
    let get_material = NativeMethod::bind(&mesh_class, "surface_get_material", 2_897_466_400)?;
    let set_material = NativeMethod::bind(&mesh_class, "surface_set_material", 3_671_737_478)?;
    let add_surface = NativeMethod::bind(&StringName::from("ArrayMesh"), "add_surface_from_arrays", 1_796_411_378)?;
    let trimesh = NativeMethod::bind(&mesh_class, "create_trimesh_shape", 4_160_111_210)?;
    let set_mesh = NativeMethod::bind(&mesh_instance_class, "set_mesh", 194_775_623)?;
    let set_shape = NativeMethod::bind(&StringName::from("CollisionShape3D"), "set_shape", 1_549_710_052)?;
    let surface = 0_i64.to_variant();

    // SAFETY: The original receiver is a checked MeshInstance3D. Its native
    // getter returns a retained Mesh resource or nil.
    let old_mesh = unsafe { get_mesh.call(&mesh, []) }?;
    let material = if let Ok(asset) = old_mesh.try_to::<Gd<Resource>>() {
        let slots = unsafe { get_slots.call(&mesh, []) }?.to::<i64>();
        match slots {
            0 => Variant::nil(),
            1 => unsafe { get_material.call(&asset, [&surface]) }?,
            _ => return Err("Grid replacement requires a mesh with at most one surface".into()),
        }
    } else {
        Variant::nil()
    };

    let asset = ClassDb::singleton()
        .instantiate("ArrayMesh")
        .try_to::<Gd<Resource>>()
        .map_err(|error| format!("Could not construct ArrayMesh: {error}"))?;
    // SAFETY: ClassDB constructed an ArrayMesh. Build both resources off the
    // scene tree and take collision faces directly from the finished mesh.
    let collision = unsafe {
        add_surface.call(&asset, [
            &TRIANGLES.to_variant(),
            &arrays.to_variant(),
            &Array::<VarArray>::new().to_variant(),
            &VarDictionary::new().to_variant(),
            &0_i64.to_variant(),
        ])?;
        let collision = trimesh.call(&asset, [])?;
        if collision.is_nil() {
            return Err("Godot could not build grid collision from the render triangles".into());
        }
        if !material.is_nil() {
            set_material.call(&asset, [&surface, &material])?;
        }
        collision
    };

    // Mesh resources can implement a virtual surface material getter. Recheck
    // the live targets and the original mesh in case that getter changed them.
    let (mesh, shape) = targets(mesh_id, shape_id, &world)?;
    // SAFETY: Both receivers are live and checked, both native setters were
    // bound, and their arguments are resources of the required engine classes.
    unsafe {
        if get_mesh.call(&mesh, [])? != old_mesh {
            return Err("Grid MeshInstance3D changed while preparing its replacement".into());
        }
        set_shape.call(&shape, [&collision])?;
        set_mesh.call(&mesh, [&asset.to_variant()])?;
    }
    Ok(())
}
