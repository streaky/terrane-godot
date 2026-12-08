# Test autoload, installed only in a disposable copy of the embedded project.
extends Node

func _ready() -> void:
	_run.call_deferred()

func _key(code: Key, down: bool) -> void:
	var event := InputEventKey.new()
	event.keycode = code
	event.physical_keycode = code
	event.pressed = down
	Input.parse_input_event(event)
	Input.flush_buffered_events()

func _tap(code: Key) -> void:
	_key(code, true)
	_key(code, false)

func _fail(message: String) -> void:
	push_error(message)
	get_tree().quit(1)

func _run() -> void:
	var tree := get_tree()
	await tree.process_frame
	var title := tree.current_scene
	if title == null or title.scene_file_path != "res://title.tscn" or get_viewport().gui_get_focus_owner() != title.get_node_or_null("Menu/Start"):
		_fail("Embedded title did not focus Start")
		return
	_tap(KEY_SPACE)
	for i in 12:
		await tree.process_frame
		if tree.current_scene != null and tree.current_scene.scene_file_path == "res://room.tscn":
			break
	var room := tree.current_scene
	if room == null or room.scene_file_path != "res://room.tscn":
		_fail("Start input did not open the embedded room")
		return
	var player := room.get_node_or_null("Player") as CharacterBody2D
	var relay := room.get_node_or_null("Pickup/Relay") as Node2D
	if player == null or relay == null:
		_fail("Embedded room did not load the player and generated relay")
		return
	var start_x := player.position.x
	var relay_x := relay.position.x
	_key(KEY_RIGHT, true)
	for i in 8:
		await tree.physics_frame
	_key(KEY_RIGHT, false)
	if player.position.x <= start_x or is_equal_approx(relay.position.x, relay_x):
		_fail("Embedded room did not run both player input and generated relay physics")
		return
	# Leaving the room gives Godot's mixer a turn to release the room's loop
	# before engine teardown. Verify the voice actually went away.
	var music := room.get_node_or_null("Music") as AudioStreamPlayer
	if music == null or music.get_stream_playback() == null:
		_fail("Room did not start its music")
		return
	var voice: WeakRef = weakref(music.get_stream_playback())
	if tree.change_scene_to_file("res://title.tscn") != OK:
		_fail("Could not leave the embedded room")
		return
	var deadline := Time.get_ticks_msec() + 2000
	while (is_instance_valid(room) or voice.get_ref() != null) and Time.get_ticks_msec() < deadline:
		OS.delay_msec(1)
		await tree.process_frame
	if is_instance_valid(room) or voice.get_ref() != null:
		_fail("Embedded room or its music survived leaving the scene")
		return
	print("Signal Run embedded input passed.")
	tree.quit()
