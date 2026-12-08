extends "media_probe.gd"

const AUDIBLE_PCM := 0.0001
const AUDIBLE_DB := -80.0

func _initialize() -> void:
	_run.call_deferred()

# Run in real time: Godot's mixer has its own clock. The Dummy driver needs
# no audio hardware, but still produces PCM on the ordinary mix buses.
func _tap_bus(index: int) -> AudioEffectCapture:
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

# Capture effects see PCM before the fader. The peak meters are measured
# after mute/solo and gain, so a source can have PCM but no audible output.
func _audible(index: int) -> bool:
	return maxf(AudioServer.get_bus_peak_volume_left_db(index, 0),
		AudioServer.get_bus_peak_volume_right_db(index, 0)) > AUDIBLE_DB

func _run() -> void:
	var music_index := AudioServer.get_bus_index(&"Music")
	var fx_index := AudioServer.get_bus_index(&"SFX")
	if music_index < 0 or fx_index < 0:
		_fail("Missing Music or SFX bus")
		return
	var music_bus := _tap_bus(music_index)
	var fx_bus := _tap_bus(fx_index)
	if change_scene_to_file("res://room.tscn") != OK or not await _scene("res://room.tscn"):
		_fail("Unable to start room audio")
		return
	var room := current_scene
	var music := room.get_node("Music") as AudioStreamPlayer
	var origin := (room.get_node("Pickup") as Node2D).global_position
	await _frames(20)
	var fx_level := _level(fx_bus)
	if fx_level < 0.0:
		_fail("No SFX PCM samples before collection")
		return
	if (not music.playing or music.bus != &"Music" or _level(music_bus) <= AUDIBLE_PCM
			or not _audible(music_index) or not _audible(0) or fx_level > AUDIBLE_PCM or _audible(fx_index)):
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
		if _level(fx_bus) > AUDIBLE_PCM and _audible(fx_index):
			heard = true
			break
	if not heard or not chime.playing:
		_fail("No audible PCM from the active positional effect")
		return
	chime.queue_free()
	await _frames(12)
	music_bus.clear_buffer()
	fx_bus.clear_buffer()
	await _frames(12)
	fx_level = _level(fx_bus)
	if fx_level < 0.0:
		_fail("No SFX PCM samples after removing the emitter")
		return
	if (is_instance_valid(chime) or fx_level > AUDIBLE_PCM or _audible(fx_index)
			or _level(music_bus) <= AUDIBLE_PCM or not _audible(music_index) or not _audible(0) or not music.playing):
		_fail("Removing the playing source did not silence only its own effect")
		return
	if change_scene_to_file("res://title.tscn") != OK or not await _scene("res://title.tscn"):
		_fail("Could not release the room audio")
		return
	for index: int in [music_index, fx_index]:
		AudioServer.remove_bus_effect(index, AudioServer.get_bus_effect_count(index) - 1)
	await _frames(5)
	print("Mixed audio: independent music, positional pickup signal, and music after active emitter removal passed.")
	quit()
