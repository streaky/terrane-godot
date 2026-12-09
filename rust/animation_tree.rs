//! The minimal Godot projection omits AnimationTree. Resolve the tree on the
//! scene thread and write only its documented instance parameters.

use godot::prelude::*;

use crate::spatial::resolve_descendant;

// AnimationNodeOneShot.OneShotRequest in the engine API.
const FIRE: i64 = 1;
const FADE_OUT: i64 = 3;

pub(crate) fn set_blend(owner: i64, path: &str, parameter: &str, amount: f64) -> Result<(), String> {
    if !(0.0..=1.0).contains(&amount) {
        return Err("an animation blend amount must be finite and in [0, 1]".into());
    }
    set_parameter(owner, path, parameter, "blend_amount", amount.to_variant())
}

pub(crate) fn start_one_shot(owner: i64, path: &str, parameter: &str) -> Result<(), String> {
    set_parameter(owner, path, parameter, "request", FIRE.to_variant())
}

pub(crate) fn cancel_one_shot(owner: i64, path: &str, parameter: &str) -> Result<(), String> {
    set_parameter(owner, path, parameter, "request", FADE_OUT.to_variant())
}

fn set_parameter(
    owner: i64,
    path: &str,
    parameter: &str,
    field: &str,
    value: Variant,
) -> Result<(), String> {
    if parameter.is_empty() || parameter.contains(['/', '\0']) {
        return Err("an animation parameter must be one graph node name (not a property path)".into());
    }
    let mut tree = resolve_descendant(owner, path)?;
    if !tree.is_class("AnimationTree") {
        return Err(format!("node at '{path}' is not an AnimationTree"));
    }
    if !tree.is_inside_tree() {
        return Err(format!("AnimationTree '{path}' is detached"));
    }
    let property = StringName::from(format!("parameters/{parameter}/{field}").as_str());
    // A missing parameter reads as nil. Validate before mutating: Godot's
    // generic Object.set does not report an invalid property to the caller.
    if tree.get(&property).get_type() != value.get_type() {
        return Err(format!("AnimationTree '{path}' has no compatible '{property}' parameter"));
    }
    if field == "blend_amount" && !is_blend_two(&tree, parameter) {
        return Err(format!(
            "AnimationTree '{path}' parameter '{parameter}' must name an AnimationNodeBlend2"
        ));
    }
    tree.set(&property, &value);
    Ok(())
}

fn is_blend_two(tree: &Gd<Node>, name: &str) -> bool {
    let Some(mut graph) = tree
        .get("tree_root")
        .try_to::<Gd<Resource>>()
        .ok()
        .filter(|graph| graph.is_class("AnimationNodeBlendTree"))
    else {
        return false;
    };
    let args = [StringName::from(name).to_variant()];
    graph
        .try_call("has_node", &args)
        .is_ok_and(|found| matches!(found.try_to::<bool>(), Ok(true)))
        && graph
            .try_call("get_node", &args)
            .ok()
            .and_then(|node| node.try_to::<Gd<Resource>>().ok())
            .is_some_and(|node| node.is_class("AnimationNodeBlend2"))
}
