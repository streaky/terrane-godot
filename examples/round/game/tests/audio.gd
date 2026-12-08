extends "media_probe.gd"

func _initialize() -> void:
	_run.call_deferred()

# Run in real time: Godot's mixer has its own clock. The Dummy driver needs
# no audio hardware, but still produces PCM on the ordinary mix buses.
func _tap_bus(name: StringName) -> AudioEffectCapture:
	var index := AudioServer.get_bus_index(name)
	if index < 0:
		return null
	var tap := AudioEffectCapture.new()
	tap.buffer_length = 1.0
	AudioServer.add_bus_effect(index, tap)
	return tap

func _level(tap: AudioEffectCapture) -> float:
	var available := tap.get_frames_available()
	if available == 0:
		return -1.0
	var peak := 0.0
	for sample in tap.get_buffer(available):
		peak = maxf(peak, maxf(absf(sample.x), absf(sample.y)))
	return peak

func _run() -> void:
	var music_bus := _tap_bus(&"Music")
	var fx_bus := _tap_bus(&"SFX")
	if music_bus == null or fx_bus == null:
		_fail("Missing Music or SFX bus")
		return
	if change_scene_to_file("res://room.tscn") != OK or not await _scene("res://room.tscn"):
		_fail("Unable to start room audio")
		return
	var room := current_scene
	var music := room.get_node("Music") as AudioStreamPlayer
	var origin := (room.get_node("Pickup") as Node2D).global_position
	await _frames(20)
	if not music.playing or music.bus != &"Music" or _level(music_bus) < 0.0001 or _level(fx_bus) > 0.0001:
		_fail("Expected audible music without an effect before collection")
		return
	_key(KEY_RIGHT, true)
	var chime: AudioStreamPlayer2D
	for i in 120:
		await physics_frame
		chime = room.get_node_or_null("PickupChime") as AudioStreamPlayer2D
		if chime != null:
			break
	_key(KEY_RIGHT, false)
	if chime == null or chime.bus != &"SFX" or not chime.global_position.is_equal_approx(origin):
		_fail("Collection did not emit a positional sound at the pickup")
		return
	var heard := false
	for i in 24:
		await physics_frame
		if _level(fx_bus) > 0.0001:
			heard = true
			break
	if not heard or not chime.playing:
		_fail("No mixed samples from the active positional effect")
		return
	chime.queue_free()
	await _frames(12)
	music_bus.clear_buffer()
	fx_bus.clear_buffer()
	await _frames(12)
	if is_instance_valid(chime) or _level(fx_bus) > 0.0001 or _level(music_bus) < 0.0001 or not music.playing:
		_fail("Removing the playing source did not silence only its own effect")
		return
	if change_scene_to_file("res://title.tscn") != OK or not await _scene("res://title.tscn"):
		_fail("Could not release the room audio")
		return
	for bus: StringName in [&"Music", &"SFX"]:
		var index := AudioServer.get_bus_index(bus)
		AudioServer.remove_bus_effect(index, AudioServer.get_bus_effect_count(index) - 1)
	await _frames(5)
	print("Mixed audio: independent music, positional pickup signal, and music after active emitter removal passed.")
	quit()
