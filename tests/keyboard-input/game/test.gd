extends SceneTree

class Observer extends Node:
	var unhandled := 0

	func _unhandled_key_input(_event: InputEvent) -> void:
		unhandled += 1

var driver: TerraneBehavior2D
var reply := ""

func _initialize() -> void:
	_run.call_deferred()

func _trace(mode: String, expected: String) -> bool:
	reply = "no response"
	driver.value = mode
	driver.activate()
	return _expect(reply == expected, "%s: expected trace %s, got %s" % [mode, expected, reply])

func _expect(condition: bool, detail: String) -> bool:
	if not condition:
		push_error("Keyboard input: " + detail)
		quit(1)
	return condition

func _key(view: SubViewport, logical: Key, physical: Key, pressed: bool, echo: bool = false) -> void:
	var event := InputEventKey.new()
	event.keycode = logical
	event.physical_keycode = physical
	event.pressed = pressed
	event.echo = echo
	view.push_input(event)

func _move_key(view: SubViewport, physical: bool, pressed: bool, echo: bool = false) -> void:
	if physical:
		_key(view, KEY_Z, KEY_W, pressed, echo)
	else:
		_key(view, KEY_W, KEY_Z, pressed, echo)

func _exercise(owner: Node, physical: bool) -> bool:
	var mode := "physical" if physical else "logical"
	var view := SubViewport.new()
	root.add_child(view)
	var observer := Observer.new()
	view.add_child(observer)
	view.add_child(owner)

	_move_key(view, physical, true)
	_move_key(view, physical, true, true)
	_move_key(view, physical, false)
	if not _trace(mode, "press;repeat;release;") or not _expect(observer.unhandled == 1, mode + ": bound press/release must consume input; repeat must pass through"):
		return false

	# Swap the codes so the selected key is now unbound, then test a consuming fallback.
	if physical:
		_key(view, KEY_W, KEY_Z, true)
		_key(view, KEY_W, KEY_A, true)
	else:
		_key(view, KEY_Z, KEY_W, true)
		_key(view, KEY_A, KEY_W, true)
	if not _trace(mode, "raw-z;raw-a;") or not _expect(observer.unhandled == 2, mode + ": unbound fallback's return value must control consumption"):
		return false

	_move_key(view, physical, true)
	owner.propagate_notification(MainLoop.NOTIFICATION_APPLICATION_FOCUS_OUT)
	_move_key(view, physical, true, true)
	owner.propagate_notification(MainLoop.NOTIFICATION_APPLICATION_FOCUS_OUT)
	if not _trace(mode, "press;interrupted-held;repeat;interrupted-idle;"):
		return false

	owner.free()
	_move_key(view, physical, true)
	return _trace(mode, "") and _expect(observer.unhandled == 4, mode + ": a freed owner's binding must no longer consume input")

func _run() -> void:
	driver = TerraneBehavior2D.new()
	driver.behavior = &"keyboard-test"
	driver.activated.connect(func(result: String) -> void: reply = result)
	root.add_child(driver)

	var logical := TerraneUiNode2D.new()
	logical.behavior = &"keyboard-logical"
	if not _exercise(logical, false):
		return
	var physical := TerraneSpatialController.new()
	physical.ready_key = &"keyboard-physical"
	if not _exercise(physical, true):
		return
	print("Keyboard input: runtime contracts passed.")
	quit()
