extends SceneTree

const BLEND := "parameters/Movement/blend_amount"
const REQUEST := "parameters/Action/request"
const BLEND3 := "parameters/ThreeWay/blend_amount"
const SHOT_NONE := AnimationNodeOneShot.ONE_SHOT_REQUEST_NONE
const SHOT_FIRE := AnimationNodeOneShot.ONE_SHOT_REQUEST_FIRE
const SHOT_FADE_OUT := AnimationNodeOneShot.ONE_SHOT_REQUEST_FADE_OUT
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


func _has_parameters(tree: AnimationTree, blend: float, blend3: float, request: int) -> bool:
	return tree.get(BLEND) == blend and tree.get(BLEND3) == blend3 and tree.get(REQUEST) == request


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
	graph.add_node(&"ThreeWay", AnimationNodeBlend3.new())
	# The demo exercises evaluated playback. Keep both trees inactive so
	# pending requests remain observable between calls.
	var tree := AnimationTree.new()
	tree.name = "Tree"
	tree.active = false
	tree.tree_root = graph
	owner.add_child(tree)
	var peer := AnimationTree.new()
	peer.name = "PeerTree"
	peer.active = false
	peer.tree_root = graph
	owner.add_child(peer)
	var wrong := Node3D.new()
	wrong.name = "NotATree"
	owner.add_child(wrong)
	root.add_child(owner)

	tree.set(BLEND3, -0.25)
	if not _probe("blend", "ok") or not _expect(
		_has_parameters(tree, 0.375, -0.25, SHOT_NONE) and _has_parameters(peer, 0.0, 0.0, SHOT_NONE),
		"blend did not change only its target tree",
	):
		return
	if not _probe("fire", "ok") or not _expect(
		_has_parameters(tree, 0.375, -0.25, SHOT_FIRE) and _has_parameters(peer, 0.0, 0.0, SHOT_NONE),
		"fire did not change only its target tree",
	):
		return
	var invalid := {
		"not-finite": "must be finite",
		"outside-range": "[0, 1]",
		"invalid-name": "one graph node name",
		"wrong-parameter": "parameters/Movement/request",
		"missing-parameter": "parameters/Absent/blend_amount",
		"three-way-blend": "must name an AnimationNodeBlend2",
		"wrong-class": "not an AnimationTree",
		"escaping-path": "not a relative descendant path",
		"missing-tree": "descendant 'Absent' is missing",
	}
	for command: String in invalid:
		if not _probe(command, invalid[command]):
			return
		if not _expect(
			_has_parameters(tree, 0.375, -0.25, SHOT_FIRE) and _has_parameters(peer, 0.0, 0.0, SHOT_NONE),
			"rejected command changed a blend or shot request: " + command,
		):
			return
	tree.set(REQUEST, SHOT_NONE)
	if not _probe("fire-peer", "ok") or not _expect(
		_has_parameters(tree, 0.375, -0.25, SHOT_NONE) and _has_parameters(peer, 0.0, 0.0, SHOT_FIRE),
		"fire on the second tree did not change only its own request",
	):
		return
	if not _probe("fire", "ok") or not _probe("cancel", "ok") or not _expect(
		_has_parameters(tree, 0.375, -0.25, SHOT_FADE_OUT) and _has_parameters(peer, 0.0, 0.0, SHOT_FIRE),
		"cancel did not replace only its target tree's pending shot with fade out",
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
