extends SceneTree

# Shared by the shader-pixel and PCM probes, not the game's playthrough.
func _key(code: Key, down: bool) -> void:
	var event := InputEventKey.new()
	event.keycode = code
	event.physical_keycode = code
	event.pressed = down
	Input.parse_input_event(event)
	Input.flush_buffered_events()

func _frames(count: int) -> void:
	for i in count:
		await physics_frame

func _scene(path: String) -> bool:
	for i in 60:
		await process_frame
		if current_scene != null and current_scene.scene_file_path == path:
			return true
	return _fail("Scene did not become active: " + path)

func _fail(message: String) -> bool:
	push_error(message)
	quit(1)
	return false
