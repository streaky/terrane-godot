extends SceneTree

const LARGE := 1.0e20
const TINY := 1.0e-20
const NEGATIVE_TINY := -1.2345e-17


func _initialize() -> void:
	var scene := load("res://roundtrip.tscn") as PackedScene
	if scene == null:
		_fail("Could not load generated scene")
		return

	var fixture := scene.instantiate()
	var polygon := fixture.get_node_or_null("Polygon") as Polygon2D
	if polygon == null:
		fixture.free()
		_fail("Could not instantiate generated polygon")
		return

	var root_position := (fixture as Node2D).position
	var position := polygon.position
	var color := polygon.color
	var vertices := polygon.polygon
	fixture.free()
	if not _matches_tiny(root_position.x, root_position.y):
		_fail("Unexpected tiny position: %s" % root_position)
		return
	if not position.is_equal_approx(Vector2(LARGE, -LARGE)):
		_fail("Unexpected position: %s" % position)
		return
	if not Vector2(color.r, color.g).is_equal_approx(Vector2(LARGE, -LARGE)) or not _matches_tiny(color.b, color.a):
		_fail("Unexpected color: %s" % color)
		return

	var expected := PackedVector2Array([Vector2(LARGE, 0.0), Vector2(0.0, -LARGE)])
	if vertices.size() != expected.size() + 1:
		_fail("Unexpected vertex count: %d" % vertices.size())
		return
	for i in range(expected.size()):
		if not vertices[i].is_equal_approx(expected[i]):
			_fail("Unexpected polygon vertex %d: %s" % [i, vertices[i]])
			return
	if not _matches_tiny(vertices[2].x, vertices[2].y):
		_fail("Unexpected tiny polygon vertex: %s" % vertices[2])
		return

	print("Scene floats round-tripped.")
	quit()


func _matches_tiny(positive: float, negative: float) -> bool:
	# Relative comparison: Godot's usual absolute tolerance would accept zero.
	return is_equal_approx(positive / TINY, 1.0) and is_equal_approx(negative / NEGATIVE_TINY, 1.0)


func _fail(message: String) -> void:
	push_error(message)
	quit(1)
