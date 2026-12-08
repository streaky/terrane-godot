extends SceneTree

const STEPS := 11
const SPEED := 30.0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var scene := load("res://motion.tscn") as PackedScene
	if scene == null:
		_fail("Could not load motion.tscn")
		return

	var motion := scene.instantiate()
	var first := motion.get_node_or_null("First") as Node2D
	var second := motion.get_node_or_null("Second") as Node2D
	if first == null or second == null or not first.is_class("TerranePhysicsNode2D") or not second.is_class("TerranePhysicsNode2D"):
		motion.free()
		_fail("Expected First and Second to be TerranePhysicsNode2D instances")
		return

	var first_start := first.position
	var second_start := second.position
	if first_start.is_equal_approx(second_start):
		motion.free()
		_fail("The two instances must start from distinct positions")
		return

	# First must not inherit a worker group, and Second must override an
	# explicit one. Validate before yielding to any physics tick.
	motion.process_thread_group = Node.PROCESS_THREAD_GROUP_SUB_THREAD
	second.process_thread_group = Node.PROCESS_THREAD_GROUP_SUB_THREAD
	await process_frame
	root.add_child(motion)
	if first.process_thread_group != Node.PROCESS_THREAD_GROUP_MAIN_THREAD or second.process_thread_group != Node.PROCESS_THREAD_GROUP_MAIN_THREAD:
		motion.free()
		_fail("Terrane physics controllers did not select the main thread")
		return
	# physics_frame is emitted before the node callbacks. Compare positions
	# at the same point in the loop so exactly STEPS callbacks have elapsed.
	await physics_frame
	await _step_physics()
	var displacement := Vector2(SPEED * STEPS / Engine.physics_ticks_per_second, 0.0)
	if not _expect_position(first, first_start + displacement):
		return
	if not _expect_position(second, second_start + displacement):
		return

	motion.remove_child(first)
	first.free()
	await _step_physics()
	if not _expect_position(second, second_start + 2.0 * displacement):
		return

	print("Both markers moved at 30 px/s; Second kept moving after First was freed.")
	quit()


func _step_physics() -> void:
	for _step in STEPS:
		await physics_frame


func _expect_position(marker: Node2D, expected: Vector2) -> bool:
	if marker.position.is_equal_approx(expected):
		return true
	_fail("%s: expected position %s, got %s" % [marker.name, expected, marker.position])
	return false


func _fail(message: String) -> void:
	push_error(message)
	quit(1)
