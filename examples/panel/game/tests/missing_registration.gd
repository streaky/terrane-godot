extends SceneTree

var _emitted := false


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var scene := load("res://tests/missing_registration.tscn") as PackedScene
	if scene == null:
		_fail("Could not load the missing-registration fixture")
		return
	var node := scene.instantiate()
	if not node.is_class("TerraneBehavior2D") or not node.has_method("activate") or not node.has_signal("activated"):
		node.free()
		_fail("Missing-registration fixture did not instantiate the expected behavior")
		return
	node.connect("activated", func(_result: String) -> void: _emitted = true)
	root.add_child(node)
	node.call("activate")
	node.free()
	if _emitted:
		_fail("An unregistered behavior emitted an activated result")
		return
	print("Panel: unregistered behavior produced no result.")
	quit()


func _fail(message: String) -> void:
	push_error(message)
	quit(1)
