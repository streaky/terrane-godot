@tool
extends EditorPlugin

# Installed only in the test's disposable copy, never in the author's project.
func _enter_tree() -> void:
	_run.call_deferred()

func _fail(reason: String) -> void:
	push_error(reason)
	get_tree().quit(1)

func _run() -> void:
	var root := EditorInterface.get_edited_scene_root()
	while not root or root.scene_file_path != "res://authoring-check.tscn":
		await get_tree().process_frame
		root = EditorInterface.get_edited_scene_root()
	var write_scene := "--author" in OS.get_cmdline_user_args()
	for channel in ["Port", "Starboard"]:
		var behavior: Node
		var readout: Label
		if write_scene:
			behavior = ClassDB.instantiate(&"TerraneBehavior2D") as Node
			if not behavior:
				_fail("TerraneBehavior2D was not available in the editor")
				return
			behavior.name = channel
			root.add_child(behavior)
			behavior.owner = root
			behavior.set(&"behavior", &"panel.arm")
			behavior.set(&"value", channel)
			readout = Label.new()
			readout.name = channel + "Readout"
			root.add_child(readout)
			readout.owner = root
			if behavior.connect(&"activated", readout.set_text, CONNECT_PERSIST) != OK:
				_fail("The editor could not connect activated to the readout")
				return
		else:
			behavior = root.get_node_or_null(channel)
			readout = root.get_node_or_null(channel + "Readout") as Label
			if not behavior or not readout or behavior.get(&"value") != channel or behavior.get(&"behavior") != &"panel.arm" or not behavior.is_connected(&"activated", readout.set_text):
				_fail("The reopened editor lost configuration or the signal for " + channel)
				return
		behavior.call(&"activate")
		if not readout.text.is_empty():
			_fail("The editor ran the game's activation callback while authoring")
			return
		var inspector_fields := []
		for property in behavior.get_property_list():
			if property.usage & PROPERTY_USAGE_EDITOR and property.usage & PROPERTY_USAGE_STORAGE:
				inspector_fields.append(property.name)
		if not (&"value" in inspector_fields and &"behavior" in inspector_fields):
			_fail("The behavior settings are not editable and storable")
			return
	EditorInterface.edit_node(root.get_node("Starboard"))
	if write_scene:
		EditorInterface.mark_scene_as_unsaved()
		# A headless editor has no viewport texture for a scene thumbnail.
		EditorInterface.save_scene_as(root.scene_file_path, false)
	elif OS.has_environment("PANEL_EDITOR_CAPTURE"):
		await RenderingServer.frame_post_draw
		var image := EditorInterface.get_base_control().get_viewport().get_texture().get_image()
		if not image or image.save_png(OS.get_environment("PANEL_EDITOR_CAPTURE")) != OK:
			_fail("Could not capture the reopened editor")
			return
	print("Panel editor check: ", "saved" if write_scene else "reopened")
	get_tree().quit()
