extends SceneTree

var player: CharacterBody2D
var resume: Button

func _initialize() -> void:
	_run.call_deferred()

func _dispatch(event: InputEvent) -> void:
	Input.parse_input_event(event)
	Input.flush_buffered_events()

func _key(code: Key, down: bool, location: KeyLocation = KEY_LOCATION_UNSPECIFIED) -> InputEventKey:
	var event := InputEventKey.new()
	event.keycode = code
	event.physical_keycode = code
	event.location = location
	event.pressed = down
	return event

func _button(device: int, button: JoyButton, down: bool) -> InputEventJoypadButton:
	var event := InputEventJoypadButton.new()
	event.device = device
	event.button_index = button
	event.pressed = down
	return event

func _axis(device: int, strength: float) -> InputEventJoypadMotion:
	var event := InputEventJoypadMotion.new()
	event.device = device
	event.axis = JOY_AXIS_LEFT_X
	event.axis_value = strength
	return event

func _fail(message: String) -> bool:
	push_error(message)
	quit(1)
	return false

func _expect_motion(expected: Vector2, detail: String) -> bool:
	var start := player.position
	for i in 3:
		await physics_frame
	var moved := player.position - start
	var direction := Vector2(signf(moved.x), signf(moved.y))
	if direction != expected:
		return _fail("%s: moved %s, expected direction %s" % [detail, moved, expected])
	return true

func _modifier_sources() -> bool:
	_dispatch(_key(KEY_SHIFT, true, KEY_LOCATION_LEFT))
	_dispatch(_key(KEY_SHIFT, true, KEY_LOCATION_RIGHT))
	if not await _expect_motion(Vector2.RIGHT, "Both Shift keys should start movement"):
		return false
	_dispatch(_key(KEY_SHIFT, false))
	if not await _expect_motion(Vector2.RIGHT, "An ambiguous Shift release should not stop movement"):
		return false
	_dispatch(_key(KEY_SHIFT, false, KEY_LOCATION_LEFT))
	if not await _expect_motion(Vector2.RIGHT, "Releasing left Shift should keep right Shift held"):
		return false
	_dispatch(_key(KEY_SHIFT, false, KEY_LOCATION_RIGHT))
	return await _expect_motion(Vector2.ZERO, "Releasing right Shift should stop movement")

func _modifier_release_identity() -> bool:
	_dispatch(_key(KEY_SHIFT, true, KEY_LOCATION_LEFT))
	_dispatch(_key(KEY_SHIFT, false, KEY_LOCATION_RIGHT))
	if not await _expect_motion(Vector2.RIGHT, "A different known location should leave Shift held"):
		return false
	var release := _key(KEY_SHIFT, false)
	release.device = 7
	_dispatch(release)
	if not await _expect_motion(Vector2.RIGHT, "A release from another device should leave Shift held"):
		return false
	release = _key(KEY_SHIFT, false)
	release.physical_keycode = KEY_CTRL
	_dispatch(release)
	if not await _expect_motion(Vector2.RIGHT, "A different physical key should leave Shift held"):
		return false
	release = _key(KEY_CTRL, false)
	release.physical_keycode = KEY_SHIFT
	_dispatch(release)
	if not await _expect_motion(Vector2.ZERO, "A unique physical release without location should stop movement"):
		return false
	_dispatch(_key(KEY_SHIFT, true))
	if not await _expect_motion(Vector2.RIGHT, "A Shift press without location should start movement"):
		return false
	release = _key(KEY_SHIFT, false, KEY_LOCATION_RIGHT)
	release.physical_keycode = KEY_NONE
	_dispatch(release)
	return await _expect_motion(Vector2.ZERO, "A unique logical release should stop an unlocated hold")

func _modifiers_across_actions() -> bool:
	InputMap.action_erase_event("move_right", _key(KEY_SHIFT, false))
	var left_binding := _key(KEY_SHIFT, false, KEY_LOCATION_LEFT)
	var right_binding := _key(KEY_SHIFT, false, KEY_LOCATION_RIGHT)
	left_binding.keycode = KEY_NONE
	right_binding.keycode = KEY_NONE
	InputMap.action_add_event("move_right", left_binding)
	InputMap.action_add_event("move_up", right_binding)
	_dispatch(_key(KEY_SHIFT, true, KEY_LOCATION_LEFT))
	_dispatch(_key(KEY_SHIFT, true, KEY_LOCATION_RIGHT))
	_dispatch(_key(KEY_SHIFT, false))
	if not await _expect_motion(Vector2(1, -1), "An ambiguous release should preserve both actions"):
		return false
	_dispatch(_key(KEY_SHIFT, false, KEY_LOCATION_LEFT))
	_dispatch(_key(KEY_SHIFT, false))
	if not await _expect_motion(Vector2.ZERO, "The remaining Shift should release without location"):
		return false
	InputMap.action_add_event("move_right", right_binding)
	_dispatch(_key(KEY_SHIFT, true, KEY_LOCATION_RIGHT))
	if not await _expect_motion(Vector2(1, -1), "One Shift should hold both actions"):
		return false
	_dispatch(_key(KEY_SHIFT, false))
	return await _expect_motion(Vector2.ZERO, "A unique Shift release should clear both actions")

func _joypad_sources() -> bool:
	# Simulate the engine's disconnect signal so no USB controller is required.
	# Inject no release for the unplugged device.
	_dispatch(_axis(11, 0.7))
	if not await _expect_motion(Vector2.RIGHT, "A deflected axis should start movement"):
		return false
	_dispatch(_axis(11, 0.0))
	if not await _expect_motion(Vector2.ZERO, "Returning an axis to neutral should stop movement"):
		return false
	_dispatch(_axis(11, 0.7))
	_dispatch(_button(12, JOY_BUTTON_X, true))
	if not await _expect_motion(Vector2(1, -1), "Both joypads should contribute to movement"):
		return false
	Input.joy_connection_changed.emit(11, false)
	if not await _expect_motion(Vector2.UP, "Unplugging a joypad should release its axis only"):
		return false
	Input.joy_connection_changed.emit(11, true)
	_dispatch(_button(11, JOY_BUTTON_Y, true))
	if not await _expect_motion(Vector2(1, -1), "The reconnected joypad should accept a fresh button press"):
		return false
	Input.joy_connection_changed.emit(11, false)
	if not await _expect_motion(Vector2.UP, "Unplugging a joypad should release its button only"):
		return false
	_dispatch(_button(12, JOY_BUTTON_X, false))
	return await _expect_motion(Vector2.ZERO, "Releasing the other joypad should stop movement")

func _focused_confirm(press: InputEvent, release: InputEvent, label: String) -> bool:
	_dispatch(_key(KEY_ESCAPE, true))
	_dispatch(_key(KEY_ESCAPE, false))
	if not paused or root.gui_get_focus_owner() != resume:
		return _fail("Pause did not focus Resume before " + label)
	_dispatch(press)
	if paused:
		return _fail("Focused Resume did not activate on " + label)
	if not await _expect_motion(Vector2.ZERO, "Focused " + label + " also started gameplay movement"):
		return false
	_dispatch(release)
	_dispatch(press.duplicate())
	if not await _expect_motion(Vector2.RIGHT, "Unfocused " + label + " should reach gameplay"):
		return false
	_dispatch(release.duplicate())
	return await _expect_motion(Vector2.ZERO, "Releasing " + label + " should stop movement")

func _run() -> void:
	# Add edge-case bindings to the real round controller without changing the game.
	InputMap.action_add_event("move_right", _key(KEY_SHIFT, false))
	InputMap.action_add_event("move_right", _key(KEY_SPACE, false))
	InputMap.action_add_event("move_right", _axis(-1, 1.0))
	InputMap.action_add_event("move_right", _button(-1, JOY_BUTTON_Y, false))
	InputMap.action_add_event("move_right", _button(-1, JOY_BUTTON_A, false))
	InputMap.action_add_event("move_up", _button(-1, JOY_BUTTON_X, false))
	InputMap.action_add_event("ui_accept", _button(-1, JOY_BUTTON_A, false))
	if change_scene_to_file("res://room.tscn") != OK:
		_fail("Could not open the input probe's room")
		return
	await scene_changed
	# This probe is not about audio; do not quit with the room's loop still playing.
	var music := current_scene.get_node("Music") as AudioStreamPlayer
	var voice: WeakRef = weakref(music.get_stream_playback()) if music.has_stream_playback() else null
	music.stop()
	player = current_scene.get_node("Player")
	resume = current_scene.get_node("HUD/Pause/Resume")
	var controller := player.get_node("Physics")
	# Camera2D updates the viewport on the main thread. Only the player's
	# physics controller should rely on Terrane's automatic group correction.
	var camera := player.get_node("Camera2D") as Camera2D
	var camera_group := camera.process_thread_group
	camera.process_thread_group = Node.PROCESS_THREAD_GROUP_MAIN_THREAD
	player.process_thread_group = Node.PROCESS_THREAD_GROUP_SUB_THREAD
	if controller.process_thread_group != Node.PROCESS_THREAD_GROUP_MAIN_THREAD:
		_fail("The input controller followed its body onto a worker")
		return
	if not await _modifier_sources() or not await _modifier_release_identity():
		return
	var new_parent := Node2D.new()
	current_scene.add_child(new_parent)
	player.process_thread_group = Node.PROCESS_THREAD_GROUP_INHERIT
	new_parent.process_thread_group = Node.PROCESS_THREAD_GROUP_SUB_THREAD
	player.reparent(new_parent)
	if controller.process_thread_group != Node.PROCESS_THREAD_GROUP_MAIN_THREAD:
		_fail("The input controller did not protect movement after reparenting")
		return
	new_parent.process_thread_group = Node.PROCESS_THREAD_GROUP_INHERIT
	if controller.process_thread_group != Node.PROCESS_THREAD_GROUP_INHERIT:
		_fail("The input controller did not rejoin its new main-thread ancestor")
		return
	camera.process_thread_group = camera_group
	if not await _modifiers_across_actions() or not await _joypad_sources():
		return
	if not await _focused_confirm(_key(KEY_SPACE, true), _key(KEY_SPACE, false), "keyboard confirm"):
		return
	if not await _focused_confirm(_button(12, JOY_BUTTON_A, true), _button(12, JOY_BUTTON_A, false), "joypad confirm"):
		return
	# Fixed FPS can finish before the real-time audio mixer has dropped its voice.
	var deadline := Time.get_ticks_msec() + 1000
	while voice != null and voice.get_ref() != null and Time.get_ticks_msec() < deadline:
		OS.delay_msec(1)
		await process_frame
	if voice != null and voice.get_ref() != null:
		_fail("Room audio did not stop during the input probe")
		return
	print("Signal Run input passed.")
	quit()
