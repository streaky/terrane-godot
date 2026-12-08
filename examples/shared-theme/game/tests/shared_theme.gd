extends SceneTree


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	# Only the references within the scenes load the Theme, so the test
	# exercises the cache without preloading the resource.
	var menu_scene := load("res://menu.tscn") as PackedScene
	var options_scene := load("res://options.tscn") as PackedScene
	if menu_scene == null or options_scene == null:
		fail("could not load both scenes")
		return
	var menu := menu_scene.instantiate() as Control
	var options := options_scene.instantiate()
	if menu == null or options == null:
		fail("could not instantiate both scenes")
		return
	var sidebar := menu.get_node_or_null("Sidebar") as Control
	var panel := options.get_node_or_null("Panel") as Control
	root.add_child(menu)
	root.add_child(options)
	var theme := menu.theme
	if theme == null or sidebar == null or panel == null or theme != sidebar.theme or theme != panel.theme:
		fail("scene instances do not share a Theme instance")
		return
	if theme.resource_path != "res://shared.tres" or sidebar.position != Vector2(12.0, 8.0):
		fail("external resource path or Control position was lost")
		return
	var mode := OS.get_cmdline_user_args()[0]
	var expected_color := Color(0.125, 0.625, 0.875) if mode == "generated" else Color(0.875, 0.375, 0.125)
	var expected_spacing := 4 if mode == "generated" else -2
	var expected_size := 24 if mode == "generated" else 32
	if (
		theme.get_color("font_color", "Label") != expected_color
		or theme.get_constant("line_spacing", "Label") != expected_spacing
		or theme.get_font_size("font_size", "Label") != expected_size
	):
		fail("Theme item values did not round-trip in " + mode + " mode")
		return
	print("Shared Theme identity and values passed: " + mode)
	quit()


func fail(message: String) -> void:
	printerr(message)
	quit(1)
