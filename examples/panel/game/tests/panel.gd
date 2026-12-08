extends SceneTree

const CHANNELS := "Margin/Stack/Channels/"


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var capture_path := ""
	if not args.is_empty():
		if args.size() != 2 or args[0] != "--capture" or args[1].is_empty():
			_fail("Usage: -- --capture PATH")
			return
		if DisplayServer.get_name() == "headless":
			_fail("--capture requires a rendered Godot run")
			return
		capture_path = args[1]
	var scene := load("res://panel.tscn") as PackedScene
	if scene == null:
		_fail("Could not load panel.tscn")
		return
	var panel := scene.instantiate()
	var passed := _verify(panel)
	if passed and not capture_path.is_empty():
		await RenderingServer.frame_post_draw
		var image := root.get_texture().get_image()
		if image == null or image.save_png(capture_path) != OK:
			passed = _fail("Could not save the rendered panel to " + capture_path)
	panel.free()
	if passed:
		print("Panel: both authored button paths produced independent results.")
		quit()


func _verify(panel: Node) -> bool:
	var left := panel.get_node_or_null("Left") as Node2D
	var right := panel.get_node_or_null("Right") as Node2D
	var left_button := panel.get_node_or_null(CHANNELS + "LeftChannel/Content/Trigger") as Button
	var right_button := panel.get_node_or_null(CHANNELS + "RightChannel/Content/Trigger") as Button
	var left_result := panel.get_node_or_null(CHANNELS + "LeftChannel/Content/Result") as Label
	var right_result := panel.get_node_or_null(CHANNELS + "RightChannel/Content/Result") as Label
	if not _has_wiring(left, left_button, left_result):
		return _fail("Expected the authored Left button → behavior → label connections")
	if not _has_wiring(right, right_button, right_result):
		return _fail("Expected the authored Right button → behavior → label connections")

	root.add_child(panel)
	if not _expect_texts(left_result, right_result, "Standby", "Standby"):
		return false
	left_button.pressed.emit()
	if not _expect_texts(left_result, right_result, "Armed: Aurora", "Standby"):
		return false
	right_button.pressed.emit()
	return _expect_texts(left_result, right_result, "Armed: Aurora", "Armed: Beacon")


func _has_wiring(behavior: Node2D, button: Button, result: Label) -> bool:
	return (
		behavior != null and behavior.is_class("TerraneBehavior2D")
		and button != null and result != null
		and button.pressed.is_connected(Callable(behavior, "activate"))
		and behavior.is_connected("activated", result.set_text)
	)


func _expect_texts(left: Label, right: Label, left_text: String, right_text: String) -> bool:
	if left.text == left_text and right.text == right_text:
		return true
	return _fail("Expected panel text [%s, %s], got [%s, %s]" % [left_text, right_text, left.text, right.text])


func _fail(message: String) -> bool:
	push_error(message)
	quit(1)
	return false
