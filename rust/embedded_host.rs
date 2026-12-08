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
    use std::fs::{self, File};
    use std::io;
    use std::os::fd::AsRawFd;
    use std::os::unix::ffi::OsStrExt;
    use std::os::unix::fs::{FileExt, OpenOptionsExt};
    use std::panic::{self, AssertUnwindSafe};
    use std::path::Path;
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

        let mut cwd = WorkingDirectory::save()?;
        let result = run_in_project(engine_library, project_directory, headless, setup, scene_changed);
        match (result, cwd.restore()) {
            (Ok(()), restored) => restored,
            (Err(error), Ok(())) => Err(error),
            (Err(error), Err(restore_error)) => Err(format!("{error}; {restore_error}")),
        }
    }

    fn run_in_project(
        engine_library: &str,
        project_directory: &str,
        headless: bool,
        setup: impl FnOnce() + 'static,
        scene_changed: impl FnMut(String) -> EmbeddedAction,
    ) -> Result<(), String> {
        let engine = Library::open(engine_library)?;
        let (create, destroy) = engine.entrypoints()?;
        env::set_current_dir(project_directory).map_err(|error| {
            format!("could not enter Godot project directory '{project_directory}': {error}")
        })?;
        let project_path = env::current_dir().map_err(|error| {
            format!("could not resolve Godot project directory '{project_directory}': {error}")
        })?;
        godot_path(&project_path)?;
        let project = Path::new("project.godot");
        if !project.is_file() {
            return Err(format!("Godot project file '{project_directory}/project.godot' is missing or not a file"));
        }
        let executable = env::current_exe()
            .map_err(|error| format!("could not get the embedded executable path: {error}"))?;
        reject_auto_discovered_pack(&executable)?;
        let mut arguments = Arguments::new(&executable, headless)?;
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
        match result {
            Ok(result) => result,
            Err(payload) => panic::resume_unwind(payload),
        }
    }

    struct WorkingDirectory(Option<File>);

    impl WorkingDirectory {
        fn save() -> Result<Self, String> {
            // Linux fcntl ABI from asm-generic/fcntl.h, except SPARC's override.
            #[cfg(any(target_arch = "sparc", target_arch = "sparc64"))]
            const O_PATH: c_int = 1 << 24;
            #[cfg(not(any(target_arch = "sparc", target_arch = "sparc64")))]
            const O_PATH: c_int = 1 << 21;
            // "." is necessarily a directory. O_PATH needs no read permission,
            // so a search-only working directory can still be restored.
            File::options().read(true).custom_flags(O_PATH).open(".")
                .map(|dir| Self(Some(dir)))
                .map_err(|error| format!("could not save working directory before starting Godot: {error}"))
        }

        fn restore(&mut self) -> Result<(), String> {
            if let Some(dir) = self.0.take() {
                // SAFETY: `dir` keeps the open directory descriptor live.
                if unsafe { fchdir(dir.as_raw_fd()) } != 0 {
                    return Err(format!("could not restore working directory: {}", io::Error::last_os_error()));
                }
            }
            Ok(())
        }
    }

    impl Drop for WorkingDirectory {
        fn drop(&mut self) {
            let _ = self.restore();
        }
    }

    fn godot_path(path: &Path) -> Result<&str, String> {
        // Godot's Unix resource resolution still treats backslashes as separators.
        path.to_str().filter(|path| !path.contains('\\')).ok_or_else(|| {
            format!("Godot requires a UTF-8 path without backslashes: '{}'", path.display())
        })
    }

    fn reject_auto_discovered_pack(executable: &Path) -> Result<(), String> {
        // Godot checks both spellings beside the executable and in the project CWD.
        let executable_path = godot_path(executable)?;
        let name = executable_path.rsplit('/').next().unwrap();
        let stem = name.rsplit_once('.').map_or(name, |(stem, _)| stem);
        for basename in [Some(name), (stem != name).then_some(stem)].into_iter().flatten() {
            let candidate = format!("{basename}.pck");
            for dir in [executable.parent().unwrap(), Path::new(".")] {
                let path = dir.join(&candidate);
                match fs::symlink_metadata(&path) {
                    Ok(_) => return Err(format!("Godot auto-discovery would probe '{}'; move it aside before starting a loose project", path.display())),
                    Err(error) if error.kind() == io::ErrorKind::NotFound => {}
                    Err(error) => return Err(format!("could not check for a Godot pack at '{}': {error}", path.display())),
                }
            }
        }
        if executable_has_pack(executable)
            .map_err(|error| format!("could not check '{}' for an embedded Godot pack: {error}", executable.display()))?
        {
            return Err(format!("embedded executable '{}' contains a Godot pack; use a host without a pack to start a loose project", executable.display()));
        }
        Ok(())
    }

    fn executable_has_pack(path: &Path) -> io::Result<bool> {
        let file = match File::open(path) {
            Ok(file) => file,
            // Godot also skips its embedded-pack probe when the executable
            // cannot be opened for reading. Sidecars are checked independently.
            Err(error) if error.kind() == io::ErrorKind::PermissionDenied => return Ok(false),
            Err(error) => return Err(error),
        };
        let len = file.metadata()?.len();
        let invalid_elf = || io::Error::new(io::ErrorKind::InvalidData, "unsupported or invalid ELF layout");
        let in_file = |start: u64, size: u64| start <= len && size <= len - start;
        let mut footer = [0; 4];
        file.read_exact_at(&mut footer, len.checked_sub(4).ok_or_else(invalid_elf)?)?;
        if &footer == b"GDPC" {
            return Ok(true);
        }

        // On Linux, Godot also probes an ELF section literally named `pck`.
        // Reject the section itself so no executable-bundled pack is selected.
        let mut elf = [0; 64];
        file.read_exact_at(&mut elf, 0)?;
        if &elf[..4] != b"\x7fELF" || elf[5] != 1 {
            return Err(invalid_elf());
        }
        let u16_at = |offset| u16::from_le_bytes(elf[offset..offset + 2].try_into().unwrap());
        let (sections, entry_size, count, names, data_offset, offset_size) = match elf[4] {
            1 => (u64::from(u32::from_le_bytes(elf[32..36].try_into().unwrap())),
                40, u16_at(48), u16_at(50), 16, 4),
            2 => (u64::from_le_bytes(elf[40..48].try_into().unwrap()),
                64, u16_at(60), u16_at(62), 24, 8),
            _ => return Err(invalid_elf()),
        };
        if count == 0 {
            return Ok(false);
        }
        if names >= count || !in_file(sections, u64::from(count) * entry_size) {
            return Err(invalid_elf());
        }
        let section_at = |index| sections + u64::from(index) * entry_size;
        let mut offset = [0; 8];
        file.read_exact_at(&mut offset[..offset_size], section_at(names) + data_offset)?;
        let strings = u64::from_le_bytes(offset);
        file.read_exact_at(&mut offset[..offset_size], section_at(names) + data_offset + offset_size as u64)?;
        let strings_size = u64::from_le_bytes(offset);
        if !in_file(strings, strings_size) {
            return Err(invalid_elf());
        }
        for index in 0..count {
            let mut name = [0; 4];
            file.read_exact_at(&mut name, section_at(index))?;
            let offset = u64::from(u32::from_le_bytes(name));
            if offset <= strings_size && strings_size - offset >= 4 {
                file.read_exact_at(&mut name, strings + offset)?;
                if &name == b"pck\0" {
                    return Ok(true);
                }
            }
        }
        Ok(false)
    }

    struct Arguments {
        // Keep the writable, null-terminated argument buffers alive through teardown.
        _strings: Vec<Vec<u8>>,
        argv: Vec<*mut c_char>,
    }

    impl Arguments {
        fn new(executable: &Path, headless: bool) -> Result<Self, String> {
            let executable = CString::new(executable.as_os_str().as_bytes())
                .map_err(|_| "embedded executable path contains a NUL byte")?;
            let mut strings = vec![
                executable.into_bytes_with_nul(),
                c"--path".to_bytes_with_nul().to_vec(),
                c".".to_bytes_with_nul().to_vec(),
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
        fn fchdir(fd: c_int) -> c_int;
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
