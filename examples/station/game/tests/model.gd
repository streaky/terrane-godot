extends SceneTree

const MOTION_DISTANCE := 0.05


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var scene := load("res://station.tscn") as PackedScene
	if scene == null:
		_fail("Could not load the station scene")
		return
	var station := scene.instantiate() as Node3D
	station.process_thread_group = Node.PROCESS_THREAD_GROUP_SUB_THREAD
	var station_parent := Node3D.new()
	root.add_child(station_parent)
	station_parent.add_child(station)
	if station.process_thread_group != Node.PROCESS_THREAD_GROUP_MAIN_THREAD:
		station.free()
		_fail("The spatial controller did not select the main thread")
		return
	var carrier := station.get_node_or_null("MountA") as Node3D
	var dock := station.get_node_or_null("MountB") as Node3D
	if carrier == null or dock == null:
		_fail("The station is missing its model mounts")
		return
	var drone: Node3D
	for child in carrier.get_children():
		if child is Node3D and child.scene_file_path.ends_with("/service-drone.gltf"):
			drone = child
			break
	if drone == null or not _contains_mesh(drone):
		_fail("The Terrane ready callback did not attach the imported service-drone mesh")
		return

	var expected_local := Transform3D(Basis(Vector3.UP, PI / 2), Vector3(0.04, 0.22, 0.18))
	if not drone.transform.is_equal_approx(expected_local):
		_fail("The imported model did not receive its local turn and world lift")
		return
	var initial_carrier := carrier.global_transform
	var initial_world := drone.global_transform
	var previous_local := drone.transform
	var previous_world := drone.global_transform
	var phase := 0
	var followed_carrier := false
	var returned_world := Transform3D.IDENTITY
	(station.get_node("Overlay/Console").find_child("Waypoint") as Button).pressed.emit()
	station.process_thread_group = Node.PROCESS_THREAD_GROUP_INHERIT
	await physics_frame
	station_parent.process_thread_group = Node.PROCESS_THREAD_GROUP_SUB_THREAD
	if station.process_thread_group != Node.PROCESS_THREAD_GROUP_MAIN_THREAD:
		_fail("The spatial controller followed a later ancestor change onto a worker")
		return
	# Observe before each fixed callback: the preceding and current samples
	# straddle exactly one Terrane tick, even if render frames are skipped.
	for _tick in range(Engine.physics_ticks_per_second * 5):
		await physics_frame
		if not is_instance_valid(drone):
			_fail("The spawned scene was replaced or freed during handoff")
			return
		var parent := drone.get_parent()
		if phase == 0 and parent == carrier:
			if not drone.transform.is_equal_approx(expected_local):
				_fail("Moving the carrier changed the drone's local pose")
				return
			if carrier.global_position.distance_to(initial_carrier.origin) > MOTION_DISTANCE:
				if drone.global_position.distance_to(initial_world.origin) <= MOTION_DISTANCE or not drone.global_transform.is_equal_approx(carrier.global_transform * expected_local):
					_fail("The drone did not follow the moving carrier")
					return
				followed_carrier = true
		elif phase == 0 and parent == dock:
			if not followed_carrier:
				_fail("The drone moved to the dock before visibly following the carrier")
				return
			station_parent.process_thread_group = Node.PROCESS_THREAD_GROUP_INHERIT
			if station.process_thread_group != Node.PROCESS_THREAD_GROUP_INHERIT:
				_fail("The spatial controller did not rejoin its main-thread ancestor")
				return
			if not drone.global_transform.is_equal_approx(previous_world) or drone.basis.is_equal_approx(previous_local.basis):
				_fail("Keep-world did not preserve the full world pose and change the local basis")
				return
			phase = 1
		elif phase == 1 and parent == carrier:
			if not drone.transform.is_equal_approx(previous_local) or drone.global_transform.basis.is_equal_approx(previous_world.basis):
				_fail("Keep-local did not preserve the full local pose and change the world basis")
				return
			if not drone.global_transform.is_equal_approx(carrier.global_transform * previous_local):
				_fail("Keep-local did not place the drone relative to the new parent")
				return
			returned_world = drone.global_transform
			phase = 2
		elif phase == 2 and parent == carrier:
			if drone.global_position.distance_to(returned_world.origin) > MOTION_DISTANCE:
				print("Imported model followed the moving carrier and preserved the requested full poses on both handoffs.")
				quit()
				return
		elif phase != 1 or parent != dock:
			_fail("The spawned model ended up under an unexpected parent")
			return
		previous_local = drone.transform
		previous_world = drone.global_transform
	_fail("Timed out waiting for the imported model to complete both handoffs and resume moving")


func _contains_mesh(node: Node) -> bool:
	if node is MeshInstance3D and node.mesh != null and node.mesh.get_surface_count() > 1:
		return true
	for child in node.get_children():
		if _contains_mesh(child):
			return true
	return false


func _fail(message: String) -> void:
	push_error(message)
	quit(1)
