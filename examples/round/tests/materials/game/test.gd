extends SceneTree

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

	var shared := ResourceLoader.load("user://material.tres") as ShaderMaterial
	var texture_asset := ResourceLoader.load("user://texture.tres") as Texture2D
	if shared == null or texture_asset == null:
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
	root.add_child(scene) # Runs the external Terrane consumer synchronously.

	if not scene.has_node("Passed"):
		_fail("Terrane did not observe the expected typed diagnostics and successes")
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
	print("typed material operations passed")
	quit()

func _fail(detail: String) -> void:
	push_error(detail)
	quit(1)
