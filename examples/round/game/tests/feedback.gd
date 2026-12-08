extends "media_probe.gd"

var capture_dir := ""

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() == 2 and args[0] == "--capture":
		capture_dir = args[1]
	_run.call_deferred()

# Sample the actual lights in the same frame, accounting for both the camera
# following the collector and the viewport stretch into the captured pixels.
func _samples(label: String, active: Sprite2D, reference: Sprite2D) -> PackedColorArray:
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	if image == null or image.save_png(capture_dir.path_join(label + ".png")) != OK:
		_fail("Could not save the " + label + " frame")
		return []
	var colors := PackedColorArray()
	var to_pixels := root.get_final_transform()
	for light: Sprite2D in [active, reference]:
		var center := Vector2i((to_pixels * light.get_global_transform_with_canvas().origin).round())
		if not Rect2i(Vector2i.ZERO, image.get_size()).has_point(center):
			_fail("Light outside the captured viewport")
			return []
		colors.append(image.get_pixelv(center))
	return colors

func _run() -> void:
	if change_scene_to_file("res://room.tscn") != OK or not await _scene("res://room.tscn"):
		_fail("Could not enter the recovery room")
		return
	var room := current_scene
	var active := room.get_node("RelayLights/Active") as Sprite2D
	var reference := room.get_node("RelayLights/Reference") as Sprite2D
	var scanner := room.get_node("Scanner")
	var status := scanner.get_node("Status") as Label
	var interrupted := scanner.get_node("Interrupted") as CanvasItem
	var natural := scanner.get_node("NaturalScan") as CanvasItem
	var shared_material := reference.material as ShaderMaterial
	if shared_material == null or active.material != shared_material or active.texture == null or active.texture != reference.texture:
		_fail("Untouched lights must share their texture and shader material")
		return
	if status.text != "SCANNING" or interrupted.visible or natural.visible:
		_fail("Scanner did not start its ordinary scan")
		return
	var idle := PackedColorArray()
	if not capture_dir.is_empty():
		idle = await _samples("relay-idle", active, reference)
		if idle.size() != 2 or idle[0] != idle[1]:
			_fail("The lights do not start with the same rendered appearance")
			return
	_key(KEY_RIGHT, true)
	for i in 150:
		await physics_frame
		if not room.has_node("Pickup"):
			break
	_key(KEY_RIGHT, false)
	var private_material := active.material as ShaderMaterial
	if room.has_node("Pickup") or private_material == null or private_material == shared_material or reference.material != shared_material or private_material.shader != shared_material.shader or active.texture != reference.texture:
		_fail("Collecting did not isolate just the affected material")
		return
	if private_material.get_shader_parameter("flash") != 1.0 or status.text != "SCAN INTERRUPTED" or not interrupted.visible:
		_fail("Pickup did not flash the light and interrupt the in-flight scan")
		return
	if not capture_dir.is_empty():
		var flash := await _samples("relay-flash", active, reference)
		if flash.size() != 2 or flash[1] != idle[1] or absf(flash[0].r - idle[0].r) < 0.25:
			_fail("Rendered pickup frame must change only the affected light")
			return
	await _frames(65)
	if private_material.get_shader_parameter("flash") != 0.0 or status.text != "RECEIPT CONFIRMED":
		_fail("Flash did not reset or receipt clip did not finish")
		return
	if not capture_dir.is_empty():
		var reset := await _samples("relay-reset", active, reference)
		if reset != idle:
			_fail("Rendered lights did not return to their original colors")
			return
	await _frames(245)
	if natural.visible or not interrupted.visible or status.text != "RECEIPT CONFIRMED":
		_fail("The interrupted scan later reported ordinary completion")
		return
	# A fresh, uninterrupted copy of the same clip must report completion.
	if reload_current_scene() != OK or not await _scene("res://room.tscn"):
		_fail("Could not start a fresh room")
		return
	await _frames(255)
	var next := current_scene.get_node("Scanner")
	if not next.get_node("NaturalScan").visible or next.get_node("Interrupted").visible:
		_fail("A naturally finished scan was not distinguished from interruption")
		return
	if not await _leave_audio_room():
		return
	print("Shared texture and shader, private flash and reset, interrupted scan and natural completions passed.")
	quit()

func _leave_audio_room() -> bool:
	# Fixed-fps rendering can outpace the mixer; observe the voice, not a frame count.
	var music := current_scene.get_node("Music") as AudioStreamPlayer
	if not music.playing:
		return _fail("Room music was not playing before leaving")
	var playback := music.get_stream_playback()
	if playback == null:
		return _fail("Room music had no playback before leaving")
	var voice: WeakRef = weakref(playback)
	# The probe must not keep the playback alive itself.
	playback = null
	if voice.get_ref() == null:
		return _fail("Room music playback was already released before leaving")
	if change_scene_to_file("res://title.tscn") != OK or not await _scene("res://title.tscn"):
		return _fail("Could not leave the room for shutdown")
	var deadline := Time.get_ticks_msec() + 2000
	while voice.get_ref() != null and Time.get_ticks_msec() < deadline:
		OS.delay_msec(1)
		await process_frame
	if voice.get_ref() != null:
		return _fail("Mixer retained the music after leaving its scene")
	return true
