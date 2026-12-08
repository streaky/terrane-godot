//! The build-cost profile omits typed material and sprite calls. Replacement
//! must preserve typed load errors and isolate per-instance writes; see `materials` in
//! [adapter removal criteria](../docs/coverage.md#when-to-remove-the-remaining-adapters).

use std::fmt;

use godot::classes::{Resource, ResourceLoader};
use godot::prelude::*;

use crate::scene_runtime::{require_scene_thread, resolve};
use crate::{ResourceError, ResourceErrorKind};

pub(crate) struct ResourceLoadError {
    kind: ResourceErrorKind,
    path: String,
    expected_class: String,
    actual_class: Option<String>,
    message: String,
}

impl ResourceLoadError {
    pub(crate) fn invalid_target(path: &str, expected: &str, detail: impl fmt::Display) -> Self {
        failure(ResourceErrorKind::InvalidTarget, path, expected, None, detail)
    }
}

impl fmt::Display for ResourceLoadError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(&self.message)
    }
}

impl From<ResourceLoadError> for ResourceError {
    fn from(error: ResourceLoadError) -> Self {
        Self {
            kind: error.kind,
            path: error.path,
            expected_class: error.expected_class,
            actual_class: error.actual_class,
            message: error.message,
        }
    }
}

fn failure(
    kind: ResourceErrorKind,
    path: &str,
    expected: &str,
    actual_class: Option<String>,
    detail: impl fmt::Display,
) -> ResourceLoadError {
    ResourceLoadError {
        kind,
        path: path.into(),
        expected_class: expected.into(),
        actual_class,
        message: format!("cannot load {expected} '{path}': {detail}"),
    }
}

pub(crate) fn load_typed_resource(
    path: &str,
    expected: &str,
) -> Result<Gd<Resource>, ResourceLoadError> {
    use ResourceErrorKind::*;
    require_scene_thread().map_err(|error| failure(SceneUnavailable, path, expected, None, error))?;
    if path.is_empty() || path.contains('\0') {
        return Err(failure(InvalidPath, path, expected, None, "invalid resource path"));
    }
    // Query Godot, not the host filesystem: it knows about imports, cache,
    // resource UIDs, and resources inside a packed game.
    let game_path = GString::from(path);
    let mut loader = ResourceLoader::singleton();
    if !loader.exists(&game_path) {
        return Err(failure(Missing, path, expected, None, "resource not found"));
    }
    // No type hint: loading with the requested class could reject a resource
    // before we can distinguish its actual class from a broken asset.
    let resource = loader.load(&game_path).ok_or_else(|| {
        failure(LoadFailed, path, expected, None, "Godot could not load the resource")
    })?;
    if !resource.is_class(expected) {
        let actual = resource.get_class().to_string();
        let detail = format!("resource has type {actual}");
        return Err(failure(WrongType, path, expected, Some(actual), detail));
    }
    Ok(resource)
}

pub(crate) fn assign_resource(
    target: i64,
    path: &str,
    expected: &str,
    target_class: &str,
    setter: &str,
) -> Result<(), ResourceLoadError> {
    use ResourceErrorKind::*;
    require_scene_thread().map_err(|error| failure(SceneUnavailable, path, expected, None, error))?;
    let bad_target = |detail: String| ResourceLoadError::invalid_target(path, expected, detail);
    if !resolve(target).map_err(bad_target)?.is_class(target_class) {
        return Err(bad_target(format!("target node is not {target_class}")));
    }
    let resource = load_typed_resource(path, expected)?;
    // Loading can execute resource scripts. Re-resolve before mutating the target.
    resolve(target).map_err(bad_target)?
        .try_call(setter, &[resource.to_variant()])
        .map_err(|error| bad_target(error.to_string()))?;
    Ok(())
}

pub(crate) fn set_float(
    target: i64,
    parameter: &str,
    value: f64,
    isolate: bool,
) -> Result<(), String> {
    if parameter.is_empty() || parameter.contains('\0') {
        return Err("invalid shader parameter name".into());
    }
    let mut node = resolve(target)?;
    let mut material = node
        .try_call("get_material", &[])
        .map_err(|error| error.to_string())?
        .try_to::<Gd<Resource>>()
        .ok()
        .filter(|material| material.is_class("ShaderMaterial"))
        .ok_or_else(|| format!("Node2D {target} has no assigned ShaderMaterial"))?;
    if isolate {
        // Use the fallible engine call: gdext's convenience duplicate_resource
        // panics for resources whose script requires constructor arguments.
        material = material
            .try_call("duplicate", &[false.to_variant()])
            .map_err(|error| error.to_string())?
            .try_to::<Gd<Resource>>()
            .map_err(|_| format!("could not duplicate ShaderMaterial on Node2D {target}"))?;
    }
    material
        .try_call(
            "set_shader_parameter",
            &[StringName::from(parameter).to_variant(), value.to_variant()],
        )
        .map_err(|error| error.to_string())?;
    if isolate {
        resolve(target)?
            .try_call("set_material", &[material.to_variant()])
            .map_err(|error| error.to_string())?;
    }
    Ok(())
}
