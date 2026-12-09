extends SceneTree

const RESET_ERROR := "Rigid-body reset requires a finite pose with a proper orthonormal basis"
const RESET_LINEAR := Vector3(1, 2, 3)
const RESET_ANGULAR := Vector3(0, 2, 0)

var driver: TerraneBehavior2D
var reply := ""


func _initialize() -> void:
	_run.call_deferred()


func _command(command: String) -> String:
	reply = "no response"
	driver.value = command
	driver.activate()
	return reply


func _expect(condition: bool, detail: String) -> bool:
	if not condition:
		push_error("Rigid physics: " + detail)
		quit(1)
	return condition


func _expect_reply(command: String, actual: String, expected: String) -> bool:
	return _expect(actual == expected, "%s: expected %s, got %s" % [command, expected, actual])


func _probe(command: String, expected: String) -> bool:
	if not _expect_reply(command, _command(command), "scheduled"):
		return false
	# physics_frame is emitted before node callbacks. Wait through a full step.
	await physics_frame
	await physics_frame
	return _expect_reply(command, _command("result"), expected)


func _body(body_name: String, at: Vector3, layer: int, shape: Shape3D = null) -> RigidBody3D:
	var body := RigidBody3D.new()
	body.name = body_name
	body.position = at
	body.collision_layer = layer
	body.collision_mask = 0
	body.gravity_scale = 0.0
	body.can_sleep = false
	body.linear_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	body.angular_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	if shape:
		var collider := CollisionShape3D.new()
		collider.shape = shape
		body.add_child(collider)
	return body


func _add_shape(body: CollisionObject3D, shape: Shape3D) -> void:
	var collider := CollisionShape3D.new()
	collider.shape = shape
	body.add_child(collider)


func _add_world_ray_bodies(controller: Node3D, box: BoxShape3D) -> void:
	# The ray runs down world Y: first through the area, then the tilted
	# occluder, then the target, all on the ray's candidate layers.
	var area := Area3D.new()
	area.position = Vector3(12.0, 7.5, 1.0)
	area.collision_layer = 8
	area.collision_mask = 0
	var sphere := SphereShape3D.new()
	sphere.radius = 0.2
	_add_shape(area, sphere)
	controller.add_child(area)

	var occluder := CharacterBody3D.new()
	occluder.name = "RayOccluder"
	occluder.position = Vector3(12.0, 5.0, 1.0)
	occluder.rotation.z = PI / 6.0
	occluder.collision_layer = 8
	occluder.collision_mask = 0
	_add_shape(occluder, box)
	controller.add_child(occluder)

	var target := StaticBody3D.new()
	target.name = "RayTarget"
	target.position = Vector3(12.0, 1.0, 1.0)
	target.collision_layer = 1 << 31
	target.collision_mask = 0
	_add_shape(target, box)
	controller.add_child(target)


func _add_character(controller: Node3D) -> CharacterBody3D:
	var frame := Node3D.new()
	frame.name = "CharacterFrame"
	frame.rotation.y = PI / 2.0
	controller.add_child(frame)
	var body := CharacterBody3D.new()
	body.name = "Character"
	body.motion_mode = CharacterBody3D.MOTION_MODE_FLOATING
	body.collision_layer = 4
	body.collision_mask = 4
	var sphere := SphereShape3D.new()
	sphere.radius = 0.25
	_add_shape(body, sphere)
	frame.add_child(body)

	# The wall's near face is at world x=1, so the sphere stops just before x=0.75.
	var wall := StaticBody3D.new()
	wall.position = Vector3(1.5, 0.0, 0.0)
	wall.collision_layer = 4
	wall.collision_mask = 0
	var box := BoxShape3D.new()
	box.size = Vector3(1.0, 4.0, 8.0)
	_add_shape(wall, box)
	controller.add_child(wall)
	return body


func _character_checks(body: CharacterBody3D, plain: Node3D) -> bool:
	# The preceding probes resume on physics_frame; run this one in the idle phase.
	await process_frame
	body.velocity = Vector3(-3.0, 2.0, -1.0)
	var velocity := body.velocity
	var position := body.position
	var outside := _command("character-outside")
	if not _expect_reply("character-outside", outside, "Character movement requires a physics frame"):
		return false
	if not _expect(body.position == position and body.velocity == velocity, "out-of-frame move mutated the character"):
		return false

	var plain_position := plain.position
	var wrong_class := "Node3D %d is not a CharacterBody3D" % plain.get_instance_id()
	if not await _probe("character-wrong-class", wrong_class):
		return false
	if not _expect(plain.position == plain_position, "wrong-class move changed the node position"):
		return false

	for command in ["character-nan", "character-infinite", "character-overflow"]:
		if not await _probe(command, "Character velocity must be finite in Godot coordinates"):
			return false
		if not _expect(body.position == position and body.velocity == velocity, "%s mutated the character" % command):
			return false

	var start := body.global_position
	if not await _probe("character-move", "ok"):
		return false
	var flight := Vector3(18.0, 0.0, 12.0) / Engine.physics_ticks_per_second
	if not _expect((body.global_position - start - flight).length() < 0.001, "free motion did not use world-space velocity for one tick"):
		return false

	body.global_position = Vector3(0.6, 0.0, 0.0)
	start = body.global_position
	if not await _probe("character-move", "ok"):
		return false
	var slide := body.global_position - start
	if not _expect(slide.x > 0.13 and slide.x < 0.16 and slide.z > 0.15 and absf(slide.y) < 0.001,
			"expected the wall to block X while allowing a slide along Z; got %s" % slide):
		return false
	if not _expect(body.motion_mode == CharacterBody3D.MOTION_MODE_FLOATING, "move changed the scene's motion mode"):
		return false

	var body_id := body.get_instance_id()
	body.get_parent().remove_child(body)
	velocity = body.velocity
	position = body.position
	var detached_ok := await _probe("character-unavailable", "Node3D %d is not in the scene tree" % body_id)
	var unchanged := body.position == position and body.velocity == velocity
	body.free()
	if not detached_ok or not _expect(unchanged, "detached move mutated the character"):
		return false
	return await _probe("character-unavailable", "Node3D %d is stale or queued for deletion" % body_id)


func _run() -> void:
	driver = TerraneBehavior2D.new()
	driver.behavior = &"rigid-test"
	driver.activated.connect(func (result: String) -> void: reply = result)
	root.add_child(driver)

	var controller := TerraneSpatialController.new()
	controller.ready_key = &"rigid-test"
	controller.physics_key = &"rigid-test"
	var box := BoxShape3D.new()
	box.size = Vector3(2, 2, 2)
	var query := _body("Query", Vector3(1.25, 5, 0.5), 1, box)
	var sphere := SphereShape3D.new()
	sphere.radius = 2.0
	var moving := _body("Moving", Vector3(0.25, 0, 0.5), 2, sphere)
	var reset_target := _body("Reset", Vector3(10, 2, 3), 0, box)
	var detached := _body("Detached", Vector3.ZERO, 0)
	var stale := _body("Stale", Vector3.ZERO, 0)
	var plain := Node3D.new()
	plain.name = "Plain"
	plain.position = Vector3(80.0, 5.0, 0.0)
	for body in [query, moving, reset_target, detached, stale, plain]:
		controller.add_child(body)
	var character := _add_character(controller)
	_add_world_ray_bodies(controller, box)
	root.add_child(controller)

	var detached_id := detached.get_instance_id()
	var stale_id := stale.get_instance_id()
	var plain_id := plain.get_instance_id()
	controller.remove_child(detached)
	stale.free()
	moving.linear_velocity = Vector3(0, 3, 0)
	moving.angular_velocity = Vector3(0, 2, 0)
	reset_target.linear_velocity = RESET_LINEAR
	reset_target.angular_velocity = RESET_ANGULAR

	if not _expect_reply("outside", _command("outside"), "Rigid physics operations require a registered spatial physics callback"):
		detached.free()
		return
	var checks := {
		"surface": "ok",
		"exclusion": "ok",
		"wrong-class": "Node3D %d is not a RigidBody3D" % plain_id,
		"detached": "Node3D %d is not in the scene tree" % detached_id,
		"stale": "Node3D %d is stale or queued for deletion" % stale_id,
		"nonfinite": "Rigid-body local point must be finite in Godot coordinates",
		"negative-mask": "Ray mask must fit 32 unsigned bits",
		"oversized-mask": "Ray mask must fit 32 unsigned bits",
		"world-nearest": "ok",
		"world-mask": "ok",
		"world-exclusion": "ok",
		"world-miss": "ok",
		"world-zero-mask": "ok",
		"world-detached-anchor": "Node3D %d is not in the scene tree" % detached_id,
		"world-stale-anchor": "Node3D %d is stale or queued for deletion" % stale_id,
		"world-wrong-exclusion": "Node3D %d is not a 3D collision body" % plain_id,
		"world-detached-exclusion": "Node3D %d is not in the scene tree" % detached_id,
		"world-stale-exclusion": "Node3D %d is stale or queued for deletion" % stale_id,
		"world-negative-mask": "Ray mask must fit 32 unsigned bits",
		"world-oversized-mask": "Ray mask must fit 32 unsigned bits",
		"world-invalid-start": "Ray start must be finite in Godot coordinates",
		"world-invalid-end": "Ray end must be finite in Godot coordinates",
		"singular": RESET_ERROR,
		"scaled": RESET_ERROR,
		"sheared": RESET_ERROR,
		"reflected": RESET_ERROR,
		"rotation": "ok",
	}
	for command in checks:
		if not await _probe(command, checks[command]):
			detached.free()
			return
		if checks[command] == RESET_ERROR:
			# Verify the completed step as well as the synchronous Terrane samples.
			if not _expect(reset_target.linear_velocity.is_equal_approx(RESET_LINEAR)
					and reset_target.angular_velocity.is_equal_approx(RESET_ANGULAR)
					and not reset_target.freeze, "%s reset changed the body's motion" % command):
				detached.free()
				return
	detached.free()

	var rotated := Transform3D(Basis(Vector3(0, 0, -1), Vector3.UP, Vector3.RIGHT), Vector3(20, 6, -3))
	if not _expect(reset_target.global_transform.is_equal_approx(rotated), "valid rigid rotation was not applied"):
		return
	if not _expect(reset_target.linear_velocity.is_zero_approx() and reset_target.angular_velocity.is_zero_approx(), "valid reset did not clear both velocities"):
		return
	# The callback guard must not leak after a successful fixed-step probe either.
	if not _expect_reply("outside", _command("outside"), "Rigid physics operations require a registered spatial physics callback"):
		return
	if not _expect_reply("world-outside", _command("world-outside"), "World ray queries require a registered spatial physics callback"):
		return
	if not await _character_checks(character, plain):
		return
	print("Rigid physics: runtime contracts passed.")
	quit()
