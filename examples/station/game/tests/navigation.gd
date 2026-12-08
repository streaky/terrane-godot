extends SceneTree

const STATION := "res://station.tscn"
const ARRIVAL_DISTANCE := 0.004

func _initialize() -> void:
	_run.call_deferred()

func _fail(message: String) -> void:
	push_error(message)
	quit(1)

func _check_route(station: Node, to_island: bool) -> String:
	var rover := station.get_node("Navigation/Navigator") as Node3D
	var waypoint := station.get_node("Navigation/Waypoint") as Node3D
	var island := station.get_node("Navigation/IslandTarget") as Node3D
	var arrived := station.get_node("Navigation/Status/Arrived") as Label3D
	var following := station.get_node("Navigation/Status/Following") as Label3D
	var following_partial := station.get_node("Navigation/Status/FollowingPartial") as Label3D
	var blocked := station.get_node("Navigation/Status/Blocked") as Label3D
	var map := rover.get_world_3d().navigation_map
	var start := rover.global_position
	var saw_motion := false
	var partial := PackedVector3Array()
	var order := "Island" if to_island else "Waypoint"
	(station.get_node("Overlay/Console").find_child(order) as Button).pressed.emit()

	for tick in 360:
		await physics_frame
		var position := rover.global_position
		if position.x > -0.49 and position.z > 1.23:
			return "The rover cut across the missing corner instead of following the mesh path"
		if following.visible and position.distance_to(start) > 0.1:
			if to_island:
				return "The island order was incorrectly treated as a complete route"
			saw_motion = true
		if arrived.visible:
			if to_island:
				return "The partial leg incorrectly reported arrival"
			if not saw_motion or position.distance_to(waypoint.global_position) > ARRIVAL_DISTANCE:
				return "The reachable leg reported arrival before the rover reached the green waypoint"
			return ""
		if following_partial.visible and partial.is_empty():
			if not to_island:
				return "The reachable waypoint unexpectedly produced a partial route"
			partial = NavigationServer3D.map_get_path(map, start, island.global_position, true, 1)
			if partial.size() < 2 or partial[-1].distance_to(island.global_position) < 0.5:
				return "The disconnected station fixture did not yield a nontrivial partial path"
		if blocked.visible:
			if partial.is_empty() or position.distance_to(partial[-1]) > ARRIVAL_DISTANCE:
				return "The rover reported blocked before physically reaching the partial endpoint"
			for later_tick in 20:
				await physics_frame
				if arrived.visible or not blocked.visible or rover.global_position.distance_to(position) > ARRIVAL_DISTANCE:
					return "The rover moved or reported arrival after reaching the partial endpoint"
			return ""
	return "The rover never finished the requested route"

func _check_no_route() -> String:
	# The first station has already left. Use a new world so its map cannot
	# contain any regions from that run. Both regions here are on layer 2,
	# while the Terrane rover intentionally queries layer 1.
	var station := (load(STATION) as PackedScene).instantiate() as Node3D
	var walkable := station.get_node("Navigation/Walkable") as NavigationRegion3D
	var island := station.get_node("Navigation/Island") as NavigationRegion3D
	walkable.navigation_layers = 2
	island.navigation_layers = 2
	var viewport := SubViewport.new()
	viewport.own_world_3d = true
	root.add_child(viewport)
	viewport.add_child(station)
	var rover := station.get_node("Navigation/Navigator") as Node3D
	var waypoint := station.get_node("Navigation/Waypoint") as Node3D
	var no_route := station.get_node("Navigation/Status/NoRoute") as Label3D
	var start := rover.global_position
	var map := rover.get_world_3d().navigation_map
	var map_has_geometry := false
	(station.get_node("Overlay/Console").find_child("Waypoint") as Button).pressed.emit()
	for tick in 300:
		await physics_frame
		if rover.global_position.distance_to(start) > ARRIVAL_DISTANCE:
			return "The rover moved without a route"
		if no_route.visible:
			if NavigationServer3D.map_get_iteration_id(map) == 0:
				return "An unsynchronized map was reported as no route"
			if NavigationServer3D.map_get_path(map, start, waypoint.global_position, true, 2).is_empty():
				continue
			map_has_geometry = true
			break
	if not map_has_geometry:
		return "A synchronized map with walkable geometry did not report no route on the requested layer"

	# A valid empty snapshot must not permanently latch the rover in place:
	# publish new layer data and let the same Terrane controller recover.
	walkable.navigation_layers = 1
	for tick in 120:
		await physics_frame
		if rover.global_position.distance_to(start) > 0.05:
			if no_route.visible:
				return "The rover moved but still reported no route after synchronization"
			return ""
	return "The rover never retried after the map published a usable route"

func _check_unavailable(missing_node: String, break_replay: bool) -> String:
	var station := (load(STATION) as PackedScene).instantiate()
	var console := station.get_node("Overlay/Console")
	var waypoint := console.find_child("Waypoint") as Button
	var orders := waypoint.get_parent() as Control
	var state := console.get_node("State") as Label
	var order := console.get_node("Order") as Label
	var replay := console.find_child("Replay") as Control
	station.get_node(missing_node).free()
	if break_replay:
		# Keep a Control at the authored path, but give it no pressed signal.
		var parent := replay.get_parent()
		replay.free()
		var placeholder := Control.new()
		placeholder.hide()
		parent.add_child(placeholder)
		placeholder.name = "Replay"
		replay = placeholder
	root.add_child(station)

	var failure := ""
	if state.text != "DISPATCH UNAVAILABLE" or order.text != "STATION EQUIPMENT OFFLINE" or orders.visible:
		failure = "Missing %s did not leave the dispatch console visibly unavailable" % missing_node
	elif break_replay and replay.visible:
		failure = "The failed connection exposed an inert Replay control"
	elif not break_replay and (not replay.visible or root.gui_get_focus_owner() != replay):
		failure = "The unavailable console did not offer a keyboard retry"
	else:
		# Even a signal emitted on a hidden order must not clear the error.
		waypoint.pressed.emit()
		if order.text != "STATION EQUIPMENT OFFLINE":
			failure = "An order submitted after initialization failed cleared the unavailable message"
	station.free()
	return failure

func _run() -> void:
	create_timer(18.0).timeout.connect(func(): _fail("Timed out waiting for station navigation"))
	if change_scene_to_file(STATION) != OK:
		_fail("Could not open the station scene")
		return
	await scene_changed
	var station := current_scene
	var failure := await _check_route(station, false)
	if not failure.is_empty():
		_fail(failure)
		return
	(station.get_node("Overlay/Console").find_child("Replay") as Button).pressed.emit()
	await scene_changed
	station = current_scene
	failure = await _check_route(station, true)
	if not failure.is_empty():
		_fail(failure)
		return
	station.queue_free()
	await process_frame
	failure = await _check_no_route()
	if not failure.is_empty():
		_fail(failure)
		return
	failure = _check_unavailable("Navigation/Navigator", false)
	if failure.is_empty():
		failure = _check_unavailable("MountA", true)
	if not failure.is_empty():
		_fail(failure)
		return
	print("Station initialization failures left the console unavailable without exposing a disconnected Replay.")
	print("Terrane followed exact and partial paths without false arrival, waited on a synchronized empty query, and resumed after a map update.")
	quit()
