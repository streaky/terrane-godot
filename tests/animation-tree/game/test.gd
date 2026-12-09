extends SceneTree

const BLEND := "parameters/Movement/blend_amount"
const REQUEST := "parameters/Action/request"
var driver: TerraneBehavior2D
var reply := ""


func _initialize() -> void:
	_run.call_deferred()


func _expect(condition: bool, detail: String) -> bool:
	if not condition:
		push_error("Animation tree: " + detail)
		quit(1)
	return condition


func _probe(command: String, expected: String) -> bool:
	reply = "no response"
	driver.value = command
	driver.activate()
	return _expect(expected in reply, "%s: expected %s, got %s" % [command, expected, reply])


func _run() -> void:
	driver = TerraneBehavior2D.new()
	driver.behavior = &"animation-tree-test"
	driver.activated.connect(func(result: String) -> void: reply = result)
	root.add_child(driver)

	var owner := TerraneSpatialController.new()
	owner.ready_key = &"animation-tree-test"
	var graph := AnimationNodeBlendTree.new()
	graph.add_node(&"Movement", AnimationNodeBlend2.new())
	graph.add_node(&"Action", AnimationNodeOneShot.new())
	# The demo exercises evaluated playback. Keep this tree inactive to check
	# failed calls do not mutate parameters, even with a pending shot request.
	var tree := AnimationTree.new()
	tree.name = "Tree"
	tree.active = false
	tree.tree_root = graph
	owner.add_child(tree)
	var wrong := Node3D.new()
	wrong.name = "NotATree"
	owner.add_child(wrong)
	root.add_child(owner)

	if not _probe("prime", "ok"):
		return
	var invalid := {
		"not-finite": "must be finite",
		"outside-range": "[0, 1]",
		"invalid-name": "one graph node name",
		"wrong-parameter": "parameters/Movement/request",
		"missing-parameter": "parameters/Absent/blend_amount",
		"wrong-class": "not an AnimationTree",
		"escaping-path": "not a relative descendant path",
		"missing-tree": "descendant 'Absent' is missing",
	}
	for command: String in invalid:
		if not _probe(command, invalid[command]):
			return
		if not _expect(
			tree.get(BLEND) == 0.375 and tree.get(REQUEST) == AnimationNodeOneShot.ONE_SHOT_REQUEST_FIRE,
			"rejected command changed the blend or pending shot: " + command,
		):
			return
	if not _probe("cancel", "ok") or not _expect(
		tree.get(REQUEST) == AnimationNodeOneShot.ONE_SHOT_REQUEST_FADE_OUT and tree.get(BLEND) == 0.375,
		"cancel did not replace the pending shot with fade out while preserving movement",
	):
		return

	root.remove_child(owner)
	if not _probe("cancel", "is detached"):
		return
	root.add_child(owner)
	tree.queue_free()
	if not _probe("cancel", "is missing or queued for deletion"):
		return
	owner.free()
	if not _probe("cancel", "stale or queued for deletion"):
		return
	print("Animation tree: runtime contracts passed.")
	quit()
