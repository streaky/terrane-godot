extends SceneTree

var driver: TerraneBehavior2D
var reply := ""


func _initialize() -> void:
	_run.call_deferred()


func _expect(condition: bool, detail: String) -> bool:
	if not condition:
		push_error("Grid chunk: " + detail)
		quit(1)
	return condition


func _probe(command: String, expected: String = "ok") -> bool:
	reply = "no response"
	driver.value = command
	driver.activate()
	return _expect(reply == expected, "%s: expected %s, got %s" % [command, expected, reply])


func _add_chunk(controller: Node3D, chunk_name: String, x: float) -> void:
	var chunk := Node3D.new()
	chunk.name = chunk_name
	chunk.position.x = x
	var surface := MeshInstance3D.new()
	surface.name = "Surface"
	var ground := StaticBody3D.new()
	ground.name = "Ground"
	var shape := CollisionShape3D.new()
	shape.name = "Shape"
	ground.add_child(shape)
	chunk.add_child(ground)
	chunk.add_child(surface)
	controller.add_child(chunk)


func _triangles(surface: MeshInstance3D, collider: CollisionShape3D) -> bool:
	var arrays := surface.mesh.surface_get_arrays(0)
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var shape := collider.shape as ConcavePolygonShape3D
	if not _expect(shape != null, "collision resource is not a triangle mesh"):
		return false
	var faces := shape.get_faces()
	if not _expect(vertices.size() == 6 and indices.size() == 12 and faces.size() == 12, "not a 3 by 2 sample grid"):
		return false
	for i in range(indices.size()):
		if not _expect(faces[i] == vertices[indices[i]], "collision triangle differs from render triangle"):
			return false
	for normal in normals:
		if not _expect(normal.y > 0 and normal.is_normalized(), "surface normals aren't upward and normalized"):
			return false
	return true


func _ray(x: float, z: float, height: float) -> bool:
	var query := PhysicsRayQueryParameters3D.create(Vector3(x, 5, z), Vector3(x, -5, z))
	var hit := root.find_world_3d().direct_space_state.intersect_ray(query)
	if not _expect(not hit.is_empty(), "a downward ray missed at (%s, %s)" % [x, z]):
		return false
	return _expect(is_equal_approx(hit.position.y, height) and hit.normal.y > 0,
		"wrong collision height or winding at (%s, %s): %s" % [x, z, hit])


func _run() -> void:
	driver = TerraneBehavior2D.new()
	driver.behavior = &"grid-chunk-test"
	driver.activated.connect(func(result: String) -> void: reply = result)
	root.add_child(driver)
	var controller := TerraneSpatialController.new()
	controller.ready_key = &"grid-chunk-test"
	_add_chunk(controller, "West", -1.0)
	_add_chunk(controller, "East", 0.0)
	var west := controller.get_node("West/Surface") as MeshInstance3D
	var west_shape := controller.get_node("West/Ground/Shape") as CollisionShape3D
	var east := controller.get_node("East/Surface") as MeshInstance3D
	var east_shape := controller.get_node("East/Ground/Shape") as CollisionShape3D
	var blue := StandardMaterial3D.new()
	blue.albedo_color = Color(0.125, 0.25, 0.75)
	var green := StandardMaterial3D.new()
	green.albedo_color = Color(0.25, 0.75, 0.125)
	var red := StandardMaterial3D.new()
	red.albedo_color = Color(0.75, 0.25, 0.125)
	var authored := PlaneMesh.new()
	authored.material = blue
	west.mesh = authored
	west.set_surface_override_material(0, green)
	east.material_override = red
	root.add_child(controller)

	if not _probe("initial"):
		return
	await physics_frame
	await physics_frame
	if not _ray(0.0, 0.25, 0.5):
		return
	if not _probe("raise") or not _triangles(west, west_shape) or not _triangles(east, east_shape):
		return
	if not _expect(west.mesh.surface_get_material(0) == blue and west.get_active_material(0) == green
		and east.get_active_material(0) == red and authored.material == blue,
		"replacement modified or lost an authored material"):
		return
	await physics_frame
	await physics_frame
	if not _ray(-0.1, 0.2, 0.75) or not _ray(0.0, 0.25, 1.0) or not _ray(0.125, 0.125, 0.84375):
		return

	var prior_mesh := west.mesh
	var prior_shape := west_shape.shape
	var failures := {
		"width": "Grid width must be at least 2 samples",
		"overflow": "Grid exceeds Godot's mesh index limits",
		"count": "Grid needs 9 height samples, got 6",
		"spacing": "Grid spacing must be finite and positive",
		"nan": "Grid sample 5 is not finite in Godot coordinates",
		"wrong-class": "Node3D %d is not a CollisionShape3D" % west.get_instance_id(),
	}
	for command: String in failures:
		if not _probe(command, failures[command]):
			return
		if not _expect(west.mesh == prior_mesh and west_shape.shape == prior_shape, "invalid update changed a live resource"):
			return
	west_shape.position.y = 1.0
	if not _probe("misaligned", "Grid mesh and collision shape must have the same finite global transform"):
		return
	if not _expect(west.mesh == prior_mesh and west_shape.shape == prior_shape, "misaligned update changed a live resource"):
		return
	print("Grid chunk: runtime contracts passed.")
	quit()
