extends SceneTree

var driver: TerraneBehavior2D
var reply := ""


func _initialize() -> void:
	_run.call_deferred()


func _expect(condition: bool, detail: String) -> bool:
	if not condition:
		push_error("Rendering: " + detail)
		quit(1)
	return condition


func _probe(command: String, expected: String = "ok") -> bool:
	reply = "no response"
	driver.value = command
	driver.activate()
	return _expect(reply == expected, "%s: expected %s, got %s" % [command, expected, reply])


func _run() -> void:
	driver = TerraneBehavior2D.new()
	driver.behavior = &"rendering-test"
	driver.activated.connect(func(result: String) -> void: reply = result)
	root.add_child(driver)

	var controller := TerraneSpatialController.new()
	controller.ready_key = &"rendering-test"
	var sun := DirectionalLight3D.new()
	sun.name = "Sun"
	sun.light_color = Color(0.25, 0.5, 0.75, 0.5)
	sun.light_energy = 0.25
	var omni := OmniLight3D.new()
	omni.name = "Omni"
	omni.light_energy = 0.75
	var shared := Environment.new()
	shared.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	shared.ambient_light_sky_contribution = 0.0
	shared.ambient_light_color = Color(0.125, 0.25, 0.5)
	shared.ambient_light_energy = 0.5
	shared.background_mode = Environment.BG_COLOR
	shared.background_color = Color(0.5, 0.25, 0.125)
	shared.background_energy_multiplier = 0.75
	var world_env := WorldEnvironment.new()
	world_env.name = "World"
	world_env.environment = shared
	var camera := Camera3D.new()
	camera.environment = shared
	for node in [sun, omni, world_env, camera]:
		controller.add_child(node)
	root.add_child(controller)

	if not _probe("read") or not _probe("write"):
		return
	if not _expect(sun.light_energy == 2.5 and sun.light_color == Color(1.25, 0.375, 0.125), "Writes did not set the native directional light properties"):
		return
	if not _expect(world_env.environment == shared and camera.environment == shared, "Writes replaced rather than editing the assigned resource"):
		return
	if not _expect(camera.environment.ambient_light_color == Color(0.625, 0.375, 0.75) and camera.environment.ambient_light_energy == 0.125, "The second resource user did not see ambient changes"):
		return
	if not _expect(camera.environment.background_color == Color(0.25, 0.75, 0.375) and camera.environment.background_energy_multiplier == 1.5, "The second resource user did not see background changes"):
		return
	if not _expect(shared.background_mode == Environment.BG_COLOR and shared.ambient_light_source == Environment.AMBIENT_SOURCE_COLOR, "Writes changed the authored source modes"):
		return
	if not _probe("wrong-light", "Expected DirectionalLight3D for node %d, found OmniLight3D" % omni.get_instance_id()):
		return
	if not _expect(omni.light_energy == 0.75, "Wrong-class call modified an OmniLight3D"):
		return
	if not _probe("wrong-world", "scene view path 'Sun' expected WorldEnvironment, found DirectionalLight3D"):
		return
	if not _probe("missing-path", "scene view path 'Missing' is missing (expected WorldEnvironment)"):
		return
	if not _probe("negative-energy", "Render energy requires a finite, nonnegative value within float32 range"):
		return
	if not _probe("infinite-color", "Render color requires finite, nonnegative components within float32 range"):
		return
	if not _expect(sun.light_energy == 2.5 and shared.ambient_light_color == Color(0.625, 0.375, 0.75), "Invalid input changed a live property"):
		return

	var world_id := world_env.get_instance_id()
	world_env.environment = null
	if not _probe("missing-resource", "WorldEnvironment %d has no assigned Environment" % world_id):
		return
	var replacement := Environment.new()
	replacement.background_energy_multiplier = 0.25
	world_env.environment = replacement
	if not _probe("replacement-resource"):
		return
	if not _expect(replacement.background_energy_multiplier == 0.0 and shared.background_energy_multiplier == 1.5, "A previously bound handle did not target only the new resource"):
		return

	var light_id := sun.get_instance_id()
	controller.queue_free()
	var stale_light := "DirectionalLight3D %d is stale or queued for deletion" % light_id
	var stale_world := "WorldEnvironment %d is stale or queued for deletion" % world_id
	if not _probe("stale-light", stale_light) or not _probe("stale-world", stale_world):
		return
	await controller.tree_exited
	await process_frame
	if not _probe("stale-light", stale_light) or not _probe("stale-world", stale_world):
		return
	print("Rendering: runtime contracts passed.")
	quit(0)
