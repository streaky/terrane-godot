extends SceneTree

const PLAY := "Menu/Play"
const SCALED := Basis(Vector3(2, 0, 0), Vector3(0, 3, 0), Vector3(0, 0, 4))
var driver: Node
var reply := ""


func _initialize() -> void:
	_run.call_deferred()


func _command(command: String) -> String:
	reply = "no response"
	driver.set("value", command)
	driver.call("activate")
	return reply


func _stale(command: String, id: int) -> void:
	var result := _command(command)
	assert(result == "Button %s is stale or queued for deletion" % id, result)


func _reject(scene: PackedScene, path: String, replacement: Node, expected: String) -> void:
	var instance := scene.instantiate()
	var original := instance.get_node(path)
	var parent := original.get_parent()
	var node_name := original.name
	original.free()
	if replacement != null:
		replacement.name = node_name
		parent.add_child(replacement)
	root.add_child(instance)
	var result := _command("bind-active")
	assert(result == expected, result)
	instance.free()


func _run() -> void:
	driver = ClassDB.instantiate("TerraneBehavior2D") as Node
	driver.set("behavior", &"views-test")
	driver.connect("activated", func (result: String) -> void: reply = result)
	root.add_child(driver)

	var generated := load("res://generated.tscn") as PackedScene
	var authored := load("res://authored.tscn") as PackedScene
	var first := generated.instantiate()
	var second := generated.instantiate()
	var first_play := first.get_node(PLAY) as Button
	var second_play := second.get_node(PLAY) as Button
	var first_pivot := first.get_node("Pivot") as Node3D
	var second_pivot := second.get_node("Pivot") as Node3D
	first_pivot.transform = Transform3D(SCALED, Vector3(1, 2, 3))
	second_pivot.position = Vector3(-2, 5, 0)
	root.add_child(first)
	assert(_command("bind-first") == "ok", reply)
	root.add_child(second)
	assert(_command("bind-active") == "ok", reply)
	assert(first_pivot.transform == Transform3D(SCALED, Vector3(11, 2, 3)))
	assert(second_pivot.position == Vector3(8, 5, 0))

	assert(_command("focus-active") == "ok", reply)
	assert(second_play.has_focus() and not first_play.has_focus())
	assert(_command("hide-active") == "ok", reply)
	assert(first_play.visible and not second_play.visible)
	assert(_command("show-active") == "ok", reply)
	first_play.pressed.emit()
	assert(first_pivot.position == Vector3(11, 3, 3))
	assert(second_pivot.position == Vector3(8, 5, 0))
	second_play.pressed.emit()
	assert(first_pivot.position == Vector3(11, 3, 3))
	assert(second_pivot.position == Vector3(8, 6, 0))

	var first_play_id := first_play.get_instance_id()
	first_play.queue_free()
	assert(_command("rebind-first") == "scene view path 'Menu/Play' is stale or queued for deletion (expected Button)", reply)
	assert(is_instance_valid(first_play) and first_play.is_queued_for_deletion())
	for command in ["stale-focus", "stale-hide", "stale-connect"]:
		_stale(command, first_play_id)
	assert(first_play.visible)
	var menu := first_play.get_parent()
	menu.remove_child(first_play)
	var replacement := Button.new()
	replacement.name = "Play"
	menu.add_child(replacement)
	await process_frame
	await process_frame
	assert(not is_instance_valid(first_play) and first.get_node(PLAY) == replacement)
	assert(_command("focus-active") == "ok", reply)
	for command in ["stale-focus", "stale-hide", "stale-connect"]:
		_stale(command, first_play_id)
	assert(replacement.visible and not replacement.has_focus())
	second_play.pressed.emit()
	assert(second_play.has_focus() and second_pivot.position == Vector3(8, 7, 0))
	assert(_command("rebind-first") == "ok", reply)
	assert(_command("focus-active") == "ok", reply)
	assert(replacement.has_focus())
	replacement.pressed.emit()
	assert(first_pivot.transform == Transform3D(SCALED, Vector3(21, 4, 3)))

	var stale_pivot := "Node3D %s is stale or queued for deletion" % first_pivot.get_instance_id()
	first_pivot.queue_free()
	assert(first.is_inside_tree() and not first.is_queued_for_deletion())
	assert(_command("stale-pose") == stale_pivot, reply)
	assert(_command("rebind-first") == "scene view path 'Pivot' is stale or queued for deletion (expected Node3D)", reply)

	# Discard that entire instance too, then load another copy of the same scene.
	var first_id := first.get_instance_id()
	first.queue_free()
	var stale_first := "scene view root %s is stale or queued for deletion" % first_id
	assert(_command("rebind-first") == stale_first, reply)
	await process_frame
	await process_frame
	assert(not is_instance_valid(first))
	var fresh := generated.instantiate()
	var fresh_play := fresh.get_node(PLAY) as Button
	var fresh_pivot := fresh.get_node("Pivot") as Node3D
	assert(fresh.get_instance_id() != first_id and fresh_play.get_instance_id() != first_play_id)
	root.add_child(fresh)
	assert(_command("bind-active") == "ok", reply)
	assert(_command("focus-active") == "ok", reply)
	_stale("stale-focus", first_play_id)
	assert(_command("stale-pose") == stale_pivot, reply)
	assert(fresh_play.has_focus() and fresh_pivot.position == Vector3(10, 0, 0))
	fresh_play.pressed.emit()
	assert(fresh_pivot.position == Vector3(10, 1, 0))
	assert(second_pivot.position == Vector3(8, 7, 0))
	second_play.pressed.emit()
	assert(second_pivot.position == Vector3(8, 8, 0))
	assert(fresh_pivot.position == Vector3(10, 1, 0))

	# An independently authored scene uses the same binder, including subclasses.
	var editor_scene := authored.instantiate()
	var editor_play := editor_scene.get_node(PLAY) as CheckButton
	var editor_pivot := editor_scene.get_node("Pivot") as Marker3D
	root.add_child(editor_scene)
	assert(_command("bind-active") == "ok", reply)
	assert(_command("focus-active") == "ok", reply)
	assert(editor_play.has_focus())
	editor_play.pressed.emit()
	assert(editor_pivot.position == Vector3(14, 1, 2))
	editor_scene.queue_free()
	var root_id := editor_scene.get_instance_id()
	var stale_root := "scene view root %s is stale or queued for deletion" % root_id
	assert(_command("bind-active") == stale_root, reply)
	await process_frame
	await process_frame
	assert(not is_instance_valid(editor_scene))
	assert(_command("bind-active") == stale_root, reply)

	_reject(authored, PLAY, TextureButton.new(), "scene view path 'Menu/Play' expected Button, found TextureButton")
	_reject(authored, PLAY, null, "scene view path 'Menu/Play' is missing (expected Button)")
	_reject(authored, "Pivot", Node2D.new(), "scene view path 'Pivot' expected Node3D, found Node2D")
	_reject(authored, "Pivot", null, "scene view path 'Pivot' is missing (expected Node3D)")
	print("Scene views: runtime contracts passed.")
	quit()
