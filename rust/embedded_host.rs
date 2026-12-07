#![allow(unsafe_code, reason = "the Linux dynamic loader and Godot's libgodot ABI are native interfaces")]

//! Godot 4.7.2's Linux shared-library lifecycle is not projected. Keep the
//! loader, opaque instance and frame pump private until the generated boundary
//! can manage them; the Terrane caller only supplies setup and scene policy.

use crate::EmbeddedAction;

pub(crate) fn run(
    engine_library: &str,
    project_directory: &str,
    headless: bool,
    setup: impl FnOnce() + 'static,
    scene_changed: impl FnMut(String) -> EmbeddedAction,
) -> Result<(), String> {
    #[cfg(target_os = "linux")]
    return linux::run(engine_library, project_directory, headless, setup, scene_changed);
    #[cfg(not(target_os = "linux"))]
    {
        let _ = (engine_library, project_directory, headless, setup, scene_changed);
        Err("embedded Godot is supported only on Linux".into())
    }
}

#[cfg(target_os = "linux")]
pub(crate) use linux::initialize_behaviors;

#[cfg(target_os = "linux")]
mod linux {
    use std::cell::{Cell, RefCell};
    use std::env;
    use std::ffi::{CStr, CString, c_char, c_int, c_void};
    use std::os::unix::ffi::OsStrExt;
    use std::panic::{self, AssertUnwindSafe};
    use std::path::{Path, PathBuf};
    use std::ptr::{self, NonNull};
    use std::rc::Rc;
    use std::sync::atomic::{AtomicBool, Ordering};

    use godot::builtin::{GString, StringName};
    use godot::classes::{Engine, Node, SceneTree};
    use godot::global::Error;
    use godot::obj::Singleton;
    use godot::sys;

    use super::EmbeddedAction;
    use crate::godot_bridge::EMBEDDED_ENTRYPOINT;

    // Godot's Linux implementation supports a single initialization per process,
    // even after destroy or a failed create. Claim only immediately before create.
    static CREATE_ATTEMPTED: AtomicBool = AtomicBool::new(false);

    enum Setup {
        Pending(Box<dyn FnOnce()>),
        Running,
        Complete(Result<(), String>),
    }

    thread_local! {
        static SETUP: RefCell<Option<Setup>> = const { RefCell::new(None) };
    }

    pub(crate) fn initialize_behaviors() -> bool {
        let state = SETUP.with_borrow_mut(|slot| {
            slot.as_mut().map(|state| std::mem::replace(state, Setup::Running))
        });
        let Some(state) = state else { return false };
        let state = match state {
            Setup::Pending(setup) => Setup::Complete(
                panic::catch_unwind(AssertUnwindSafe(setup))
                    .map_err(|_| "embedded Godot behavior setup panicked".into()),
            ),
            state => state,
        };
        SETUP.with_borrow_mut(|slot| *slot = Some(state));
        true
    }

    struct SetupScope;

    impl SetupScope {
        fn setup_result(&self) -> Result<(), String> {
            let state = SETUP.with_borrow_mut(|slot| slot.replace(Setup::Running));
            match state {
                Some(Setup::Complete(result)) => result,
                _ => Err("Godot did not initialize the embedded behavior registry".into()),
            }
        }
    }

    impl Drop for SetupScope {
        fn drop(&mut self) {
            SETUP.with_borrow_mut(|slot| *slot = None);
        }
    }

    pub(super) fn run(
        engine_library: &str,
        project_directory: &str,
        headless: bool,
        setup: impl FnOnce() + 'static,
        scene_changed: impl FnMut(String) -> EmbeddedAction,
    ) -> Result<(), String> {
        // SAFETY: These libc calls have no preconditions. Only the main thread has
        // a Linux thread ID equal to the process ID.
        if unsafe { gettid() != getpid() } {
            return Err("embedded Godot must run on the process main thread".into());
        }
        if CREATE_ATTEMPTED.load(Ordering::Relaxed) || godot::init::is_class_available::<Node>() {
            return Err("embedded Godot cannot start inside an active or previously run engine".into());
        }

        let project = Path::new(project_directory).join("project.godot");
        if !project.is_file() {
            return Err(format!("Godot project file '{}' is missing or not a file", project.display()));
        }
        let engine = Library::open(engine_library)?;
        let (create, destroy) = engine.entrypoints()?;
        let mut arguments = Arguments::new(project_directory, headless)?;
        let mut cwd = WorkingDirectory(Some(env::current_dir().map_err(|error| {
            format!("could not save working directory before starting Godot: {error}")
        })?));
        SETUP.with_borrow_mut(|slot| *slot = Some(Setup::Pending(Box::new(setup))));
        let setup_scope = SetupScope;
        CREATE_ATTEMPTED.store(true, Ordering::Relaxed);

        // godot-rust installs a process-wide panic hook on entry. Restore the
        // executable's original hook after shutdown, even if its callback panics.
        let panic_hook = panic::take_hook();
        // SAFETY: Libgodot stays loaded, `arguments` outlives the instance, and
        // the ABI and extension callback match the pinned Godot header.
        let result = panic::catch_unwind(AssertUnwindSafe(|| unsafe {
            EngineInstance::create(&engine, create, destroy, &mut arguments)
                .and_then(|instance| instance.run(&setup_scope, scene_changed))
        }));
        panic::set_hook(panic_hook);
        let result = match result {
            Ok(result) => result,
            Err(payload) => panic::resume_unwind(payload),
        };
        result.and(cwd.restore())
    }

    struct WorkingDirectory(Option<PathBuf>);

    impl WorkingDirectory {
        fn restore(&mut self) -> Result<(), String> {
            if let Some(path) = self.0.take() {
                env::set_current_dir(&path).map_err(|error| {
                    format!("could not restore working directory '{}': {error}", path.display())
                })?;
            }
            Ok(())
        }
    }

    impl Drop for WorkingDirectory {
        fn drop(&mut self) {
            let _ = self.restore();
        }
    }

    struct Arguments {
        // Keep the writable, null-terminated argument buffers alive through teardown.
        _strings: Vec<Vec<u8>>,
        argv: Vec<*mut c_char>,
    }

    impl Arguments {
        fn new(project_directory: &str, headless: bool) -> Result<Self, String> {
            let executable = env::current_exe()
                .map_err(|error| format!("could not get the embedded executable path: {error}"))?;
            let project = CString::new(project_directory)
                .map_err(|_| "Godot project directory contains a NUL byte")?;
            let executable = CString::new(executable.as_os_str().as_bytes())
                .map_err(|_| "embedded executable path contains a NUL byte")?;
            let mut strings = vec![
                executable.into_bytes_with_nul(),
                c"--path".to_bytes_with_nul().to_vec(),
                project.into_bytes_with_nul(),
            ];
            if headless {
                strings.push(c"--headless".to_bytes_with_nul().to_vec());
            }
            let mut argv: Vec<_> = strings.iter_mut().map(|value| value.as_mut_ptr().cast()).collect();
            argv.push(ptr::null_mut());
            Ok(Self { _strings: strings, argv })
        }
    }

    type Create = unsafe extern "C" fn(
        c_int,
        *mut *mut c_char,
        sys::GDExtensionInitializationFunction,
    ) -> sys::GDExtensionObjectPtr;
    type Destroy = unsafe extern "C" fn(sys::GDExtensionObjectPtr);

    struct Library(NonNull<c_void>);

    impl Library {
        fn open(path: &str) -> Result<Self, String> {
            let absolute = std::fs::canonicalize(path)
                .map_err(|error| format!("could not find Godot shared library '{path}': {error}"))?;
            let name = CString::new(absolute.as_os_str().as_bytes())
                .map_err(|_| "Godot shared library path contains a NUL byte")?;
            // SAFETY: `name` is a live NUL-terminated path. RTLD_NODELETE keeps
            // Godot code mapped if failed startup leaves process-global state.
            let handle = unsafe { dlopen(name.as_ptr(), RTLD_NOW | RTLD_NODELETE) };
            NonNull::new(handle)
                .map(Self)
                .ok_or_else(|| format!("could not load Godot shared library '{path}': {}", loader_error()))
        }

        fn entrypoints(&self) -> Result<(Create, Destroy), String> {
            let create = self.symbol(c"libgodot_create_godot_instance")?;
            let destroy = self.symbol(c"libgodot_destroy_godot_instance")?;
            // SAFETY: The caller supplies a trusted, pinned libgodot. These two
            // exports have the signatures in core/extension/libgodot.h.
            Ok(unsafe {
                (std::mem::transmute::<*mut c_void, Create>(create),
                 std::mem::transmute::<*mut c_void, Destroy>(destroy))
            })
        }

        fn symbol(&self, name: &CStr) -> Result<*mut c_void, String> {
            // SAFETY: This handle owns a live loader reference and name is a C string.
            let symbol = unsafe { dlsym(self.0.as_ptr(), name.as_ptr()) };
            if symbol.is_null() {
                return Err(format!("Godot shared library does not export {}: {}", name.to_string_lossy(), loader_error()));
            }
            Ok(symbol)
        }
    }

    impl Drop for Library {
        fn drop(&mut self) {
            // SAFETY: This is the live handle returned by dlopen; its instance is gone.
            unsafe { dlclose(self.0.as_ptr()) };
        }
    }

    fn loader_error() -> String {
        // SAFETY: dlerror's pointer is thread-local and valid until the next dl call.
        let error = unsafe { dlerror() };
        if error.is_null() {
            return "dynamic loader did not provide an error".into();
        }
        unsafe { CStr::from_ptr(error) }.to_string_lossy().into_owned()
    }

    const RTLD_NOW: c_int = 2;
    const RTLD_NODELETE: c_int = 0x1000;

    #[link(name = "dl")]
    unsafe extern "C" {
        fn dlopen(filename: *const c_char, flags: c_int) -> *mut c_void;
        fn dlsym(handle: *mut c_void, symbol: *const c_char) -> *mut c_void;
        fn dlerror() -> *const c_char;
        fn dlclose(handle: *mut c_void) -> c_int;
        fn getpid() -> c_int;
        fn gettid() -> c_int;
    }

    struct EngineInstance<'library> {
        _library: &'library Library,
        instance: sys::GDExtensionObjectPtr,
        destroy: Destroy,
    }

    impl<'library> EngineInstance<'library> {
        unsafe fn create(
            library: &'library Library,
            create: Create,
            destroy: Destroy,
            arguments: &mut Arguments,
        ) -> Result<Self, String> {
            let argc = (arguments.argv.len() - 1) as c_int;
            // SAFETY: The library and writable argv remain available through destroy.
            let instance = unsafe { create(argc, arguments.argv.as_mut_ptr(), EMBEDDED_ENTRYPOINT) };
            if instance.is_null() {
                return Err("Godot could not create an embedded instance; see the engine diagnostics".into());
            }
            Ok(Self { _library: library, instance, destroy })
        }

        fn run(&self, setup: &SetupScope, mut scene_changed: impl FnMut(String) -> EmbeddedAction) -> Result<(), String> {
            let class = StringName::from("GodotInstance");
            let start = Self::bind(&class, "start")?;
            let iteration = Self::bind(&class, "iteration")?;
            if !self.call_bool(start) {
                return Err("Godot could not start the embedded project; see the engine diagnostics".into());
            }
            setup.setup_result()?;

            let mut tree = Engine::singleton()
                .get_main_loop()
                .and_then(|main_loop| main_loop.try_cast::<SceneTree>().ok())
                .ok_or("the embedded Godot project must use a SceneTree main loop")?;
            // Start has already installed the initial root. Later snapshots
            // are prompted by the live signal, not by per-frame scene polling.
            let changed = Rc::new(Cell::new(true));
            let connection = tree.signals().scene_changed().connect({
                let changed = Rc::clone(&changed);
                move || changed.set(true)
            });
            let mut previous = None;
            let result = loop {
                // Run consumer code outside Godot's signal stack so it can
                // safely request a new scene or quit without re-entering it.
                if changed.replace(false) {
                    if let Some(scene) = tree.get_current_scene() {
                        let id = Some(scene.instance_id());
                        if previous != id {
                            previous = id;
                            let path = scene.get_scene_file_path().to_string();
                            drop(scene);
                            match scene_changed(path) {
                                EmbeddedAction::KeepRunning => (),
                                EmbeddedAction::Quit => tree.quit(),
                                EmbeddedAction::ChangeScene(path) => {
                                    let status = tree.change_scene_to_file(&GString::from(path.as_str()));
                                    if status != Error::OK {
                                        break Err(format!("Godot could not change scene to '{path}': {status:?}"));
                                    }
                                }
                            }
                        }
                    } else {
                        previous = None;
                    }
                }
                if self.call_bool(iteration) {
                    break Ok(());
                }
            };
            connection.disconnect();
            result
        }

        fn bind(class: &StringName, method: &str) -> Result<sys::GDExtensionMethodBindPtr, String> {
            let name = StringName::from(method);
            // The pinned gdextension-api 0.5.1's 4.7 JSON gives start and
            // iteration the same hash: both are non-const bool calls with no args.
            // SAFETY: create succeeded and initialized the extension interface.
            let bind = unsafe {
                sys::interface_fn!(classdb_get_method_bind)(class.string_sys(), name.string_sys(), 2_240_911_060)
            };
            if bind.is_null() {
                return Err(format!("Godot shared library does not bind GodotInstance.{method}()"));
            }
            Ok(bind)
        }

        fn call_bool(&self, bind: sys::GDExtensionMethodBindPtr) -> bool {
            let mut result: sys::GDExtensionBool = 0;
            // SAFETY: The bind was resolved for this class, zero arguments and a
            // bool return. The interface and instance remain live throughout the call.
            unsafe {
                sys::interface_fn!(object_method_bind_ptrcall)(bind, self.instance, ptr::null(), (&mut result as *mut sys::GDExtensionBool).cast());
            }
            result != 0
        }
    }

    impl Drop for EngineInstance<'_> {
        fn drop(&mut self) {
            // SAFETY: This exact instance was returned from create, is destroyed
            // once on the same thread, and its library outlives the call.
            unsafe { (self.destroy)(self.instance) };
        }
    }
}
