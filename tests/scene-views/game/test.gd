extends SceneTree

const PLAY := "Menu/Play"
const PIVOT := "Pivot{{x}}\\y"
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


func _expect(condition: bool, detail: String) -> bool:
	if not condition:
		push_error("Scene views: " + detail)
		quit(1)
	return condition


func _expect_command(command: String, expected := "ok") -> bool:
	var result := _command(command)
	return _expect(result == expected, "%s: expected %s, got %s" % [command, expected, result])


func _check_moved_button(scene: Node, button: Button) -> bool:
	var original_parent := button.get_parent()
	var focus_error := "could not focus Button %s: " % button.get_instance_id()
	original_parent.remove_child(button)
	if not _expect_command("focus-active", focus_error + "not inside the scene tree"):
		button.free()
		return false

	var new_parent := Control.new()
	scene.add_child(new_parent)
	new_parent.add_child(button)
	var decoy := Button.new()
	decoy.name = button.name
	original_parent.add_child(decoy)

	if not _expect_command("focus-active"):
		return false
	if not _expect(button.has_focus() and not decoy.has_focus(), "focus followed the old path instead of the moved button"):
		return false
	if not _expect_command("hide-active"):
		return false
	if not _expect(not button.visible and decoy.visible, "hide did not affect only the moved button"):
		return false
	if not _expect_command("show-active"):
		return false
	if not _expect(button.visible, "show did not restore the moved button"):
		return false

	new_parent.visible = false
	if not _expect_command("focus-active", focus_error + "not visible in the scene tree"):
		return false
	new_parent.visible = true
	var focus_mode := button.focus_mode
	button.focus_mode = Control.FOCUS_NONE
	if not _expect_command("focus-active", focus_error + "focus mode is None"):
		return false
	button.focus_mode = focus_mode

	# An eligible button can still lose focus during the synchronous notification.
	button.focus_entered.connect(button.release_focus, CONNECT_ONE_SHOT)
	if not _expect_command("focus-active", focus_error + "focus was not taken"):
		return false
	return _expect_command("focus-active") and _expect(button.has_focus(), "the moved button did not regain focus")


func _reject(scene: PackedScene, path: String, replacement: Node, expected: String) -> bool:
	var instance := scene.instantiate()
	var original := instance.get_node(path)
	var parent := original.get_parent()
	var node_name := original.name
	original.free()
	if replacement != null:
		replacement.name = node_name
		parent.add_child(replacement)
	root.add_child(instance)
	var passed := _expect_command("bind-active", expected)
	instance.free()
	return passed


func _check_node_2d_lookup(scene: PackedScene) -> bool:
	var instance := scene.instantiate()
	var marker := Marker2D.new()
	marker.name = "Marker"
	root.add_child(instance)
	if not _expect_command("lookup-marker", "none"):
		return false
	instance.get_node("Menu").add_child(marker)
	if not _expect_command("lookup-marker") or not _expect(marker.position == Vector2(8, 12), "lookup did not move the Node2D subclass"):
		return false
	if not _expect_command("lookup-wrong-class", "scene-error") or not _expect_command("lookup-invalid-path", "scene-error"):
		return false
	marker.queue_free()
	if not _expect_command("lookup-marker", "none"):
		return false
	instance.queue_free()
	return _expect_command("lookup-marker", "scene-error")


func _run() -> void:
	driver = ClassDB.instantiate("TerraneBehavior2D") as Node
	if not _expect(driver != null, "TerraneBehavior2D is unavailable"):
		return
	driver.set("behavior", &"views-test")
	driver.connect("activated", func (result: String) -> void: reply = result)
	root.add_child(driver)

	var generated := load("res://generated.tscn") as PackedScene
	var authored := load("res://authored.tscn") as PackedScene
	if not _expect(generated != null and authored != null, "could not load the generated and authored scenes"):
		return
	var first := generated.instantiate()
	var second := generated.instantiate()
	var first_play := first.get_node_or_null(PLAY) as Button
	var second_play := second.get_node_or_null(PLAY) as Button
	var first_pivot := first.get_node_or_null(PIVOT) as Node3D
	var second_pivot := second.get_node_or_null(PIVOT) as Node3D
	if not _expect(first_play != null and second_play != null and first_pivot != null and second_pivot != null,
			"the generated scenes must contain a Button at %s and a Node3D at %s" % [PLAY, PIVOT]):
		first.free()
		second.free()
		return
	first_pivot.transform = Transform3D(SCALED, Vector3(1, 2, 3))
	second_pivot.position = Vector3(-2, 5, 0)
	root.add_child(first)
	if not _expect_command("bind-first"):
		second.free()
		return
	root.add_child(second)
	if not _expect_command("bind-active"):
		return
	if not _expect(first_pivot.transform == Transform3D(SCALED, Vector3(11, 2, 3)), "binding the first scene did not translate its pivot without changing its basis"):
		return
	if not _expect(second_pivot.position == Vector3(8, 5, 0), "binding the second scene did not translate its pivot"):
		return

	if not _expect_command("focus-active"):
		return
	if not _expect(second_play.has_focus() and not first_play.has_focus(), "focus did not select the active scene's button"):
		return
	if not _check_moved_button(second, second_play):
		return
	first_play.pressed.emit()
	if not _expect(first_pivot.position == Vector3(11, 3, 3) and second_pivot.position == Vector3(8, 5, 0),
			"pressing the first button did not move only its own pivot"):
		return
	second_play.pressed.emit()
	if not _expect(first_pivot.position == Vector3(11, 3, 3) and second_pivot.position == Vector3(8, 6, 0),
			"pressing the moved button did not move only its own pivot"):
		return

	var first_play_id := first_play.get_instance_id()
	first_play.queue_free()
	if not _expect_command("rebind-first", "scene view path '%s' is stale or queued for deletion (expected Button)" % PLAY):
		return
	if not _expect(is_instance_valid(first_play) and first_play.is_queued_for_deletion(), "the first button should still be queued for deletion"):
		return
	var stale_button := "Button %s is stale or queued for deletion" % first_play_id
	for command in ["stale-focus", "stale-hide", "stale-connect"]:
		if not _expect_command(command, stale_button):
			return
	if not _expect(first_play.visible, "the stale hide unexpectedly modified the queued button"):
		return
	var menu := first_play.get_parent()
	menu.remove_child(first_play)
	var replacement := Button.new()
	replacement.name = "Play"
	menu.add_child(replacement)
	await process_frame
	await process_frame
	if not _expect(not is_instance_valid(first_play) and first.get_node_or_null(PLAY) == replacement,
			"the queued button should be freed and its old path occupied by the replacement"):
		return
	if not _expect_command("focus-active"):
		return
	for command in ["stale-focus", "stale-hide", "stale-connect"]:
		if not _expect_command(command, stale_button):
			return
	if not _expect(replacement.visible and not replacement.has_focus(), "stale commands operated on the replacement button"):
		return
	second_play.pressed.emit()
	if not _expect(second_play.has_focus() and second_pivot.position == Vector3(8, 7, 0),
			"the moved button stopped working after the first button was freed"):
		return
	if not _expect_command("rebind-first") or not _expect_command("focus-active"):
		return
	if not _expect(replacement.has_focus(), "rebinding the first scene did not pick up the replacement button"):
		return
	replacement.pressed.emit()
	if not _expect(first_pivot.transform == Transform3D(SCALED, Vector3(21, 4, 3)), "rebinding and pressing the replacement did not move the first pivot again"):
		return

	var stale_pivot := "Node3D %s is stale or queued for deletion" % first_pivot.get_instance_id()
	first_pivot.queue_free()
	if not _expect(first.is_inside_tree() and not first.is_queued_for_deletion(), "queuing the pivot should leave its root live"):
		return
	if not _expect_command("stale-pose", stale_pivot):
		return
	if not _expect_command("rebind-first", "scene view path '%s' is stale or queued for deletion (expected Node3D)" % PIVOT):
		return

	# Discard that entire instance too, then load another copy of the same scene.
	var first_id := first.get_instance_id()
	first.queue_free()
	var stale_first := "scene view root %s is stale or queued for deletion" % first_id
	if not _expect_command("rebind-first", stale_first):
		return
	await process_frame
	await process_frame
	if not _expect(not is_instance_valid(first), "the first root was not freed"):
		return
	var fresh := generated.instantiate()
	var fresh_play := fresh.get_node_or_null(PLAY) as Button
	var fresh_pivot := fresh.get_node_or_null(PIVOT) as Node3D
	if not _expect(fresh_play != null and fresh_pivot != null, "the fresh generated scene is missing view members"):
		fresh.free()
		return
	if not _expect(fresh.get_instance_id() != first_id and fresh_play.get_instance_id() != first_play_id,
			"the fresh scene reused the first scene's identities"):
		fresh.free()
		return
	root.add_child(fresh)
	if not _expect_command("bind-active") or not _expect_command("focus-active"):
		return
	if not _expect_command("stale-focus", stale_button) or not _expect_command("stale-pose", stale_pivot):
		return
	if not _expect(fresh_play.has_focus() and fresh_pivot.position == Vector3(10, 0, 0), "the fresh view did not bind and focus its own members"):
		return
	fresh_play.pressed.emit()
	if not _expect(fresh_pivot.position == Vector3(10, 1, 0) and second_pivot.position == Vector3(8, 7, 0),
			"pressing the fresh button did not move only its own pivot"):
		return
	second_play.pressed.emit()
	if not _expect(second_pivot.position == Vector3(8, 8, 0) and fresh_pivot.position == Vector3(10, 1, 0),
			"pressing the moved button affected the fresh view or failed to move its own pivot"):
		return

	# An independently authored scene uses the same binder, including subclasses.
	var editor_scene := authored.instantiate()
	var editor_play := editor_scene.get_node_or_null(PLAY) as CheckButton
	var editor_pivot := editor_scene.get_node_or_null(PIVOT) as Marker3D
	if not _expect(editor_play != null and editor_pivot != null,
			"the authored scene must contain a CheckButton at %s and a Marker3D at %s" % [PLAY, PIVOT]):
		editor_scene.free()
		return
	root.add_child(editor_scene)
	if not _expect_command("bind-active") or not _expect_command("focus-active"):
		return
	if not _expect(editor_play.has_focus(), "the authored button subclass did not take focus"):
		return
	editor_play.pressed.emit()
	if not _expect(editor_pivot.position == Vector3(14, 1, 2), "binding and pressing the authored button did not move the escaped-path pivot"):
		return
	editor_scene.queue_free()
	var root_id := editor_scene.get_instance_id()
	var stale_root := "scene view root %s is stale or queued for deletion" % root_id
	if not _expect_command("bind-active", stale_root):
		return
	await process_frame
	await process_frame
	if not _expect(not is_instance_valid(editor_scene), "the authored root was not freed"):
		return
	if not _expect_command("bind-active", stale_root):
		return

	if not _reject(authored, PLAY, TextureButton.new(), "scene view path '%s' expected Button, found TextureButton" % PLAY):
		return
	if not _reject(authored, PLAY, null, "scene view path '%s' is missing (expected Button)" % PLAY):
		return
	if not _reject(authored, PIVOT, Node2D.new(), "scene view path '%s' expected Node3D, found Node2D" % PIVOT):
		return
	if not _reject(authored, PIVOT, null, "scene view path '%s' is missing (expected Node3D)" % PIVOT):
		return
	if not _check_node_2d_lookup(authored):
		return
	print("Scene views: runtime contracts passed.")
	quit()
