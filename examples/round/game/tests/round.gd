extends SceneTree

# Drive the same extension and scenes as an interactive run. No game method is
# called by this driver: it sends key events and observes the scene and HUD.
var capture_dir := ""

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() == 2 and args[0] == "--capture":
		capture_dir = args[1]
	_run.call_deferred()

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

func _tap(code: Key) -> void:
	_key(code, true)
	await _frames(2)
	_key(code, false)
	await _frames(2)

func _scene(path: String) -> bool:
	for i in 60:
		await process_frame
		if current_scene != null and current_scene.scene_file_path == path:
			return true
	return _fail("Scene did not become active: " + path)

func _capture(label: String) -> void:
	if not capture_dir.is_empty():
		await RenderingServer.frame_post_draw
		var image := root.get_texture().get_image()
		if image == null or image.save_png(capture_dir.path_join(label + ".png")) != OK:
			_fail("Could not capture the rendered " + label)

func _fail(message: String) -> bool:
	push_error(message)
	quit(1)
	return false

func _run() -> void:
	if change_scene_to_file("res://title.tscn") != OK:
		_fail("Could not load the title scene")
		return
	if not await _scene("res://title.tscn"):
		return
	await _frames(2)
	if root.gui_get_focus_owner() != current_scene.get_node("Menu/Start"):
		_fail("Title did not give Start keyboard focus")
		return
	await _capture("title")
	if OS.has_feature("movie"):
		await _frames(90) # Give viewers time to read Start before the first input.
	await _tap(KEY_SPACE)
	if not await _scene("res://room.tscn"):
		return
	var room := current_scene
	var player := room.get_node("Player") as Node2D
	var camera := room.get_node("Player/Camera2D") as Camera2D
	var hud := room.get_node("HUD")
	var score := hud.get_node("Score") as Label
	var clock := hud.get_node("Clock") as Label
	var prompt := hud.get_node("Prompt") as Label
	var timer := room.get_node("ClockTimer") as Timer
	if score.text != "SIGNAL  0 / 1":
		_fail("A fresh room did not start with an empty inventory")
		return
	var start_x := player.global_position.x
	var camera_x := camera.get_screen_center_position().x
	if root.get_camera_2d() != camera:
		_fail("Player camera did not become active")
		return
	_key(KEY_LEFT, true)
	await _frames(90)
	var wall_x := player.global_position.x
	await _frames(12)
	_key(KEY_LEFT, false)
	if wall_x < 59.0 or wall_x > 62.0 or not is_equal_approx(wall_x, player.global_position.x):
		_fail("Player did not stop at the solid west wall: %s" % player.global_position.x)
		return
	_key(KEY_RIGHT, true)
	for i in 600:
		await physics_frame
		if prompt.text == "SPACE  •  TRANSMIT":
			break
	_key(KEY_RIGHT, false)
	await _frames(2)
	if current_scene != room or player.global_position.x <= start_x or score.text != "SIGNAL  1 / 1" or prompt.text != "SPACE  •  TRANSMIT":
		_fail("Did not collect and reach the exit: x=%s, score=%s, prompt=%s" % [player.global_position.x, score.text, prompt.text])
		return
	if camera.get_screen_center_position().x <= camera_x:
		_fail("Camera did not follow the player")
		return
	var earned := score.text
	await _capture("room")
	# A movement key held on entry and released in the pause UI must not stick.
	_key(KEY_RIGHT, true)
	await _frames(2)
	await _tap(KEY_ESCAPE)
	if not paused or root.gui_get_focus_owner() != hud.get_node("Pause/Resume"):
		_fail("Pause did not stop the scene and focus Resume")
		return
	var paused_position := player.global_position
	var paused_clock := clock.text
	await _capture("pause")
	_key(KEY_RIGHT, false)
	# Push movement through the input pipeline while the timer and player are paused.
	_key(KEY_LEFT, true)
	await _frames(95)
	_key(KEY_LEFT, false)
	if clock.text != paused_clock or not player.global_position.is_equal_approx(paused_position):
		_fail("Simulation or room timer advanced while paused")
		return
	await _tap(KEY_SPACE)
	await _frames(95)
	if paused:
		_fail("The focused Resume button did not unpause the scene")
		return
	if current_scene != room:
		_fail("Confirming Resume also activated the exit underneath")
		return
	if clock.text == paused_clock or not player.global_position.is_equal_approx(paused_position):
		_fail("Timer did not resume or gameplay inherited a consumed input")
		return
	await _tap(KEY_SPACE)
	if not await _scene("res://result.tscn"):
		return
	await _frames(95)
	if is_instance_valid(timer) or is_instance_valid(clock) or is_instance_valid(room):
		_fail("Old room outlived its transition")
		return
	var result := current_scene.get_node("Menu/Score") as Label
	if result.text != "SIGNAL DELIVERED  •  1 / 1":
		_fail("Score did not survive the transition: %s -> %s" % [earned, result.text])
		return
	if root.gui_get_focus_owner() != current_scene.get_node("Menu/Replay"):
		_fail("Result did not focus Replay")
		return
	await _capture("result")
	await _tap(KEY_SPACE)
	if not await _scene("res://room.tscn"):
		return
	if (current_scene.get_node("HUD/Score") as Label).text != "SIGNAL  0 / 1" or not current_scene.has_node("Pickup"):
		_fail("Replay did not start a fresh round")
		return
	var replay_clock := current_scene.get_node("HUD/Clock") as Label
	if replay_clock.text != "TIME  0 s":
		_fail("Replay inherited the old room clock")
		return
	await _frames(62)
	if replay_clock.text != "TIME  1 s":
		_fail("Replay clock did not advance once: " + replay_clock.text)
		return
	if not await _leave_audio_room():
		return
	print("Played title -> room -> pause -> room -> result; movement, pickup, camera, focus, timer and score passed.")
	quit()

func _leave_audio_room() -> bool:
	# Fixed-fps tests can finish several scenes in less than one mixer cycle.
	# Leave the scene normally, and let the real mixer release its pending voice.
	var music := current_scene.get_node("Music") as AudioStreamPlayer
	var voice: WeakRef = weakref(music.get_stream_playback())
	if change_scene_to_file("res://title.tscn") != OK or not await _scene("res://title.tscn"):
		return _fail("Could not leave the room for shutdown")
	var deadline := Time.get_ticks_msec() + 2000
	while voice.get_ref() != null and Time.get_ticks_msec() < deadline:
		OS.delay_msec(1)
		await process_frame
	if voice.get_ref() != null:
		return _fail("Mixer retained the music after leaving its scene")
	return true
