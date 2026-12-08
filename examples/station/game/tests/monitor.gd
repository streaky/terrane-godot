extends SceneTree

var capture_path := ""

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() == 2 and args[0] == "--capture":
		capture_path = args[1]
	elif args.size() == 1 and args[0].begins_with("--capture="):
		capture_path = args[0].trim_prefix("--capture=")
	elif not args.is_empty():
		_fail("usage: -- --capture PATH")
		return
	_run.call_deferred()

func _fail(message: String) -> void:
	push_error(message)
	quit(1)

func _rendered_frame() -> Image:
	# Allow a frame for each viewport: the parent can sample the previous feed.
	for frame in 3:
		await RenderingServer.frame_post_draw
	return root.get_texture().get_image()

func _pixel(camera: Camera3D, world: Vector3, image: Image) -> Vector2i:
	var image_scale := Vector2(image.get_size()) / root.get_visible_rect().size
	return Vector2i((camera.unproject_position(world) * image_scale).round())

func _delta(before: Image, after: Image, point: Vector2i) -> float:
	var a := before.get_pixelv(point)
	var b := after.get_pixelv(point)
	return maxf(absf(a.r - b.r), maxf(absf(a.g - b.g), absf(a.b - b.b)))

func _run() -> void:
	create_timer(15.0).timeout.connect(func(): _fail("Timed out waiting for the rendered station"))
	if change_scene_to_file("res://station.tscn") != OK:
		_fail("Could not open the station scene")
		return
	await scene_changed
	var screen := current_scene.get_node("Monitor/Screen") as MeshInstance3D
	var reference := current_scene.get_node("Monitor/Reference") as MeshInstance3D
	var feed := current_scene.get_node("Monitor/AltView") as SubViewport
	var alternate := feed.get_node("FeedCamera") as Camera3D
	var main := root.get_camera_3d()
	var source := reference.get_active_material(0) as StandardMaterial3D
	var assigned := screen.get_active_material(0) as StandardMaterial3D
	if source == null or assigned == null or screen.mesh != reference.mesh or screen.mesh.surface_get_material(0) != source or source == assigned or source.albedo_texture != null or assigned.albedo_texture != feed.get_texture():
		_fail("Terrane did not install a private viewport material on only the screen")
		return
	if main == null or feed.get_camera_3d() != alternate or alternate.get_world_3d() != main.get_world_3d() or main.global_transform.basis.z.dot(alternate.global_transform.basis.z) > 0.9:
		_fail("Expected a second current camera looking across the same world from a different angle")
		return

	# Capture the station in operation, not its first unsynchronized frame.
	(current_scene.get_node("Overlay/Console").find_child("Waypoint") as Button).pressed.emit()
	for tick in 40:
		await physics_frame
	# Freeze world motion so the camera mask is the only change between frames.
	paused = true
	var before := await _rendered_frame()
	if before == null or before.is_empty():
		_fail("No rendered main viewport image; run with a real display")
		return
	if not capture_path.is_empty() and before.save_png(capture_path) != OK:
		_fail("Could not save the complete station screenshot to " + capture_path)
		return
	alternate.cull_mask = 0
	var after := await _rendered_frame()
	if after == null or after.get_size() != before.get_size():
		_fail("No comparable main viewport image with the feed camera blanked")
		return

	# Project interior points on the actual in-world screen into the main
	# camera's image. Ignore its edges so geometry aliasing cannot pass the test.
	var image_bounds := Rect2i(Vector2i.ZERO, before.get_size())
	var quad := screen.mesh as QuadMesh
	var changed := 0
	var total := 0
	for y in range(-5, 6):
		for x in range(-9, 10):
			var sample := screen.to_global(Vector3(quad.size.x * x / 24.0, quad.size.y * y / 14.0, 0))
			var point := _pixel(main, sample, before)
			if not image_bounds.has_point(point):
				_fail("Monitor is outside the main camera frame")
				return
			if _delta(before, after, point) > 0.08:
				changed += 1
			total += 1
	if changed < 0.20 * total:
		_fail("Blanking only the alternate camera did not visibly change its in-world screen (%d/%d samples)" % [changed, total])
		return

	var button := _pixel(main, reference.global_position, before)
	for y in range(-1, 2):
		for x in range(-2, 3):
			var point := button + Vector2i(x, y)
			if not image_bounds.has_point(point) or _delta(before, after, point) > 0.02:
				_fail("The reference bezel detail changed when only the feed camera was blanked")
				return
	print("Private material and distinct alternate camera verified in the rendered station (%d/%d screen samples changed)" % [changed, total])
	quit()
