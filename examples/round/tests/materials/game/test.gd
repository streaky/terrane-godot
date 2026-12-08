extends SceneTree

class ProbeMaterial extends StandardMaterial3D:
	static var disposable: SubViewport

	@export_storage var copy_probe: int:
		get:
			# Copying a stored property runs the getter. Queue rather than free
			# the test viewport, so its lifetime still extends past this call.
			if disposable != null:
				disposable.queue_free()
				disposable = null
			return 0

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	var original_texture := GradientTexture2D.new()
	var loaded_texture := GradientTexture2D.new()
	loaded_texture.width = 29
	if ResourceSaver.save(loaded_texture, "user://texture.tres") != OK:
		_fail("could not prepare the texture fixture")
		return
	var shader := Shader.new()
	shader.code = "shader_type canvas_item; uniform float amount = 0.25; void fragment() { COLOR.r *= amount; }"
	var original_material := ShaderMaterial.new()
	original_material.shader = shader
	original_material.set_shader_parameter("amount", 0.25)
	if ResourceSaver.save(original_material, "user://material.tres") != OK:
		_fail("could not prepare the material fixture")
		return
	var clip := AudioStreamWAV.new()
	clip.mix_rate = 8000
	var samples := PackedByteArray()
	samples.resize(1600)
	clip.data = samples
	if ResourceSaver.save(clip, "user://clip.tres") != OK:
		_fail("could not prepare the audio fixture")
		return

	var shared := ResourceLoader.load("user://material.tres") as ShaderMaterial
	var texture_asset := ResourceLoader.load("user://texture.tres") as Texture2D
	var audio_asset := ResourceLoader.load("user://clip.tres") as AudioStreamWAV
	if shared == null or texture_asset == null or audio_asset == null:
		_fail("could not load the saved fixtures")
		return

	var scene := TerraneUiNode2D.new()
	scene.behavior = &"typed-material-test"
	var probe := Sprite2D.new()
	probe.name = "Probe"
	probe.texture = original_texture
	probe.material = original_material
	scene.add_child(probe)
	var loaded := Sprite2D.new()
	loaded.name = "Loaded"
	scene.add_child(loaded)
	var audio := Node2D.new()
	audio.name = "Audio"
	var flat := AudioStreamPlayer.new()
	flat.name = "Flat"
	audio.add_child(flat)
	var positional := AudioStreamPlayer2D.new()
	positional.name = "Positional"
	audio.add_child(positional)
	var queued := AudioStreamPlayer.new()
	queued.name = "Queued"
	# Queue deletion, without freeing inside the signal or while Godot is assigning.
	queued.property_list_changed.connect(queued.queue_free, CONNECT_ONE_SHOT)
	audio.add_child(queued)
	scene.add_child(audio)
	root.add_child(scene) # Runs the external Terrane consumer synchronously.

	if not scene.has_node("Passed"):
		_fail("Terrane did not observe the expected typed diagnostics and successes")
		return
	if flat.stream != audio_asset or positional.stream != audio_asset or not flat.playing or not positional.playing:
		_fail("Terrane did not request playback on both players or changed the stream on a wrong-type load")
		return
	if not queued.is_queued_for_deletion() or queued.stream != audio_asset or queued.playing:
		_fail("assignment callback did not queue the player before playback")
		return
	if probe.texture != original_texture or probe.material != original_material:
		_fail("a failed assignment changed the existing resources")
		return
	if original_material.get_shader_parameter("amount") != 0.25:
		_fail("a private parameter write changed its source material")
		return
	if loaded.texture != texture_asset:
		_fail("texture assignment did not use Godot's shared resource")
		return
	var private_material := loaded.material as ShaderMaterial
	if private_material == null or private_material == shared or private_material.shader != shared.shader:
		_fail("material isolation did not shallow-copy the material and retain the shader")
		return
	if private_material.get_shader_parameter("amount") != 0.75 or shared.get_shader_parameter("amount") != 0.25:
		_fail("material isolation wrote the wrong instance or parameter")
		return
	if not _check_viewport():
		return
	# Let the real mixer finish the short fixtures before shutting down Godot.
	for _tick in range(Engine.physics_ticks_per_second * 2):
		await physics_frame
		if not flat.has_stream_playback() and not positional.has_stream_playback():
			break
	if flat.has_stream_playback() or positional.has_stream_playback():
		_fail("the audio fixtures did not finish")
		return
	print("typed material operations passed")
	quit()

func _check_viewport() -> bool:
	var spatial := TerraneSpatialController.new()
	spatial.ready_key = &"viewport-test"
	var display := Node3D.new()
	display.name = "Display"
	var screen := MeshInstance3D.new()
	screen.name = "Screen"
	var box := BoxMesh.new()
	var source := ProbeMaterial.new()
	box.material = source
	screen.mesh = box
	var feed := SubViewport.new()
	feed.name = "Feed"
	feed.size = Vector2i(16, 16)
	var disposable := SubViewport.new()
	disposable.name = "DisposableFeed"
	disposable.size = feed.size
	ProbeMaterial.disposable = disposable
	display.add_child(screen)
	display.add_child(feed)
	display.add_child(disposable)
	spatial.add_child(display)
	root.add_child(spatial)
	if not disposable.is_queued_for_deletion():
		_fail("copying the surface material did not run the fixture's storage getter")
		return false
	var assigned := screen.get_surface_override_material(0) as StandardMaterial3D
	if assigned == null or assigned == source or box.material != source or source.albedo_texture != null or assigned.albedo_texture != feed.get_texture():
		_fail("Terrane did not bind the viewport to a private surface material")
		return false
	return true

func _fail(detail: String) -> void:
	push_error(detail)
	quit(1)
