extends SceneTree

const STEPS := 11
const SPEED := 30.0


class PositionProbe extends Node:
	var marker: Node2D
	var sample: Vector2

	func _physics_process(_delta: float) -> void:
		sample = marker.position


class WorkerOnReady extends Node:
	func _ready() -> void:
		process_thread_group = Node.PROCESS_THREAD_GROUP_SUB_THREAD


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var scene := load(ProjectSettings.get_setting("application/run/main_scene")) as PackedScene
	if scene == null:
		_fail("Could not load the project's main scene")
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

	# First inherits through Motion and must respond when the distant
	# ancestor switches in _ready(). Second explicitly selects a worker group.
	var worker := WorkerOnReady.new()
	worker.add_child(motion)
	second.process_thread_group = Node.PROCESS_THREAD_GROUP_SUB_THREAD
	await process_frame
	root.add_child(worker)
	if first.process_thread_group != Node.PROCESS_THREAD_GROUP_MAIN_THREAD or second.process_thread_group != Node.PROCESS_THREAD_GROUP_MAIN_THREAD:
		worker.free()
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

	# Changing the ancestor back while in the tree should rejoin its group,
	# without changing Second's fallback for its explicitly authored worker group.
	worker.process_thread_group = Node.PROCESS_THREAD_GROUP_MAIN_THREAD
	if first.process_thread_group != Node.PROCESS_THREAD_GROUP_INHERIT or second.process_thread_group != Node.PROCESS_THREAD_GROUP_MAIN_THREAD:
		_fail("Returning the ancestor to Main Thread did not restore only inherited settings")
		return
	worker.process_thread_group = Node.PROCESS_THREAD_GROUP_SUB_THREAD
	if first.process_thread_group != Node.PROCESS_THREAD_GROUP_MAIN_THREAD:
		_fail("An ancestor group change after physics began did not move First to Main Thread")
		return
	motion.reparent(root)
	if first.process_thread_group != Node.PROCESS_THREAD_GROUP_INHERIT or second.process_thread_group != Node.PROCESS_THREAD_GROUP_MAIN_THREAD:
		_fail("Reparenting lost First's inheritance or Second's explicit fallback")
		return

	motion.remove_child(first)
	first.free()
	await _step_physics()
	if not _expect_position(second, second_start + 2.0 * displacement):
		return

	worker.free()
	motion.free()
	if not await _check_ordering(scene, root, "default main group"):
		return

	# An explicit Main ancestor masks a more distant Sub Thread ancestor.
	var outer_worker := Node.new()
	outer_worker.process_thread_group = Node.PROCESS_THREAD_GROUP_SUB_THREAD
	var main := Node.new()
	main.process_thread_group = Node.PROCESS_THREAD_GROUP_MAIN_THREAD
	outer_worker.add_child(main)
	root.add_child(outer_worker)
	var ordered := await _check_ordering(scene, main, "nearest explicit main group", outer_worker)
	outer_worker.free()
	if not ordered:
		return
	if not await _check_pinned_group(scene):
		return
	if not await _check_blocked_exit(scene):
		return

	print("Motion preserved both tree and physics priority ordering within main-thread groups.")
	print("Both markers moved at 30 px/s; Second kept moving after First was freed.")
	quit()


func _check_pinned_group(scene: PackedScene) -> bool:
	var motion := scene.instantiate()
	var first := motion.get_node("First") as Node2D
	var second := motion.get_node("Second") as Node2D
	var ancestor := Node.new()
	ancestor.add_child(motion)
	root.add_child(ancestor)

	first.process_thread_group = Node.PROCESS_THREAD_GROUP_MAIN_THREAD
	second.process_thread_group = Node.PROCESS_THREAD_GROUP_MAIN_THREAD
	ancestor.set_block_signals(true)
	ancestor.process_thread_group = Node.PROCESS_THREAD_GROUP_SUB_THREAD
	ancestor.set_block_signals(false)
	await physics_frame
	var first_start := first.position
	var second_start := second.position
	await _step_physics()
	var displacement := Vector2(SPEED * STEPS / Engine.physics_ticks_per_second, 0.0)
	var moving := _expect_position(first, first_start + displacement) and _expect_position(second, second_start + displacement)
	ancestor.free()
	return moving


func _check_blocked_exit(scene: PackedScene) -> bool:
	var worker := Node.new()
	worker.process_thread_group = Node.PROCESS_THREAD_GROUP_SUB_THREAD
	root.add_child(worker)
	var motion := scene.instantiate()
	var first := motion.get_node("First") as Node2D
	var second := motion.get_node("Second") as Node2D
	second.process_thread_group = Node.PROCESS_THREAD_GROUP_MAIN_THREAD
	worker.add_child(motion)
	first.set_block_signals(true)

	worker.remove_child(motion)
	if not worker.get_signal_connection_list("property_list_changed").is_empty():
		motion.free()
		worker.free()
		_fail("Blocked subtree exit left watchers on the old ancestor")
		return false
	await process_frame
	if first.process_thread_group != Node.PROCESS_THREAD_GROUP_INHERIT:
		motion.free()
		worker.free()
		_fail("Blocked subtree exit did not restore inheritance on detach")
		return false

	worker.add_child(motion)
	motion.reparent(root)
	if first.process_thread_group != Node.PROCESS_THREAD_GROUP_INHERIT:
		motion.free()
		worker.free()
		_fail("Blocked subtree exit did not restore inheritance on immediate re-entry")
		return false
	await physics_frame
	var start := first.position
	await _step_physics()
	var displacement := Vector2(SPEED * STEPS / Engine.physics_ticks_per_second, 0.0)
	if not _expect_position(first, start + displacement):
		motion.free()
		worker.free()
		return false

	# Free the muted controller before its deferred restoration can run, leaving
	# the ancestor alive while any queued cleanup and later group edits run.
	motion.reparent(worker)
	motion.free()
	await process_frame
	worker.process_thread_group = Node.PROCESS_THREAD_GROUP_MAIN_THREAD
	worker.free()
	return true


func _check_ordering(scene: PackedScene, parent: Node, label: String, old_parent: Node = null) -> bool:
	var motion := scene.instantiate()
	var marker := motion.get_node("First") as Node2D
	marker.process_physics_priority = 0
	var before := PositionProbe.new()
	before.marker = marker
	motion.add_child(before)
	motion.move_child(before, marker.get_index())
	var after := PositionProbe.new()
	after.marker = marker
	motion.add_child(after)
	if old_parent != null:
		var explicit := motion.get_node("Second") as Node2D
		explicit.process_thread_group = Node.PROCESS_THREAD_GROUP_MAIN_THREAD
		old_parent.add_child(motion)
		motion.reparent(parent)
		if explicit.process_thread_group != Node.PROCESS_THREAD_GROUP_MAIN_THREAD:
			motion.free()
			_fail("Reparenting discarded an explicitly authored Main Thread group")
			return false
	else:
		parent.add_child(motion)

	# With equal priorities, the sibling before First must see the old
	# position and the sibling after it must see the new position.
	await physics_frame
	var start := marker.position
	await physics_frame
	if not _saw_tick(before, after, start):
		motion.free()
		_fail("%s: siblings did not bracket First's tick in tree order" % label)
		return false

	# Reverse their callback order without changing their tree positions.
	before.process_physics_priority = 1
	after.process_physics_priority = -1
	start = marker.position
	await physics_frame
	var ordered := _saw_tick(after, before, start)
	motion.free()
	if not ordered:
		_fail("%s: physics priority did not override tree order" % label)
	return ordered


func _saw_tick(early: PositionProbe, late: PositionProbe, start: Vector2) -> bool:
	var end := start + Vector2(SPEED / Engine.physics_ticks_per_second, 0.0)
	return early.sample.is_equal_approx(start) and late.sample.is_equal_approx(end)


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
