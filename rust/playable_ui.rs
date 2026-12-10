//! The build-cost profile omits typed control and timer calls. Native hooks also
//! provide input delivery and receiver-linked callbacks; see `playable_ui` in
//! [adapter removal criteria](../docs/coverage.md#when-to-remove-the-remaining-adapters).

use std::cell::{Cell, RefCell};
use std::collections::HashMap;
use std::sync::Arc;
use std::sync::atomic::{AtomicI64, Ordering};

use godot::classes::input::MouseMode;
use godot::classes::node::ProcessMode;
use godot::classes::notify::NodeNotification;
use godot::classes::{CanvasItem, INode, INode2D, Input, InputEvent, Node, Node2D};
use godot::global::{Error, MouseButton};
use godot::init::is_editor_hint;
use godot::prelude::*;

use crate::SceneNode2d;
use crate::scene_runtime::{
    find, is_dying, live_scene_node, require_scene_thread, resolve, resolve_descendant,
};
use crate::scene_signals::{link_gui_input, link_void};

type ReadyHook = Arc<dyn Fn(SceneNode2d) + Send + Sync>;
type KeyHook = Arc<dyn Fn(i64, bool, bool) -> bool + Send + Sync>;
type VoidHook = Arc<dyn Fn() + Send + Sync>;
type MotionHook = Arc<dyn Fn(f64, f64) -> bool + Send + Sync>;
type PrimaryHook = Arc<dyn Fn(bool) -> bool + Send + Sync>;

thread_local! {
    static READY: RefCell<HashMap<StringName, ReadyHook>> = RefCell::default();
}

#[derive(Clone, Copy)]
struct PointerCapture {
    listener: i64,
    previous: MouseMode,
}

thread_local! {
    // The Godot mouse mode is shared, so only the listener that acquired it
    // may restore it. No callbacks or scene references live in this slot.
    static POINTER_CAPTURE: Cell<Option<PointerCapture>> = const { Cell::new(None) };
}

pub(crate) fn register_ready(name: &str, callback: ReadyHook) -> bool {
    if require_scene_thread().is_err() || name.is_empty() || name.contains('\0') {
        return false;
    }
    let name = StringName::from(name);
    READY.with_borrow_mut(|hooks| {
        if let std::collections::hash_map::Entry::Vacant(entry) = hooks.entry(name) {
            entry.insert(callback);
            true
        } else {
            false
        }
    })
}

pub(crate) fn end() {
    READY.with(|hooks| drop(hooks.take()));
    if let Some(capture) = POINTER_CAPTURE.with(Cell::take) {
        restore_mouse_mode(capture.previous);
    }
}

#[derive(GodotClass)]
#[class(base = Node2D, init)]
struct TerraneUiNode2D {
    base: Base<Node2D>,
    #[export]
    behavior: StringName,
}

#[godot_api]
impl INode2D for TerraneUiNode2D {
    fn ready(&mut self) {
        if is_editor_hint() {
            return;
        }
        let Some(callback) = READY.with_borrow(|hooks| hooks.get(&self.behavior).cloned()) else {
            godot_error!(
                "TerraneUiNode2D: unregistered ready behavior `{}`",
                self.behavior
            );
            return;
        };
        let id = self.base().instance_id().to_i64();
        // Let synchronous engine operations reenter the native object while the
        // user callback runs, without carrying the registry borrow into it.
        let _guard = self.base_mut();
        callback(SceneNode2d { id });
    }
}

pub(crate) fn connect_key(
    owner: i64,
    unhandled: bool,
    physical: bool,
    callback: KeyHook,
    on_interrupted: Option<VoidHook>,
) -> bool {
    if require_scene_thread().is_err() {
        return false;
    }
    let Some(mut parent) = live_scene_node(owner) else {
        return false;
    };
    let listener = Gd::<TerraneKeyboardListener>::from_init_fn(|base| TerraneKeyboardListener {
        base,
        owner,
        unhandled,
        physical,
        callback,
        on_interrupted,
    });
    // The listener inherits the owner's process mode and is freed with it.
    parent.add_child(&listener);
    let attached = listener.get_parent().is_some();
    if !attached {
        listener.free();
    }
    attached
}

#[derive(GodotClass)]
#[class(base = Node, no_init)]
struct TerraneKeyboardListener {
    base: Base<Node>,
    owner: i64,
    unhandled: bool,
    physical: bool,
    callback: KeyHook,
    on_interrupted: Option<VoidHook>,
}

#[godot_api]
impl INode for TerraneKeyboardListener {
    fn ready(&mut self) {
        let unhandled = self.unhandled;
        self.base_mut().set_process_input(!unhandled);
        self.base_mut().set_process_unhandled_input(unhandled);
    }

    fn input(&mut self, event: Gd<InputEvent>) {
        self.deliver(event);
    }

    fn unhandled_input(&mut self, event: Gd<InputEvent>) {
        self.deliver(event);
    }

    fn on_notification(&mut self, what: NodeNotification) {
        if interrupts_input(what)
            && let Some(callback) = &self.on_interrupted
            && require_scene_thread().is_ok()
            && !is_dying(&self.base())
        {
            let callback = Arc::clone(callback);
            let _guard = self.base_mut();
            callback();
        }
    }
}

fn interrupts_input(what: NodeNotification) -> bool {
    use NodeNotification as Notice;
    matches!(
        what,
        Notice::PAUSED
            | Notice::DISABLED
            | Notice::WM_WINDOW_FOCUS_OUT
            | Notice::APPLICATION_FOCUS_OUT
    )
}

impl TerraneKeyboardListener {
    fn deliver(&mut self, mut event: Gd<InputEvent>) {
        if !event.is_class("InputEventKey")
            || require_scene_thread().is_err()
            || live_scene_node(self.owner).is_none()
        {
            return;
        }
        let Some(mut viewport) = self.base().get_viewport() else {
            return;
        };
        let method = if self.physical {
            "get_physical_keycode"
        } else {
            "get_keycode"
        };
        let Some(keycode) = event
            .try_call(method, &[])
            .ok()
            .and_then(|value| value.try_to::<i64>().ok())
        else {
            return;
        };
        let callback = Arc::clone(&self.callback);
        // Keep the current viewport even if the callback replaces its scene.
        let _guard = self.base_mut();
        if callback(keycode, event.is_pressed(), event.is_echo()) {
            viewport.set_input_as_handled();
        }
    }
}

pub(crate) fn connect_pointer(
    owner: i64,
    motion: MotionHook,
    primary: PrimaryHook,
    on_interrupted: VoidHook,
) -> Option<i64> {
    require_scene_thread().ok()?;
    let mut parent = live_scene_node(owner)?;
    let listener = Gd::<TerranePointerListener>::from_init_fn(|base| TerranePointerListener {
        base,
        motion,
        primary,
        on_interrupted,
    });
    parent.add_child(&listener);
    if listener.get_parent().is_none() {
        listener.free();
        return None;
    }
    Some(listener.instance_id().to_i64())
}

pub(crate) fn capture_pointer(id: i64) -> bool {
    if require_scene_thread().is_err() {
        return false;
    }
    let Some(listener) = live_scene_node(id) else {
        return false;
    };
    if !listener.is_inside_tree() || !listener.can_process() || !focused(&listener) {
        return false;
    }
    POINTER_CAPTURE.with(|slot| {
        let mut input = Input::singleton();
        let mode = input.get_mouse_mode();
        let capture = match slot.get() {
            Some(capture) if capture.listener != id => return false,
            Some(_) if mode == MouseMode::CAPTURED => return true,
            Some(capture) => capture, // Re-enter capture without losing the original mode.
            None if mode == MouseMode::CAPTURED => return false, // A non-Terrane owner.
            None => PointerCapture { listener: id, previous: mode },
        };
        input.set_mouse_mode(MouseMode::CAPTURED);
        if input.get_mouse_mode() != MouseMode::CAPTURED {
            return false;
        }
        slot.set(Some(capture));
        true
    })
}

pub(crate) fn pointer_captured(id: i64) -> bool {
    require_scene_thread().is_ok()
        && capture_owner() == Some(id)
        && mouse_is_captured()
        && live_scene_node(id).is_some()
}

pub(crate) fn release_pointer(id: i64) -> bool {
    require_scene_thread().is_ok() && release_capture(id)
}

fn capture_owner() -> Option<i64> {
    POINTER_CAPTURE.with(|slot| slot.get().map(|capture| capture.listener))
}

fn mouse_is_captured() -> bool {
    Input::singleton().get_mouse_mode() == MouseMode::CAPTURED
}

fn release_capture(id: i64) -> bool {
    let Some(capture) = POINTER_CAPTURE.with(|slot| {
        slot.get()
            .filter(|capture| capture.listener == id)
            .and_then(|_| slot.take())
    }) else {
        return false;
    };
    restore_mouse_mode(capture.previous);
    true
}

fn restore_mouse_mode(previous: MouseMode) {
    let mut input = Input::singleton();
    if input.get_mouse_mode() == MouseMode::CAPTURED {
        input.set_mouse_mode(previous);
    }
}

fn focused(node: &Node) -> bool {
    node.get_window().is_some_and(|window| window.has_focus())
}

#[derive(GodotClass)]
#[class(base = Node, no_init)]
struct TerranePointerListener {
    base: Base<Node>,
    motion: MotionHook,
    primary: PrimaryHook,
    on_interrupted: VoidHook,
}

#[godot_api]
impl INode for TerranePointerListener {
    fn input(&mut self, mut event: Gd<InputEvent>) {
        let motion = event.is_class("InputEventMouseMotion");
        if !motion && !event.is_class("InputEventMouseButton") {
            return;
        }
        if require_scene_thread().is_err() {
            return;
        }
        let id = self.base().instance_id().to_i64();
        let capture = capture_owner();
        if capture.is_some_and(|owner| owner != id)
            || (motion && (capture.is_none() || !mouse_is_captured()))
        {
            return;
        }
        if !focused(&self.base()) || is_dying(&self.base()) {
            return;
        }
        let Some(mut viewport) = self.base().get_viewport() else {
            return;
        };
        let handled = if motion {
            let Some(relative) = event
                .try_call("get_screen_relative", &[])
                .ok()
                .and_then(|value| value.try_to::<Vector2>().ok())
            else {
                return;
            };
            let callback = Arc::clone(&self.motion);
            let _guard = self.base_mut();
            callback(relative.x.into(), relative.y.into())
        } else {
            let button = event
                .try_call("get_button_index", &[])
                .ok()
                .and_then(|value| value.try_to::<MouseButton>().ok());
            if button != Some(MouseButton::LEFT) {
                return;
            }
            let callback = Arc::clone(&self.primary);
            let _guard = self.base_mut();
            callback(event.is_pressed())
        };
        if handled && viewport.is_instance_valid() {
            viewport.set_input_as_handled();
        }
    }

    fn on_notification(&mut self, what: NodeNotification) {
        if interrupts_input(what)
            && require_scene_thread().is_ok()
            && self.base().is_inside_tree()
        {
            release_capture(self.base().instance_id().to_i64());
            if is_dying(&self.base()) {
                return;
            }
            let callback = Arc::clone(&self.on_interrupted);
            let _guard = self.base_mut();
            callback();
        }
    }

    fn exit_tree(&mut self) {
        release_capture(self.base().instance_id().to_i64());
    }
}

pub(crate) fn connect_button(owner: i64, path: &str, callback: VoidHook) -> bool {
    let Some(button) = resolve_descendant(owner, path)
        .ok()
        .filter(|node| node.is_class("BaseButton"))
    else {
        return false;
    };
    connect_button_target(button, owner, callback).is_ok()
}

fn resolve_view_button(id: i64) -> Result<Gd<CanvasItem>, String> {
    require_scene_thread()?;
    find::<CanvasItem>(id)
        .filter(|node| node.is_class("Button") && !is_dying(node))
        .ok_or_else(|| format!("Button {id} is stale or queued for deletion"))
}

pub(crate) fn focus_view_button(id: i64) -> Result<(), String> {
    // Control.FocusMode.FOCUS_NONE (omitted by minimal gdext).
    const FOCUS_NONE: i64 = 0;

    let mut button = resolve_view_button(id)?;
    let focus_error = |detail: &str| format!("could not focus Button {id}: {detail}");
    if !button.is_inside_tree() {
        return Err(focus_error("not inside the scene tree"));
    }
    if !button.is_visible_in_tree() {
        return Err(focus_error("not visible in the scene tree"));
    }
    let mode = button
        .try_call("get_focus_mode_with_override", &[])
        .map_err(|error| format!("could not read focus mode for Button {id}: {error}"))?
        .try_to::<i64>()
        .map_err(|error| format!("could not read focus mode for Button {id}: {error}"))?;
    if mode == FOCUS_NONE {
        return Err(focus_error("focus mode is None"));
    }
    button
        .try_call("grab_focus", &[])
        .map_err(|error| format!("could not focus Button {id}: {error}"))?;
    if !button.is_instance_valid() || control_flag(&mut button, "has_focus") != Some(true) {
        return Err(focus_error("focus was not taken"));
    }
    Ok(())
}

pub(crate) fn set_view_button_visible(id: i64, visible: bool) -> Result<(), String> {
    let mut canvas_item = resolve_view_button(id)?;
    crate::write_ui_visibility(&mut canvas_item, visible);
    Ok(())
}

pub(crate) fn connect_view_button(id: i64, callback: VoidHook) -> Result<(), String> {
    connect_button_target(resolve_view_button(id)?.upcast(), id, callback)
        .map_err(|detail| format!("could not connect Button {id}: {detail}"))
}

fn connect_button_target(
    mut button: Gd<Node>,
    receiver: i64,
    callback: VoidHook,
) -> Result<(), &'static str> {
    let event_id = Arc::new(AtomicI64::new(0));
    let button_id = button.instance_id();
    let pending = Arc::clone(&event_id);
    let observe = link_gui_input(
        receiver,
        Arc::new(move |event| {
            // BaseButton handles this built-in action in its native GUI
            // handler, after gui_input is emitted. Don't intercept it here.
            if !event.is_echo() && event.is_action_ex("ui_accept").exact_match(true).done() {
                let Ok(mut button) = Gd::<Node>::try_from_instance_id(button_id) else {
                    return;
                };
                if control_flag(&mut button, "has_focus") == Some(true)
                    && control_flag(&mut button, "is_disabled") == Some(false)
                {
                    pending.store(event.instance_id().to_i64(), Ordering::Relaxed);
                }
            }
        }),
    );
    let pressed = link_void(receiver, callback);
    if button.connect("gui_input", &observe) != Error::OK {
        return Err("could not observe gui_input");
    }
    if button.connect("pressed", &pressed) != Error::OK {
        button.disconnect("gui_input", &observe);
        return Err("could not connect pressed signal");
    }
    let mut guard =
        Gd::<TerraneButtonInput>::from_init_fn(|base| TerraneButtonInput { base, event_id });
    guard.set_process_mode(ProcessMode::ALWAYS);
    button.add_child(&guard);
    if guard.get_parent().is_none() {
        guard.free();
        button.disconnect("pressed", &pressed);
        button.disconnect("gui_input", &observe);
        return Err("could not attach input guard");
    }
    Ok(())
}

fn control_flag(node: &mut Node, method: &str) -> Option<bool> {
    node.try_call(method, &[]).ok()?.try_to::<bool>().ok()
}

// Only the exact event delivered to the focused button can be consumed. The
// shortcut stage runs after native GUI processing, even if the callback hid
// the button, but before gameplay's unhandled-input stage.
#[derive(GodotClass)]
#[class(base = Node, no_init)]
struct TerraneButtonInput {
    base: Base<Node>,
    event_id: Arc<AtomicI64>,
}

#[godot_api]
impl INode for TerraneButtonInput {
    fn input(&mut self, _event: Gd<InputEvent>) {
        self.event_id.store(0, Ordering::Relaxed);
    }

    fn shortcut_input(&mut self, event: Gd<InputEvent>) {
        if self.event_id.swap(0, Ordering::Relaxed) == event.instance_id().to_i64()
            && let Some(mut viewport) = self.base().get_viewport()
        {
            viewport.set_input_as_handled();
        }
    }
}

pub(crate) fn connect_timer(owner: i64, path: &str, callback: VoidHook) -> bool {
    let Some(mut timer) = resolve_descendant(owner, path)
        .ok()
        .filter(|node| node.is_class("Timer"))
    else {
        return false;
    };
    timer.connect("timeout", &link_void(owner, callback)) == Error::OK
}

pub(crate) fn start_timer(owner: i64, path: &str) -> bool {
    let Some(mut timer) = resolve_descendant(owner, path)
        .ok()
        .filter(|node| node.is_class("Timer") && node.is_inside_tree())
    else {
        return false;
    };
    timer.try_call("start", &[]).is_ok()
}

pub(crate) fn focus(owner: i64, path: &str, grab: bool) -> bool {
    let Some(mut node) = control(owner, path) else {
        return false;
    };
    let method = if grab { "grab_focus" } else { "release_focus" };
    node.try_call(method, &[]).is_ok()
}

pub(crate) fn set_visible(owner: i64, path: &str, visible: bool) -> bool {
    let Some(node) = control(owner, path) else {
        return false;
    };
    let Ok(mut canvas_item) = node.try_cast::<godot::classes::CanvasItem>() else {
        return false;
    };
    crate::write_ui_visibility(&mut canvas_item, visible);
    true
}

pub(crate) fn set_text(owner: i64, path: &str, text: &str) -> bool {
    control(owner, path).is_some_and(|node| write_text(node, text).is_ok())
}

pub(crate) fn set_view_button_text(id: i64, text: &str) -> Result<(), String> {
    write_text(resolve_view_button(id)?.upcast(), text)
}

pub(crate) fn view_text(id: i64) -> Result<String, String> {
    let value = resolve_text_view(id)?
        .try_call("get_text", &[])
        .map_err(|error| format!("could not get text for control {id}: {error}"))?;
    value
        .try_to::<GString>()
        .map(|text| text.to_string())
        .map_err(|error| format!("could not read text for control {id}: {error}"))
}

pub(crate) fn set_view_text(id: i64, text: &str) -> Result<(), String> {
    write_text(resolve_text_view(id)?, text)
}

pub(crate) fn set_view_placeholder(id: i64, text: &str) -> Result<(), String> {
    let mut node = resolve_text_view(id)?;
    if !node.is_class("LineEdit") {
        return Err(format!("text control {id} is not a LineEdit"));
    }
    if text.contains('\0') {
        return Err("placeholder text contains NUL".into());
    }
    node.try_call("set_placeholder", &[GString::from(text).to_variant()])
        .map(|_| ())
        .map_err(|error| format!("could not set LineEdit {id} placeholder: {error}"))
}

// Only typed Label and LineEdit binding creates these handles.
fn resolve_text_view(id: i64) -> Result<Gd<Node>, String> {
    require_scene_thread()?;
    live_scene_node(id).ok_or_else(|| format!("text control {id} is stale or queued for deletion"))
}

fn write_text(mut node: Gd<Node>, text: &str) -> Result<(), String> {
    if text.contains('\0') {
        return Err("control text contains NUL".into());
    }
    node.try_call("set_text", &[GString::from(text).to_variant()])
        .map(|_| ())
        .map_err(|error| format!("could not set text for control {}: {error}", node.instance_id()))
}

fn control(owner: i64, path: &str) -> Option<Gd<Node>> {
    resolve_descendant(owner, path)
        .ok()
        .filter(|node| node.is_class("Control"))
}

// The minimal bindings omit CanvasLayer, so resolve the layer by path, check
// its engine class, and dispatch its visibility setter dynamically. Replace
// this bridge when Terrane can resolve checked descendants, downcast to a
// projected CanvasLayer, and call its typed setter.
pub(crate) fn set_spatial_layer_visible(owner: i64, path: &str, visible: bool) -> Result<(), String> {
    let mut layer = crate::spatial::resolve_descendant(owner, path)?;
    if !layer.is_class("CanvasLayer") {
        return Err(format!("'{path}' is not a CanvasLayer"));
    }
    layer.try_call("set_visible", &[visible.to_variant()])
        .map(|_| ())
        .map_err(|error| format!("could not change '{path}' visibility: {error}"))
}

pub(crate) fn set_paused(owner: i64, paused: bool) -> bool {
    let Some(mut tree) = owner_tree(owner) else {
        return false;
    };
    crate::write_ui_paused(&mut tree, paused);
    true
}

pub(crate) fn change_scene(owner: i64, path: &str) -> bool {
    if path.is_empty() || path.contains('\0') {
        return false;
    }
    let Some(mut tree) = owner_tree(owner) else {
        return false;
    };
    tree.change_scene_to_file(&GString::from(path)) == Error::OK
}

fn owner_tree(owner: i64) -> Option<Gd<godot::classes::SceneTree>> {
    let node = resolve(owner).ok()?;
    node.is_inside_tree().then(|| node.get_tree())
}
