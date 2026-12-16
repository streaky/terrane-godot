#![allow(unsafe_code, reason = "the minimal Godot bindings omit mesh and shape methods")]

use godot::classes::{ArrayMesh, Node3D, Resource};
use godot::prelude::*;

use crate::{GridSurface, native_method::NativeMethod};

// Mesh.ArrayType in the pinned extension API.
const ARRAY_VERTEX: usize = 0;
const ARRAY_NORMAL: usize = 1;
const ARRAY_TEX_UV: usize = 4;
const ARRAY_INDEX: usize = 12;
const ARRAY_MAX: usize = 13;

// The caller checks the dimensions, packed index limit and sample count
// before borrowing the source slice. No intermediate vertex buffers.
pub(crate) fn surface_arrays(width: i64, depth: i64, spacing: f64, heights: &[f64]) -> Result<VarArray, String> {
    let (width, depth) = (width as usize, depth as usize);
    let samples = heights.len();
    let index_count = (width - 1) * (depth - 1) * 6;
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

pub(crate) fn same_world(mesh: &Gd<Node3D>, shape: &Gd<Node3D>) -> Result<bool, String> {
    let world = NativeMethod::bind(&StringName::from("Node3D"), "get_world_3d", 317_588_385)?;
    // SAFETY: Both receivers are checked live Node3D instances.
    let (mesh_world, shape_world) = unsafe { (world.call(mesh, [])?, world.call(shape, [])?) };
    Ok(!mesh_world.is_nil() && mesh_world == shape_world)
}

// Read the native mesh and slot count before invoking any virtual material
// getter. After that call, neither scene target can be assumed live.
pub(crate) fn surface(mesh: &Gd<Node3D>) -> Result<GridSurface, String> {
    let mesh_instance_class = StringName::from("MeshInstance3D");
    let mesh_class = StringName::from("Mesh");
    let get_mesh = NativeMethod::bind(&mesh_instance_class, "get_mesh", 1_808_005_922)?;
    let get_slots = NativeMethod::bind(&mesh_instance_class, "get_surface_override_material_count", 3_905_245_786)?;
    let get_material = NativeMethod::bind(&mesh_class, "surface_get_material", 2_897_466_400)?;
    // SAFETY: The original receiver is a checked MeshInstance3D. Its native
    // getter returns a retained Mesh resource or nil.
    let old_mesh = unsafe { get_mesh.call(mesh, []) }?;
    let (material, slots) = if let Ok(asset) = old_mesh.try_to::<Gd<Resource>>() {
        let slots = unsafe { get_slots.call(mesh, []) }?.to::<i64>();
        let material = if slots == 1 {
            unsafe { get_material.call(&asset, [&0_i64.to_variant()]) }?
        } else {
            Variant::nil()
        };
        (material, slots)
    } else {
        (Variant::nil(), 0)
    };
    Ok(GridSurface::terrane_construct(old_mesh, material, slots))
}

pub(crate) fn collision(asset: &Gd<ArrayMesh>, material: &Variant) -> Result<Variant, String> {
    let mesh_class = StringName::from("Mesh");
    let set_material = NativeMethod::bind(&mesh_class, "surface_set_material", 3_671_737_478)?;
    let trimesh = NativeMethod::bind(&mesh_class, "create_trimesh_shape", 4_160_111_210)?;
    // SAFETY: The fresh ArrayMesh is a Mesh. Neither resource is installed yet.
    let collision = unsafe { trimesh.call(asset, []) }?;
    if !collision.is_nil() && !material.is_nil() {
        unsafe { set_material.call(asset, [&0_i64.to_variant(), material]) }?;
    }
    Ok(collision)
}

pub(crate) fn install(
    mesh: &Gd<Node3D>,
    shape: &Gd<Node3D>,
    original: &Variant,
    asset: &Gd<ArrayMesh>,
    collision: &Variant,
) -> Result<bool, String> {
    let mesh_instance_class = StringName::from("MeshInstance3D");
    let get_mesh = NativeMethod::bind(&mesh_instance_class, "get_mesh", 1_808_005_922)?;
    let set_mesh = NativeMethod::bind(&mesh_instance_class, "set_mesh", 194_775_623)?;
    let set_shape = NativeMethod::bind(&StringName::from("CollisionShape3D"), "set_shape", 1_549_710_052)?;
    // SAFETY: The caller has revalidated both receivers after the virtual
    // getter. Compare and commit through prebound methods without script calls.
    unsafe {
        if get_mesh.call(mesh, [])? != *original {
            return Ok(false);
        }
        set_shape.call(shape, [collision])?;
        set_mesh.call(mesh, [&asset.to_variant()])?;
    }
    Ok(true)
}
