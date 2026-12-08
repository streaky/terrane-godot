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
	for body in [query, moving, reset_target, detached, stale, plain]:
		controller.add_child(body)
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
	print("Rigid physics: runtime contracts passed.")
	quit()
