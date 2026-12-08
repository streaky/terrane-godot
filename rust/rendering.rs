//! The minimal profile omits typed Light3D, WorldEnvironment and Environment
//! calls. Keep concrete class checks and fallible Variant calls at this boundary.

use godot::classes::{Object, Resource};
use godot::prelude::*;

use crate::RenderColor;
use crate::scene_runtime::{live_scene_node, require_scene_thread};

// Light3D.Param.PARAM_ENERGY is shared by the engine getter and setter.
const LIGHT_ENERGY: i64 = 0;

#[derive(Clone, Copy)]
pub(crate) enum Property {
    LightColor,
    LightEnergy,
    AmbientColor,
    AmbientEnergy,
    BackgroundColor,
    BackgroundEnergy,
}

impl Property {
    fn target(self, id: i64) -> Result<Gd<Object>, String> {
        let light = matches!(self, Self::LightColor | Self::LightEnergy);
        let expected = if light { "DirectionalLight3D" } else { "WorldEnvironment" };
        require_scene_thread()?;
        let mut node = live_scene_node(id)
            .ok_or_else(|| format!("{expected} {id} is stale or queued for deletion"))?;
        if !node.is_class(expected) {
            return Err(format!("Expected {expected} for node {id}, found {}", node.get_class()));
        }
        if light {
            return Ok(node.upcast());
        }
        let resource = node.try_call("get_environment", &[]).map_err(|error| error.to_string())?;
        let environment = resource
            .try_to::<Gd<Resource>>()
            .ok()
            .filter(|environment| environment.is_class("Environment"))
            .ok_or_else(|| format!("WorldEnvironment {id} has no assigned Environment"))?;
        Ok(environment.upcast())
    }

    fn methods(self) -> (&'static str, &'static str) {
        match self {
            Self::LightColor => ("get_color", "set_color"),
            Self::LightEnergy => ("get_param", "set_param"),
            Self::AmbientColor => ("get_ambient_light_color", "set_ambient_light_color"),
            Self::AmbientEnergy => ("get_ambient_light_energy", "set_ambient_light_energy"),
            Self::BackgroundColor => ("get_bg_color", "set_bg_color"),
            Self::BackgroundEnergy => ("get_bg_energy_multiplier", "set_bg_energy_multiplier"),
        }
    }

    fn get(self, id: i64) -> Result<Variant, String> {
        let mut target = self.target(id)?;
        let method = self.methods().0;
        let result = if matches!(self, Self::LightEnergy) {
            target.try_call(method, &[LIGHT_ENERGY.to_variant()])
        } else {
            target.try_call(method, &[])
        };
        result.map_err(|error| error.to_string())
    }

    fn set(self, id: i64, value: Variant) -> Result<(), String> {
        let mut target = self.target(id)?;
        let method = self.methods().1;
        let result = if matches!(self, Self::LightEnergy) {
            target.try_call(method, &[LIGHT_ENERGY.to_variant(), value])
        } else {
            target.try_call(method, &[value])
        };
        result.map(|_| ()).map_err(|error| error.to_string())
    }

    pub(crate) fn color(self, id: i64) -> Result<RenderColor, String> {
        let value = self.get(id)?.try_to::<Color>().map_err(|error| error.to_string())?;
        Ok(RenderColor { red: value.r.into(), green: value.g.into(), blue: value.b.into() })
    }

    pub(crate) fn set_color(self, id: i64, color: RenderColor) -> Result<(), String> {
        let [r, g, b] = [color.red, color.green, color.blue];
        if ![r, g, b].into_iter().all(valid_component) {
            return Err("Render color requires finite, nonnegative components within float32 range".into());
        }
        self.set(id, Color::from_rgba(r as f32, g as f32, b as f32, 1.0).to_variant())
    }

    pub(crate) fn energy(self, id: i64) -> Result<f64, String> {
        self.get(id)?.try_to::<f64>().map_err(|error| error.to_string())
    }

    pub(crate) fn set_energy(self, id: i64, value: f64) -> Result<(), String> {
        if !valid_component(value) {
            return Err("Render energy requires a finite, nonnegative value within float32 range".into());
        }
        self.set(id, value.to_variant())
    }
}

fn valid_component(value: f64) -> bool {
    (0.0..=f64::from(f32::MAX)).contains(&value)
}
