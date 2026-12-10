extends SceneTree

var driver: TerraneBehavior2D
var reply := ""


func _initialize() -> void:
	_run.call_deferred()


func _expect(condition: bool, detail: String) -> bool:
	if not condition:
		push_error("Spatial menu: " + detail)
		quit(1)
	return condition


func _probe(command: String, expected: String) -> bool:
	reply = "no response"
	driver.value = command
	driver.activate()
	var matched := reply == expected if expected == "ok" else expected in reply
	return _expect(matched, "%s: expected %s, got %s" % [command, expected, reply])


func _new_owner() -> TerraneSpatialController:
	var owner := TerraneSpatialController.new()
	owner.ready_key = &"spatial-menu-test"
	return owner


func _run() -> void:
	driver = TerraneBehavior2D.new()
	driver.behavior = &"spatial-menu-test"
	driver.activated.connect(func(result: String) -> void: reply = result)
	root.add_child(driver)

	var owner := _new_owner()
	var overlay := Node.new()
	overlay.name = "Overlay"
	owner.add_child(overlay)
	var layer := CanvasLayer.new()
	layer.name = "Menu"
	overlay.add_child(layer)
	var peer := CanvasLayer.new()
	overlay.add_child(peer)
	# Node3D also has set_visible. A missing class check would change it.
	var wrong := Node3D.new()
	wrong.name = "NotALayer"
	overlay.add_child(wrong)
	root.add_child(owner)

	if not _probe("hide", "ok") or not _expect(not layer.visible and peer.visible, "hide changed the wrong layer"):
		return
	if not _probe("show", "ok") or not _expect(layer.visible, "show did not restore the layer"):
		return
	if not _probe("wrong-class", "not a CanvasLayer") or not _expect(wrong.visible, "wrong-class call changed the Node3D"):
		return
	if not _probe("missing-path", "descendant 'Overlay/Missing' is missing"):
		return

	root.remove_child(owner)
	var accepted_detached := _probe("hide", "ok") and _expect(not layer.visible, "hide did not change the detached layer")
	var rejected_detached := _probe("quit", "is not in the scene tree")
	root.add_child(owner)
	if not accepted_detached or not rejected_detached:
		return

	layer.queue_free()
	var rejected_queued := _probe("show", "descendant 'Overlay/Menu' is missing or queued for deletion")
	owner.free()
	if not rejected_queued:
		return
	if not _probe("hide", "stale or queued for deletion") or not _probe("quit", "stale or queued for deletion"):
		return

	# Let a frame finish before the valid request: a rejected call must not quit.
	await process_frame
	await process_frame
	root.add_child(_new_owner())
	if _probe("quit", "ok"):
		# Only the public Terrane API requests a successful process exit.
		print("Spatial menu: runtime contracts passed.")
