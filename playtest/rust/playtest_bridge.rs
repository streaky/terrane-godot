#![allow(unsafe_code, reason = "Godot requires an unsafe ExtensionLibrary implementation")]

//! The build-cost profile omits typed inspection of several scene classes.
//! Test-only registration and frame delivery need separate hooks; see the playtest row in
//! [adapter removal criteria](../../docs/coverage.md#when-to-remove-the-remaining-adapters).

use std::cell::{Cell, RefCell};
use std::sync::Arc;

use godot::classes::{ClassDb, Engine, Input, InputEvent, Node, Node2D, Node3D, Object, Os, RenderingServer, SceneTree, Time};
use godot::global::{Error, Key};
use godot::init::is_editor_hint;
use godot::obj::EngineEnum;
use godot::prelude::*;

use crate::{PlaytestColor, PlaytestOutcome, PlaytestPose3d, PlaytestPosition, PlaytestVector3d};

pub(crate) const PROCESS: i64 = 0;
pub(crate) const PHYSICS: i64 = 1;
pub(crate) const DRAW: i64 = 2;

type Frame = Arc<dyn Fn(i64) + Send + Sync>;

thread_local! {
    // Registration is synchronous at extension init. The root driver takes
    // ownership, and Godot disconnects its bound methods when it frees it.
    static PENDING: RefCell<Option<Frame>> = const { RefCell::new(None) };
    static ACTIVE: Cell<bool> = const { Cell::new(false) };
    static STOPPED: Cell<bool> = const { Cell::new(false) };
}

struct TerranePlaytestExtension;

#[gdextension(entry_symbol = terrane_godot_playtest_init)]
// SAFETY: godot-rust supplies the ABI entrypoint and invokes these hooks.
unsafe impl ExtensionLibrary for TerranePlaytestExtension {
    fn on_stage_init(stage: InitStage) {
        if stage == InitStage::Scene && !is_editor_hint() {
            // A package check has no main; the dynamic consumer supplies it.
            #[allow(dead_code, reason = "the dynamic consumer's main takes precedence")]
            fn main() {
                panic!("the Godot playtest extension requires a Terrane dynamic-library application");
            }
            {
                #[allow(unused_imports, reason = "a standalone package check has no main")]
                use crate::*;
                main();
            }
        }
    }

    fn on_stage_deinit(stage: InitStage) {
        if stage == InitStage::Scene {
            PENDING.take();
        }
    }
}

pub(crate) fn on_frame(callback: Frame) {
    PENDING.replace(Some(callback));
}

#[derive(GodotClass)]
#[class(base = Node, init)]
struct TerranePlaytestDriver {
    base: Base<Node>,
    callback: Option<Frame>,
}

#[godot_api]
impl INode for TerranePlaytestDriver {
    fn ready(&mut self) {
        let mut tree = self.base().get_tree();
        let Some(callback) = PENDING.take() else {
            godot_error!("Terrane playtest main did not register a frame callback");
            tree.quit_ex().exit_code(1).done();
            return;
        };
        self.callback = Some(callback);
        ACTIVE.set(true);
        STOPPED.set(false);
        let driver = self.to_gd();
        // SceneTree emits both signals even when its nodes are paused. Bind
        // the render signal directly so captures see the frame just drawn.
        for (mut emitter, signal, method) in [
            (tree.clone().upcast::<Object>(), "process_frame", "dispatch_process"),
            (tree.upcast::<Object>(), "physics_frame", "dispatch_physics"),
            (RenderingServer::singleton().upcast::<Object>(), "frame_post_draw", "dispatch_draw"),
        ] {
            if emitter.connect(signal, &driver.callable(method)) != Error::OK {
                fail(&format!("could not connect playtest to {signal}"));
                return;
            }
        }
    }

    fn exit_tree(&mut self) {
        if self.callback.take().is_some() {
            ACTIVE.set(false);
        }
    }
}

#[godot_api]
impl TerranePlaytestDriver {
    #[func]
    fn dispatch_process(&self) {
        self.dispatch(PROCESS);
    }

    #[func]
    fn dispatch_physics(&self) {
        self.dispatch(PHYSICS);
    }

    #[func]
    fn dispatch_draw(&self) {
        self.dispatch(DRAW);
    }

    fn dispatch(&self, frame: i64) {
        if !STOPPED.get() && let Some(callback) = &self.callback {
            callback(frame);
        }
    }
}

pub(crate) fn outcome<T>(result: Result<T, String>) -> PlaytestOutcome<T> {
    match result {
        Ok(value) => PlaytestOutcome::Success(value),
        Err(detail) => PlaytestOutcome::Failure(detail),
    }
}

fn require_active() -> Result<(), String> {
    if ACTIVE.get() {
        Ok(())
    } else {
        Err("playtest operation requires the active Godot scene thread".into())
    }
}

fn tree() -> Gd<SceneTree> {
    require_active().expect("playtest tree is only available on the active Godot scene thread");
    Engine::singleton()
        .get_main_loop()
        .and_then(|main_loop| main_loop.try_cast::<SceneTree>().ok())
        .expect("active playtest has a SceneTree")
}

fn find<T: GodotClass>(id: i64) -> Option<Gd<T>> {
    require_active().ok()?;
    Gd::<T>::try_from_instance_id(InstanceId::try_from_i64(id)?).ok()
}

fn lookup<T: GodotClass>(id: i64) -> Result<Gd<T>, String> {
    find(id).ok_or_else(|| format!("Godot object {id} is not a live {}", T::class_id()))
}

fn identity<T: GodotClass>(object: Option<Gd<T>>) -> i64 {
    object.map_or(0, |object| object.instance_id().to_i64())
}

fn object_id(value: Variant) -> i64 {
    value.object_id().map_or(0, InstanceId::to_i64)
}

fn call<T: FromGodot>(object: &mut Object, method: &str, args: &[Variant]) -> Result<T, String> {
    object
        .try_call(method, args)
        .map_err(|error| format!("{method}: {error}"))?
        .try_to::<T>()
        .map_err(|error| format!("{method}: {error}"))
}

pub(crate) fn current_scene() -> i64 {
    identity(tree().get_current_scene())
}

pub(crate) fn scene_path() -> String {
    tree().get_current_scene().map_or_else(String::new, |scene| scene.get_scene_file_path().to_string())
}

pub(crate) fn node(parent: i64, path: &str) -> i64 {
    identity(find::<Node>(parent).and_then(|parent| parent.get_node_or_null(&NodePath::from(path))))
}

pub(crate) fn is_live(id: i64) -> bool {
    ACTIVE.get() && InstanceId::try_from_i64(id).is_some_and(InstanceId::lookup_validity)
}

pub(crate) fn focus_owner() -> i64 {
    let mut root = tree().get_root();
    object_id(root.call("gui_get_focus_owner", &[]))
}

pub(crate) fn active_camera() -> i64 {
    let mut root = tree().get_root();
    object_id(root.call("get_camera_2d", &[]))
}

pub(crate) fn paused() -> bool {
    tree().is_paused()
}

pub(crate) fn key_code(key: Key) -> i64 {
    i64::from(key.ord())
}

pub(crate) fn key(logical: i64, physical: i64, pressed: bool, echo: bool) {
    require_active().expect("keyboard input requires the active Godot scene thread");
    send_key(logical, physical, 0, pressed, echo);
}

pub(crate) fn mouse_button(pressed: bool) {
    require_active().expect("mouse input requires the active Godot scene thread");
    let mut event = ClassDb::singleton()
        .instantiate("InputEventMouseButton")
        .to::<Gd<InputEvent>>();
    event.set("button_index", &1_i64.to_variant()); // MOUSE_BUTTON_LEFT
    event.set("pressed", &pressed.to_variant());
    send_input(&event);
}

pub(crate) fn mouse_motion(x: f64, y: f64) {
    require_active().expect("mouse input requires the active Godot scene thread");
    let mut event = ClassDb::singleton()
        .instantiate("InputEventMouseMotion")
        .to::<Gd<InputEvent>>();
    let relative = Vector2::new(x as f32, y as f32).to_variant();
    event.set("relative", &relative);
    event.set("screen_relative", &relative);
    send_input(&event);
}

pub(crate) fn mouse_captured() -> bool {
    Input::singleton().get_mouse_mode() == godot::classes::input::MouseMode::CAPTURED
}

pub(crate) fn type_text(text: &str) {
    require_active().expect("text input requires the active Godot scene thread");
    for character in text.chars() {
        let unicode = i64::from(u32::from(character));
        send_key(0, 0, unicode, true, false);
        send_key(0, 0, unicode, false, false);
    }
}

fn send_key(logical: i64, physical: i64, unicode: i64, pressed: bool, echo: bool) {
    let mut event = ClassDb::singleton()
        .instantiate("InputEventKey")
        .to::<Gd<InputEvent>>();
    event.set("keycode", &logical.to_variant());
    event.set("physical_keycode", &physical.to_variant());
    if unicode != 0 {
        event.set("unicode", &unicode.to_variant());
    }
    event.set("pressed", &pressed.to_variant());
    event.set("echo", &echo.to_variant());
    send_input(&event);
}

fn send_input(event: &Gd<InputEvent>) {
    let mut input = Input::singleton();
    input.parse_input_event(event);
    input.flush_buffered_events();
}

pub(crate) fn text(id: i64) -> Result<String, String> {
    let mut object = lookup::<Object>(id)?;
    call::<GString>(&mut object, "get_text", &[]).map(|value| value.to_string())
}

fn position_value(vector: Vector2) -> PlaytestPosition {
    PlaytestPosition { x: f64::from(vector.x), y: f64::from(vector.y) }
}

pub(crate) fn position(id: i64) -> Result<PlaytestPosition, String> {
    Ok(position_value(lookup::<Node2D>(id)?.get_global_position()))
}

fn vector_3d(vector: Vector3) -> PlaytestVector3d {
    PlaytestVector3d { x: f64::from(vector.x), y: f64::from(vector.y), z: f64::from(vector.z) }
}

pub(crate) fn pose_3d(id: i64) -> Result<PlaytestPose3d, String> {
    let transform = lookup::<Node3D>(id)?.get_global_transform();
    Ok(PlaytestPose3d::terrane_construct(
        vector_3d(transform.origin),
        vector_3d(transform.basis.col_a()),
        vector_3d(transform.basis.col_b()),
        vector_3d(transform.basis.col_c()),
    ))
}

pub(crate) fn visible_3d(id: i64) -> Result<bool, String> {
    Ok(lookup::<Node3D>(id)?.is_visible_in_tree())
}

pub(crate) fn mesh_emission(id: i64, surface: i64) -> Result<PlaytestColor, String> {
    let mut mesh = lookup::<Object>(id)?;
    let material: Gd<Object> = call(&mut mesh, "get_active_material", &[surface.to_variant()])?;
    let color = material
        .get("emission")
        .try_to::<Color>()
        .map_err(|_| format!("mesh {id} surface {surface} does not have an emission color"))?;
    let energy = if material.get("emission_enabled").to::<bool>() {
        material.get("emission_energy_multiplier").to::<f64>()
    } else {
        0.0
    };
    Ok(PlaytestColor {
        red: f64::from(color.r) * energy,
        green: f64::from(color.g) * energy,
        blue: f64::from(color.b) * energy,
    })
}

pub(crate) fn camera_center(id: i64) -> Result<PlaytestPosition, String> {
    let mut object = lookup::<Object>(id)?;
    call(&mut object, "get_screen_center_position", &[]).map(position_value)
}

fn check(error: Error, detail: impl FnOnce() -> String) -> Result<(), String> {
    if error == Error::OK {
        Ok(())
    } else {
        Err(format!("{}: {error:?}", detail()))
    }
}

pub(crate) fn change_scene(path: &str) -> Result<(), String> {
    check(tree().change_scene_to_file(path), || format!("could not load scene {path}"))
}

pub(crate) fn capture(path: &str) -> Result<(), String> {
    let mut root = tree().get_root();
    let mut texture = call::<Gd<Object>>(&mut root, "get_texture", &[])?;
    let mut image = call::<Gd<Object>>(&mut texture, "get_image", &[])?;
    if call::<bool>(&mut image, "is_empty", &[])? {
        return Err("viewport image is empty; capture requires a rendered frame".into());
    }
    let error = call::<Error>(&mut image, "save_png", &[GString::from(path).to_variant()])?;
    check(error, || format!("could not capture viewport to {path}"))
}

pub(crate) fn audio_playback(id: i64) -> Result<i64, String> {
    let mut object = lookup::<Object>(id)?;
    let playback: Variant = call(&mut object, "get_stream_playback", &[])?;
    Ok(object_id(playback))
}

pub(crate) fn user_args() -> Vec<String> {
    Os::singleton().get_cmdline_user_args().as_slice().iter().map(ToString::to_string).collect()
}

pub(crate) fn has_feature(feature: &str) -> bool {
    Os::singleton().has_feature(feature)
}

pub(crate) fn monotonic_ms() -> i64 {
    Time::singleton().get_ticks_msec() as i64
}

pub(crate) fn delay_ms(duration: i64) {
    Os::singleton().delay_msec(duration.clamp(0, i64::from(i32::MAX)) as i32);
}

pub(crate) fn quit(code: i64) {
    STOPPED.set(true);
    tree().quit_ex().exit_code(code as i32).done();
}

pub(crate) fn fail(message: &str) {
    godot_error!("{message}");
    quit(1);
}
