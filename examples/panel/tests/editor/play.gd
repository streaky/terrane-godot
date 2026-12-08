extends SceneTree

func _initialize() -> void:
	_play.call_deferred()

func _play() -> void:
	if change_scene_to_file("res://authoring-check.tscn") != OK:
		quit(1)
		return
	await scene_changed
	var port := current_scene.get_node("PortReadout") as Label
	var starboard := current_scene.get_node("StarboardReadout") as Label
	current_scene.get_node("Port").call(&"activate")
	if port.text != "Armed: Port" or not starboard.text.is_empty():
		push_error("The first editor-authored channel did not fire in isolation")
		quit(1)
		return
	current_scene.get_node("Starboard").call(&"activate")
	if port.text != "Armed: Port" or starboard.text != "Armed: Starboard":
		push_error("The second configured value did not reach its own readout")
		quit(1)
		return
	print("Played the editor-authored scene: ", port.text, "; ", starboard.text)
	quit()
