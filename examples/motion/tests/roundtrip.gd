extends SceneTree

const LARGE := 1.0e20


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

	var position := polygon.position
	var color := polygon.color
	var vertices := polygon.polygon
	fixture.free()
	if not position.is_equal_approx(Vector2(LARGE, -LARGE)):
		_fail("Unexpected position: %s" % position)
		return
	if not color.is_equal_approx(Color(LARGE, -LARGE, 0.25, 0.75)):
		_fail("Unexpected color: %s" % color)
		return

	var expected := PackedVector2Array([Vector2(LARGE, 0.0), Vector2(0.0, -LARGE), Vector2(-0.5, 0.25)])
	if vertices.size() != expected.size():
		_fail("Unexpected vertex count: %d" % vertices.size())
		return
	for i in range(expected.size()):
		if not vertices[i].is_equal_approx(expected[i]):
			_fail("Unexpected polygon vertex %d: %s" % [i, vertices[i]])
			return

	print("Scene floats round-tripped.")
	quit()


func _fail(message: String) -> void:
	push_error(message)
	quit(1)
