#![allow(unsafe_code, reason = "Godot requires an unsafe ExtensionLibrary implementation")]

//! Native registration, frame delivery, checked handles and dynamic calls.
//! See the playtest row in
//! [adapter removal criteria](../../docs/coverage.md#when-to-remove-the-remaining-adapters).

use std::cell::{Cell, RefCell};
use std::sync::Arc;

use godot::classes::{Engine, Node, Object, RenderingServer, SceneTree};
use godot::global::Error;
use godot::init::is_editor_hint;
use godot::prelude::*;

use crate::PlaytestOutcome;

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
        self.dispatch(crate::process_frame());
    }

    #[func]
    fn dispatch_physics(&self) {
        self.dispatch(crate::physics_frame());
    }

    #[func]
    fn dispatch_draw(&self) {
        self.dispatch(crate::draw_frame());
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

pub(crate) fn require_active() -> Result<(), String> {
    if ACTIVE.get() {
        Ok(())
    } else {
        Err("playtest operation requires the active Godot scene thread".into())
    }
}

pub(crate) fn tree() -> Gd<SceneTree> {
    require_active().expect("playtest tree is only available on the active Godot scene thread");
    Engine::singleton()
        .get_main_loop()
        .and_then(|main_loop| main_loop.try_cast::<SceneTree>().ok())
        .expect("active playtest has a SceneTree")
}

pub(crate) fn find<T: GodotClass>(id: i64) -> Option<Gd<T>> {
    require_active().ok()?;
    Gd::<T>::try_from_instance_id(InstanceId::try_from_i64(id)?).ok()
}

pub(crate) fn lookup<T: GodotClass>(id: i64) -> Result<Gd<T>, String> {
    find(id).ok_or_else(|| format!("Godot object {id} is not a live {}", T::class_id()))
}

pub(crate) fn identity<T: GodotClass>(object: Option<Gd<T>>) -> i64 {
    object.map_or(0, |object| object.instance_id().to_i64())
}

pub(crate) fn object_id(value: Variant) -> i64 {
    value.object_id().map_or(0, InstanceId::to_i64)
}

pub(crate) fn call<T: FromGodot>(object: &mut Object, method: &str, args: &[Variant]) -> Result<T, String> {
    object
        .try_call(method, args)
        .map_err(|error| format!("{method}: {error}"))?
        .try_to::<T>()
        .map_err(|error| format!("{method}: {error}"))
}

pub(crate) fn active() -> bool {
    ACTIVE.get()
}

pub(crate) fn quit(code: i64) {
    STOPPED.set(true);
    tree().quit_ex().exit_code(code as i32).done();
}

pub(crate) fn fail(message: &str) {
    godot_error!("{message}");
    quit(1);
}
