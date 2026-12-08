extends SceneTree

class ProbeMaterial extends StandardMaterial3D:
	var on_copy: Callable

	@export_storage var copy_probe: int:
		get:
			if on_copy.is_valid():
				var callback := on_copy
				on_copy = Callable()
				callback.call()
			return 0

class ProbeMesh extends Mesh:
	var geometry := ArrayMesh.new()
	var source := ProbeMaterial.new()
	var on_material_read: Callable
	var name_dispatches := 0

	func _init() -> void:
		geometry.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, BoxMesh.new().surface_get_arrays(0))

	func _get_rid() -> RID:
		return geometry.get_rid()

	func _get_surface_count() -> int:
		return geometry.get_surface_count()

	func _get_blend_shape_count() -> int:
		return 0

	func _get_aabb() -> AABB:
		return geometry.get_aabb()

	func _surface_get_material(_index: int) -> Material:
		if on_material_read.is_valid():
			var callback := on_material_read
			on_material_read = Callable()
			callback.call()
		return source

	@warning_ignore("native_method_override")
	func surface_get_material(index: int) -> Material:
		name_dispatches += 1
		return super.surface_get_material(index)

	func arm(action: Callable) -> void:
		# Wait until duplication starts so only the final material lookup mutates
		# the scene. The lookup itself still returns the original material.
		source.on_copy = _set_material_read.bind(action)

	func _set_material_read(action: Callable) -> void:
		on_material_read = action

	func remove_surface() -> void:
		geometry.clear_surfaces()
		emit_changed()

class ScriptedScreen extends MeshInstance3D:
	var name_dispatches := 0

	@warning_ignore("native_method_override")
	func get_material_override() -> Material:
		name_dispatches += 1
		return super.get_material_override()

	@warning_ignore("native_method_override")
	func get_mesh() -> Mesh:
		name_dispatches += 1
		return super.get_mesh()

	@warning_ignore("native_method_override")
	func get_surface_override_material_count() -> int:
		name_dispatches += 1
		return super.get_surface_override_material_count()

	@warning_ignore("native_method_override")
	func get_surface_override_material(surface: int) -> Material:
		name_dispatches += 1
		return super.get_surface_override_material(surface)

	@warning_ignore("native_method_override")
	func set_surface_override_material(surface: int, material: Material) -> void:
		name_dispatches += 1
		super.set_surface_override_material(surface, material)

	func native_surface_material() -> Material:
		return super.get_surface_override_material(0)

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
	var screen := ScriptedScreen.new()
	screen.name = "Screen"
	var box := BoxMesh.new()
	var source := ProbeMaterial.new()
	box.material = source
	screen.mesh = box
	# Confirm by-name dispatch reaches the script on this engine, without changing the mesh.
	screen.call(&"get_surface_override_material", 0)
	if screen.name_dispatches != 1:
		_fail("fixture did not shadow native methods on the receiving mesh")
		return false
	screen.name_dispatches = 0
	var feed := SubViewport.new()
	feed.name = "Feed"
	feed.size = Vector2i(16, 16)
	var disposable := SubViewport.new()
	disposable.name = "DisposableFeed"
	disposable.size = feed.size
	# Queue rather than free the viewport while the duplicate is in progress.
	source.on_copy = disposable.queue_free
	display.add_child(screen)
	display.add_child(feed)
	display.add_child(disposable)

	var virtual_screen := _probe_screen(display, "Virtual")
	var virtual_mesh := virtual_screen.mesh as ProbeMesh
	virtual_mesh.source.albedo_color = Color(0.25, 0.5, 0.75)
	var geometry_material := StandardMaterial3D.new()
	virtual_mesh.geometry.surface_set_material(0, geometry_material)
	# Calibrate the dispatch counter without substituting a different material.
	if virtual_mesh.call(&"surface_get_material", 0) != virtual_mesh.source or virtual_mesh.name_dispatches != 1:
		_fail("fixture did not reach the custom mesh's same-named script method")
		return false
	virtual_mesh.name_dispatches = 0

	var hidden := _probe_screen(display, "Hidden")
	var whole_override := StandardMaterial3D.new()
	(hidden.mesh as ProbeMesh).arm(hidden.set_material_override.bind(whole_override))

	var overridden := _probe_screen(display, "Overridden")
	var surface_override := StandardMaterial3D.new()
	(overridden.mesh as ProbeMesh).arm(overridden.set_surface_override_material.bind(0, surface_override))

	var switched := _probe_screen(display, "Switched")
	var old_mesh := switched.mesh as ProbeMesh
	var new_mesh := BoxMesh.new()
	new_mesh.material = old_mesh.source
	old_mesh.arm(switched.set_mesh.bind(new_mesh))

	var emptied := _probe_screen(display, "Emptied")
	var emptied_mesh := emptied.mesh as ProbeMesh
	emptied_mesh.arm(emptied_mesh.remove_surface)

	spatial.add_child(display)
	root.add_child(spatial)
	if not disposable.is_queued_for_deletion():
		_fail("copying the surface material did not run the fixture's storage getter")
		return false
	if hidden.material_override != whole_override or hidden.get_surface_override_material(0) != null:
		_fail("binding ignored the whole-mesh override installed by the asset getter")
		return false
	if overridden.get_surface_override_material(0) != surface_override:
		_fail("binding replaced the surface override installed by the asset getter")
		return false
	if switched.mesh != new_mesh or switched.get_surface_override_material(0) != null:
		_fail("binding ignored the replacement mesh installed by the asset getter")
		return false
	if emptied.mesh != emptied_mesh or emptied.get_surface_override_material_count() != 0:
		_fail("the asset getter did not remove the receiving surface during binding")
		return false
	if screen.name_dispatches != 0:
		_fail("viewport binding dispatched a mesh read or assignment to the receiving script")
		return false
	var assigned := screen.native_surface_material() as StandardMaterial3D
	if assigned == null or assigned == source or box.material != source or source.albedo_texture != null or assigned.albedo_texture != feed.get_texture():
		_fail("Terrane did not bind the viewport to a private surface material")
		return false
	if virtual_mesh.name_dispatches != 0:
		_fail("viewport binding called the custom mesh's same-named script method")
		return false
	var virtual_material := virtual_screen.get_surface_override_material(0) as StandardMaterial3D
	if virtual_material == null or virtual_material == virtual_mesh.source or virtual_material.albedo_color != virtual_mesh.source.albedo_color or virtual_material.albedo_texture != feed.get_texture() or virtual_mesh.source.albedo_texture != null:
		_fail("Terrane did not derive the private material from the custom mesh's _surface_get_material")
		return false
	return true

func _probe_screen(display: Node3D, screen_name: String) -> MeshInstance3D:
	var screen := MeshInstance3D.new()
	screen.name = screen_name
	screen.mesh = ProbeMesh.new()
	display.add_child(screen)
	return screen

func _fail(detail: String) -> void:
	push_error(detail)
	quit(1)
