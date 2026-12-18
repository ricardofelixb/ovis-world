extends SceneTree

const Desktop = preload("res://core/interaction/desktop.gd")
const Loader = preload("res://core/world_loader.gd")
const Card = preload("res://core/settings/graphics_card.gd")
const SessionState = preload("res://core/session.gd")
var controls: Desktop
var pad := false


func _initialize() -> void:
	_run.call_deferred()


func _press(key: Key, button: JoyButton) -> void:
	var k := InputEventKey.new()
	var b := InputEventJoypadButton.new()
	k.keycode = key
	b.button_index = button
	for down: bool in [true, false]:
		k.pressed = down
		b.pressed = down
		var event: InputEvent = b if pad else k
		root.push_input(event)


func _click(pos: Vector2, button: MouseButton) -> void:
	var mouse := InputEventMouseButton.new()
	mouse.position = pos
	mouse.button_index = button
	for down: bool in [true, false]:
		mouse.pressed = down
		root.push_input(mouse)


func _finish() -> void:
	for tick in 1100:
		controls.advance(1.0 / 60)
		if not controls.walk.moving:
			return
	assert(false, "route did not finish")


func _run() -> void:
	var session := root.get_node("Session") as SessionState
	var loader := Loader.new()
	root.add_child(loader)
	var card := Card.new()
	card.hide()
	root.add_child(card)
	var real := ResourceLoader.exists("res://worlds/meridian/meridian.tscn")
	loader.switch_to(&"meridian" if real else &"testbench")
	var room := loader.world
	var board: Node
	if real:
		var binder: Node = loader.get("binder")
		board = binder.get("board")
		session.mirror.apply({"type":"world.snapshot", "rev":1, "machines":{}, "agents":{
			"a":{"key":"a", "name":"A", "attention":"blocked", "needsYou":true},
			"b":{"key":"b", "name":"B", "attention":"working"}}})
	else:
		loader.user.position = Vector3(0, 0, 5.1)
		var desk := Node3D.new()
		desk.name = "HeroDesk"
		room.add_child(desk)
		desk.position = Vector3(5.2, 0, -3.65)
		var seat := Camera3D.new()
		seat.name = "focus_camera"
		seat.position = Vector3(0, 1.2, 0.65)
		desk.add_child(seat)
	controls = Desktop.new()
	room.add_child(controls)
	controls.setup(room, loader.user, card, board)
	controls.set_physics_process(false)
	for frame in 6:
		await physics_frame
		await process_frame
	for tick in 240:
		controls.advance(1.0 / 60)
	var eye := controls.walk.eye
	assert(eye == root.get_camera_3d() and eye.global_position.is_equal_approx(Vector3(0, 1.65, 5.1)))
	assert(eye.fov == 63)
	for use_pad: bool in [false, true]:
		pad = use_pad
		_press(KEY_TAB, JOY_BUTTON_RIGHT_SHOULDER)
		_press(KEY_ENTER, JOY_BUTTON_A)
		_finish()
		assert(controls.walk.seated and controls.pointer.active != null)
		_press(KEY_ESCAPE, JOY_BUTTON_B)
		assert(not controls.walk.seated and not card.visible)
		_press(KEY_TAB, JOY_BUTTON_RIGHT_SHOULDER)
		_press(KEY_ENTER, JOY_BUTTON_A)
		_finish()
		assert(loader.user.position.z < -1 and absf(loader.user.position.x) < 0.1)
		_press(KEY_DOWN, JOY_BUTTON_DPAD_DOWN)
		_press(KEY_ENTER, JOY_BUTTON_A)
		if real:
			assert(session.desk_agent_key == "b", "board calls the second agent")
		_press(KEY_TAB, JOY_BUTTON_RIGHT_SHOULDER)
		_press(KEY_ENTER, JOY_BUTTON_A)
		_finish()
		assert(card.visible and loader.user.position.z > 4)
		_press(KEY_ESCAPE, JOY_BUTTON_B)
		assert(not card.visible)
		print("gamepad" if pad else "keyboard", " desk → leave → board → call → lift → settings → leave; Meridian=", real)
	_click(Vector2.ZERO, MOUSE_BUTTON_RIGHT)
	assert(card.visible)
	_click(Vector2.ZERO, MOUSE_BUTTON_RIGHT)
	assert(not card.visible, "release must not reopen the card")
	eye.look_at(Vector3(5.2, 1.2, -3.65))
	_click(eye.unproject_position(Vector3(5.2, 1.2, -3.65)), MOUSE_BUTTON_LEFT)
	_finish()
	assert(controls.walk.seated)
	_click(Vector2.ZERO, MOUSE_BUTTON_RIGHT)
	assert(not controls.walk.seated and not card.visible)
	print("mouse settings → leave → click desk → stand")
	# Let Dummy consume the pending audio from the accelerated walk.
	await create_timer(0.3).timeout
	quit()
