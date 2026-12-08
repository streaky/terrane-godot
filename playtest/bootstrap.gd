extends SceneTree

# Start a Terrane test beside a project without adding an autoload, replacing
# its main scene, or recording the test extension in its extension list.
func _initialize() -> void:
	_start.call_deferred()

func _start() -> void:
	var args := OS.get_cmdline_user_args()
	if args.is_empty():
		_fail("Expected an absolute playtest .gdextension path after --")
		return
	var status := GDExtensionManager.load_extension(args[0])
	if status != GDExtensionManager.LOAD_STATUS_OK:
		_fail("Could not load playtest extension %s (status %s)" % [args[0], status])
		return
	var driver := ClassDB.instantiate(&"TerranePlaytestDriver") as Node
	if driver == null:
		_fail("Playtest extension did not register TerranePlaytestDriver")
		return
	root.add_child(driver)
	var main_scene: String = ProjectSettings.get_setting("application/run/main_scene", "")
	if not main_scene.is_empty():
		var error := change_scene_to_file(main_scene)
		if error != OK:
			_fail("Could not start project main scene %s (error %s)" % [main_scene, error])

func _fail(message: String) -> void:
	push_error(message)
	quit(1)
