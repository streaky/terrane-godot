extends "media_probe.gd"

func _initialize() -> void:
	_run.call_deferred()

func _tap(code: Key) -> void:
	_key(code, true)
	_key(code, false)

func _body_size(path: String) -> int:
	return (current_scene.get_node(path) as Label).get_theme_font_size("font_size")

func _run() -> void:
	if change_scene_to_file("res://title.tscn") != OK or not await _scene("res://title.tscn"):
		_fail("Could not enter the title screen")
		return
	var dispatch := (current_scene.get_node("Menu") as Control).theme
	if dispatch == null or dispatch.resource_path != "res://generated/dispatch.tres" or _body_size("Menu/Brief") != 18:
		_fail("The title briefing did not inherit the generated dispatch typography")
		return

	_tap(KEY_SPACE)
	if not await _scene("res://room.tscn"):
		return
	var relay := current_scene.get_node_or_null("Pickup/Relay") as Node2D
	if relay == null or relay.scene_file_path != "res://generated/relay.tscn":
		_fail("The recovery room has no generated relay to recover")
		return
	var initial := relay.position
	await _frames(12)
	if relay.position.is_equal_approx(initial):
		_fail("The generated relay did not move during physics ticks")
		return
	_tap(KEY_ESCAPE)
	var paused_position := relay.position
	await _frames(12)
	if not paused or not relay.position.is_equal_approx(paused_position):
		_fail("Pausing the round did not stop the relay")
		return
	_tap(KEY_ESCAPE)
	await _frames(12)
	if paused or relay.position.is_equal_approx(paused_position):
		_fail("The relay did not resume with the round")
		return

	_key(KEY_RIGHT, true)
	var prompt := current_scene.get_node("HUD/Prompt") as Label
	for i in 240:
		await physics_frame
		if prompt.text.contains("TRANSMIT"):
			break
	_key(KEY_RIGHT, false)
	# Fixed-fps play can finish before the real-time mixer releases its voices.
	var voices: Array[WeakRef] = []
	for sound: Variant in [current_scene.get_node("Music"), current_scene.get_node_or_null("PickupChime")]:
		if sound != null and sound.has_stream_playback():
			voices.append(weakref(sound.get_stream_playback()))
	_tap(KEY_SPACE)
	if not await _scene("res://result.tscn"):
		return
	if (current_scene.get_node("Menu") as Control).theme != dispatch or _body_size("Menu/Time") != 18:
		_fail("The receipt did not inherit the same generated Theme instance as the title")
		return
	var in_use := func(voice: WeakRef) -> bool: return voice.get_ref() != null
	var deadline := Time.get_ticks_msec() + 1000
	while voices.any(in_use) and Time.get_ticks_msec() < deadline:
		OS.delay_msec(1)
		await process_frame
	if voices.any(in_use):
		_fail("Room audio did not shut down after the transition")
		return
	print("Signal Run generated relay motion, pause and resume, and shared dispatch theme passed.")
	quit()
