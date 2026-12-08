#![allow(unsafe_code, reason = "Godot's receiver-linked custom Callable callback ABI")]

//! Godot owns each callable and removes it from the signal when either node
//! dies. Source handles keep only the connection's identity. The GDExtension
//! callable constructor is not projected, and godot-rust's linked `FnMut`
//! wrapper would hold exclusive userdata across a reentrant callback. Remove
//! this bridge when source can construct a receiver-linked, shared-invocation
//! callable and recover its identity for disconnect without retaining it.

use std::ffi::c_void;
use std::panic::{AssertUnwindSafe, catch_unwind};
use std::sync::Arc;
use std::sync::atomic::{AtomicBool, AtomicI64, Ordering};

use godot::classes::{InputEvent, Object};
use godot::global::Error;
use godot::prelude::*;
use godot::sys::{self, GodotFfi};

use crate::godot_bridge::{godot_text, nonempty_name as signal_name};
use crate::scene_runtime::{live_scene_node, resolve, scene_active};

pub(crate) fn define(emitter: i64, name: &str) -> bool {
    let (Ok(mut object), Some(signal)) = (resolve(emitter), signal_name(name)) else {
        return false;
    };
    if object.has_signal(&signal) {
        return takes_string(&object, &signal);
    }

    let mut argument = VarDictionary::new();
    argument.set("name", "payload");
    argument.set("type", i64::from(VariantType::STRING.sys()));
    let arguments = VarArray::from(&[argument.to_variant()]);
    object
        .add_user_signal_ex(&GString::from(&signal))
        .arguments(&arguments)
        .done();
    object.has_signal(&signal)
}

pub(crate) fn connect(
    emitter: i64,
    name: &str,
    receiver: i64,
    callback: Arc<dyn Fn(String) + Send + Sync>,
) -> Option<i64> {
    let mut object = resolve(emitter).ok()?;
    let signal = signal_name(name)?;
    resolve(receiver).ok()?;
    if !takes_string(&object, &signal) {
        return None;
    }

    connect_slot(&mut object, &signal, receiver, Callback::Text(callback))
}

pub(crate) fn link_void(receiver: i64, callback: Arc<dyn Fn() + Send + Sync>) -> Callable {
    make_slot(receiver, Callback::Void(callback)).1
}

pub(crate) fn link_scene_lifecycle(receiver: i64, callback: fn(i64)) -> Callable {
    make_slot(receiver, Callback::SceneLifecycle(callback)).1
}

pub(crate) fn link_gui_input(
    receiver: i64,
    callback: Arc<dyn Fn(Gd<InputEvent>) + Send + Sync>,
) -> Callable {
    make_slot(receiver, Callback::GuiInput(callback)).1
}

pub(crate) fn link_variant(
    receiver: i64,
    callback: impl Fn(i64, &Variant) + Send + Sync + 'static,
) -> Callable {
    make_slot(receiver, Callback::Variant(Box::new(callback))).1
}

pub(crate) fn linked_serial(callable: &Callable) -> Option<i64> {
    callable_slot(callable).map(|slot| slot.serial)
}

fn connect_slot(
    object: &mut Object,
    signal: &StringName,
    receiver: i64,
    callback: Callback,
) -> Option<i64> {
    let (serial, callable) = make_slot(receiver, callback);
    (object.connect(signal, &callable) == Error::OK).then_some(serial)
}

fn make_slot(receiver: i64, callback: Callback) -> (i64, Callable) {
    static NEXT_SERIAL: AtomicI64 = AtomicI64::new(1);
    let serial = NEXT_SERIAL.fetch_add(1, Ordering::Relaxed);
    let callable = linked_callable(
        receiver.cast_unsigned(),
        Slot {
            serial,
            receiver,
            active: AtomicBool::new(true),
            callback,
        },
    );
    (serial, callable)
}

pub(crate) fn emit(emitter: i64, name: &str, payload: &str) -> bool {
    let (Ok(mut object), Some(signal)) = (resolve(emitter), signal_name(name)) else {
        return false;
    };
    if payload.contains('\0') || !takes_string(&object, &signal) {
        return false;
    }
    // Godot returns ERR_UNAVAILABLE when a declared script/class signal has
    // no connections. This is a successful send to an empty audience.
    matches!(
        object.emit_signal(&signal, &[godot_text(payload).to_variant()]),
        Error::OK | Error::ERR_UNAVAILABLE
    )
}

pub(crate) fn disconnect(emitter: i64, name: &str, serial: i64) -> bool {
    let (Ok(mut object), Some(signal)) = (resolve(emitter), signal_name(name)) else {
        return false;
    };
    for connection in object.get_signal_connection_list(&signal).iter_shared() {
        let Some(callable) = connection
            .get("callable")
            .and_then(|value| value.try_to::<Callable>().ok())
        else {
            continue;
        };
        if let Some(slot) = callable_slot(&callable).filter(|slot| slot.serial == serial) {
            // Godot snapshots the current connections for emission. Inactivate
            // this slot as well so a snapshot cannot invoke it after disconnect.
            slot.active.store(false, Ordering::Relaxed);
            object.disconnect(&signal, &callable);
            return true;
        }
    }
    false
}

fn takes_string(object: &Object, signal: &StringName) -> bool {
    if !object.has_signal(signal) {
        return false;
    }
    let expected = GString::from(signal);
    object.get_signal_list().iter_shared().any(|method| {
        method
            .get("name")
            .and_then(|value| value.try_to::<GString>().ok())
            .as_ref()
            == Some(&expected)
            && method
                .get("args")
                .and_then(|value| value.try_to::<AnyArray>().ok())
                .filter(|args| args.len() == 1)
                .and_then(|args| args.at(0).try_to::<VarDictionary>().ok())
                .and_then(|arg| arg.get("type"))
                .and_then(|kind| kind.try_to::<i64>().ok())
                == Some(i64::from(VariantType::STRING.sys()))
    })
}

struct Slot {
    serial: i64,
    receiver: i64,
    active: AtomicBool,
    callback: Callback,
}

enum Callback {
    Text(Arc<dyn Fn(String) + Send + Sync>),
    Void(Arc<dyn Fn() + Send + Sync>),
    SceneLifecycle(fn(i64)),
    GuiInput(Arc<dyn Fn(Gd<InputEvent>) + Send + Sync>),
    Variant(VariantHook),
}

type VariantHook = Box<dyn Fn(i64, &Variant) + Send + Sync>;

// Private ABI token: the engine returns our userdata only when this address
// matches. The address, not the value, identifies this callable implementation.
static CALLABLE_TAG: u8 = 0;

fn callable_tag() -> *mut c_void {
    std::ptr::from_ref(&CALLABLE_TAG).cast_mut().cast()
}

fn linked_callable(receiver: u64, slot: Slot) -> Callable {
    let mut info = sys::GDExtensionCallableCustomInfo2 {
        callable_userdata: Box::into_raw(Box::new(slot)).cast(),
        token: callable_tag(),
        object_id: receiver,
        call_func: Some(deliver),
        free_func: Some(free_slot),
        is_valid_func: None,
        hash_func: None,
        equal_func: None,
        less_than_func: None,
        to_string_func: None,
        get_argument_count_func: None,
    };
    // SAFETY: Godot initializes the Callable, copies `info`, and takes ownership
    // of its box through `free_slot`. All function pointers implement its ABI.
    unsafe {
        Callable::new_with_uninit(|ptr| sys::interface_fn!(callable_custom_create2)(ptr, &mut info))
    }
}

fn callable_slot(callable: &Callable) -> Option<&Slot> {
    // SAFETY: A non-null result identifies the box created by linked_callable.
    // The borrowed Callable keeps the userdata alive for the returned borrow.
    unsafe {
        sys::interface_fn!(callable_custom_get_userdata)(callable.sys(), callable_tag())
            .cast::<Slot>()
            .as_ref()
    }
}

unsafe extern "C" fn free_slot(userdata: *mut c_void) {
    // SAFETY: Godot releases its Callable userdata exactly once, after the last
    // engine reference. This is the pointer from Box::into_raw above.
    unsafe { drop(Box::from_raw(userdata.cast::<Slot>())) };
}

unsafe extern "C" fn deliver(
    userdata: *mut c_void,
    args: *const sys::GDExtensionConstVariantPtr,
    count: sys::GDExtensionInt,
    result: sys::GDExtensionVariantPtr,
    error: *mut sys::GDExtensionCallError,
) {
    // A sub-thread signal may call this raw ABI directly. Reject it without
    // invoking even the Variant constructor or touching its return value.
    if !scene_active() {
        // SAFETY: Godot supplies a writable call-error slot.
        unsafe { write_call_error(error, sys::GDEXTENSION_CALL_ERROR_INVALID_METHOD) };
        return;
    }
    let delivery = catch_unwind(AssertUnwindSafe(|| {
        // SAFETY: Godot supplies an initialized return Variant, which a
        // successfully invoked void callback replaces with nil.
        unsafe { Variant::nil().move_return_ptr(result.cast(), sys::PtrcallType::Standard) };
        // SAFETY: Godot keeps the Callable alive through this invocation. The
        // slot is shared, including across reentrant calls and disconnects.
        let slot = unsafe { &*userdata.cast::<Slot>() };
        if !slot.active.load(Ordering::Relaxed) {
            return;
        }
        if let Callback::SceneLifecycle(callback) = slot.callback {
            if count == 0 {
                callback(slot.receiver);
            }
            return;
        }
        let Some(receiver) = live_scene_node(slot.receiver) else {
            return;
        };
        match &slot.callback {
            Callback::Text(callback) if count == 1 => {
                // SAFETY: Godot provides one live Variant argument for the call.
                let payload = unsafe { &*(*args).cast::<Variant>() };
                if let Ok(text) = payload.try_to::<GString>() {
                    let callback = Arc::clone(callback);
                    callback(text.to_string());
                }
            }
            Callback::Void(callback) if count == 0 && receiver.is_inside_tree() => {
                let callback = Arc::clone(callback);
                callback();
            }
            Callback::GuiInput(callback) if count == 1 && receiver.is_inside_tree() => {
                // SAFETY: Godot provides one live Variant argument for the call.
                let event = unsafe { &*(*args).cast::<Variant>() };
                if let Ok(event) = event.try_to::<Gd<InputEvent>>() {
                    let callback = Arc::clone(callback);
                    callback(event);
                }
            }
            Callback::Variant(callback) if count == 1 => {
                // SAFETY: Godot provides one live Variant argument for the call.
                let payload = unsafe { &*(*args).cast::<Variant>() };
                callback(slot.serial, payload);
            }
            _ => {}
        }
    }));
    // SAFETY: Godot supplies a writable call-error slot.
    unsafe {
        write_call_error(
            error,
            if delivery.is_ok() {
                sys::GDEXTENSION_CALL_OK
            } else {
                sys::GDEXTENSION_CALL_ERROR_INVALID_METHOD
            },
        );
    }
}

unsafe fn write_call_error(
    error: *mut sys::GDExtensionCallError,
    code: sys::GDExtensionCallErrorType,
) {
    // SAFETY: The caller provides the writable ABI error slot.
    unsafe {
        error.write(sys::GDExtensionCallError {
            error: code,
            argument: 0,
            expected: 0,
        });
    }
}
