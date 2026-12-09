#![allow(unsafe_code, reason = "the minimal Godot bindings omit these native methods")]

use godot::prelude::*;
use godot::sys::{self, GodotFfi};

pub(crate) struct NativeMethod {
    name: &'static str,
    bind: sys::GDExtensionMethodBindPtr,
}

impl NativeMethod {
    pub(crate) fn bind(class: &StringName, name: &'static str, hash: i64) -> Result<Self, String> {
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

    /// The receiver must be live and an instance of the bind's declaring class.
    /// Godot validates the Variant arguments.
    pub(crate) unsafe fn call<T: GodotClass, const N: usize>(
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
                "Godot rejected native method {} (code {})",
                self.name, error.error
            ));
        }
        Ok(value)
    }
}
