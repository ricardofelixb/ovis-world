extends SceneTree

const Desktop = preload("res://core/interaction/desktop.gd")
const Loader = preload("res://core/world_loader.gd")
const Card = preload("res://core/settings/graphics_card.gd")
const Atmosphere = preload("res://worlds/meridian/atmosphere.gd")
const SessionState = preload("res://core/session.gd")
var controls: Desktop
var pad := false


func _initialize() -> void:
	_run.call_deferred()


func _stand() -> void:
	_press(KEY_Q, JOY_BUTTON_B, true)


func _press(key: Key, button: JoyButton, ctrl_shift := false) -> void:
	var k := InputEventKey.new()
	k.ctrl_pressed = ctrl_shift
	k.shift_pressed = ctrl_shift
	var b := InputEventJoypadButton.new()
	k.keycode = key
	b.button_index = button
	for down: bool in [true, false]:
		k.pressed = down
		b.pressed = down
		var event: InputEvent = b if pad else k
		# Sliders check the gamepad's just-pressed state in Input.
		if pad and button in [JOY_BUTTON_DPAD_LEFT, JOY_BUTTON_DPAD_RIGHT]:
			Input.parse_input_event(event.duplicate() as InputEvent)
			Input.flush_buffered_events()
		else:
			root.push_input(event)


func _click(pos: Vector2, button: MouseButton) -> void:
	var mouse := InputEventMouseButton.new()
	mouse.position = pos
	mouse.button_index = button
	for down: bool in [true, false]:
		mouse.pressed = down
		root.push_input(mouse)


func _key(code: Key, down: bool, location := KEY_LOCATION_UNSPECIFIED) -> void:
	var key := InputEventKey.new()
	key.keycode = code
	key.location = location
	key.pressed = down
	Input.parse_input_event(key)
	Input.flush_buffered_events()


func _distance(ticks: int, delta := 1.0 / 60) -> float:
	var start := controls.walk.body.position
	for tick in ticks:
		controls.advance(delta)
	return start.distance_to(controls.walk.body.position)


func _hold(code: Key, axis: JoyAxis, ticks: int, strength := 1.0) -> void:
	for pressed: bool in [true, false]:
		if pad:
			var stick := InputEventJoypadMotion.new()
			stick.axis = axis
			stick.axis_value = -strength if pressed else 0
			Input.parse_input_event(stick)
			Input.flush_buffered_events()
		else:
			_key(code, pressed)
		_distance(ticks)


func _sprint(session: SessionState) -> void:
	var body := controls.walk.body
	var start := body.position
	controls.walk.eye.rotation = Vector3.ZERO
	body.position = Vector3(0, 0, 4)
	assert(session.comfort.remap("forward", KEY_I))
	_key(KEY_SHIFT, true, KEY_LOCATION_LEFT)
	assert(_distance(15) == 0, "Shift alone stays still")
	_key(KEY_I, true)
	_key(KEY_A, true)
	var easing := _distance(66)
	assert(easing > 2.0 and easing < 2.8, "build up to a run")
	body.position = Vector3(0, 0, 4)
	assert(is_equal_approx(_distance(30), 1.65), "remapped diagonal sprint at 3.3 m/s")
	assert(is_equal_approx(body.position.x, body.position.z - 4))
	_key(KEY_SHIFT, false, KEY_LOCATION_LEFT)
	easing = _distance(42)
	assert(easing > 0.945 and easing < 2.31, "ease back to walking")
	assert(is_equal_approx(_distance(15), 0.3375))
	_key(KEY_I, false)
	_key(KEY_A, false)
	_distance(15)
	assert(session.comfort.remap("forward", KEY_W))
	body.position = start


func _interrupt_sprint(card: Card) -> void:
	var start := controls.walk.body.position
	for menu: bool in [false, true]:
		_key(KEY_W, true)
		_distance(15)
		_key(KEY_SHIFT, true, KEY_LOCATION_RIGHT)
		_distance(66)
		controls.walk.body.position = start
		assert(is_equal_approx(_distance(1, 0.1), 0.33), "right Shift sprints too")
		if menu:
			_press(KEY_ESCAPE, JOY_BUTTON_B)
			assert(card.visible)
		else:
			root.propagate_notification(MainLoop.NOTIFICATION_APPLICATION_FOCUS_OUT)
		_key(KEY_SHIFT, false, KEY_LOCATION_RIGHT)
		_key(KEY_W, false)
		if menu:
			_press(KEY_ESCAPE, JOY_BUTTON_B)
			assert(not card.visible)
		else:
			root.propagate_notification(MainLoop.NOTIFICATION_APPLICATION_FOCUS_IN)
		assert(_distance(15) == 0, "no sprint drift on return")
	controls.walk.body.position = start


func _walk_and_look() -> void:
	var start := controls.walk.body.position
	# A stick at 0.59 gives half strength past the 0.18 deadzone.
	_hold(KEY_W, JOY_AXIS_LEFT_Y, 30, 0.59)
	assert(absf(start.distance_to(controls.walk.body.position) - (0.3375 if pad else 0.675)) < 0.001)
	assert(controls.walk.eye.fov == 80)
	var yaw := controls.walk.eye.rotation.y
	_hold(KEY_LEFT, JOY_AXIS_RIGHT_X, 1)
	assert(controls.walk.eye.rotation.y > yaw)


func _finish() -> void:
	for tick in 2400:
		controls.advance(1.0 / 60)
		if not controls.walk.moving and not controls._fade.visible:
			return
	assert(false, "route did not finish")


func _settings(card: Card, room: Node3D, session: SessionState) -> void:
	var flashes: Array[CheckBox] = []
	for button: CheckBox in card.find_children("*", "CheckBox", true, false):
		if button.text == "Reduce flashes":
			flashes.append(button)
	assert(flashes.size() == 1 and not session.comfort.values.has("reduce_flashes"), "graphics owns the only flash switch")
	for picker: OptionButton in card.find_children("*", "OptionButton", true, false):
		if picker.get_item_text(0).begins_with("Weather:"):
			picker.item_selected.emit(session.graphics.WEATHER.find(&"rain"))
	flashes[0].button_pressed = true
	session.comfort.change("captions", false)
	var sky := room.get_node("Atmosphere") as Atmosphere
	sky._process(301)
	assert(sky.weather.rain == 1 and sky.weather.reduce_flashes and sky.weather.flash == 0)
	var restored := preload("res://core/settings/presets.gd").new()
	assert(restored.reduce_flashes and restored.weather == &"rain")


func _terminal(session: SessionState, surface: MeshInstance3D) -> void:
	var key := session.desk_agent_key
	assert(not key.is_empty() and session.focused_agent_key == key)
	session.link.receive({"v":1, "type":"desk.terminal.grid", "agent_key":key,
		"seq":1, "cols":1, "rows":1, "cells":[{"text":"A", "width":1, "flags":0, "fg":null, "bg":null}]})
	var blank := surface.material_override as StandardMaterial3D
	assert(controls.terminal.seated_panel.visible and blank != null and blank.albedo_texture == null,
		"seated 2D panel obscures live 3D monitor text")
	controls.terminal.suspend(true)
	var glass := surface.material_override as StandardMaterial3D
	assert(glass.albedo_texture == session.terminal_view.get_texture())
	controls.terminal.suspend(false)
	assert(surface.material_override == blank, "unsuspending seated panel re-obscures 3D monitor")
	var start := controls.walk.body.position
	_key(KEY_SHIFT, true)
	_hold(KEY_W, JOY_AXIS_LEFT_Y, 10)
	_key(KEY_SHIFT, false)
	_hold(KEY_LEFT, JOY_AXIS_RIGHT_X, 10)
	_press(KEY_ENTER, JOY_BUTTON_A)
	assert(controls.walk.body.position == start and controls.walk.seated, "no walking from polled input")
	assert(session.focused_agent_key == key and not controls.walk.moving)
	root.propagate_notification(MainLoop.NOTIFICATION_APPLICATION_FOCUS_OUT)
	_press(KEY_ESCAPE, JOY_BUTTON_B)
	_press(KEY_ENTER, JOY_BUTTON_A)
	assert(controls.walk.seated and session.focused_agent_key == key and surface.material_override == blank)
	root.propagate_notification(MainLoop.NOTIFICATION_APPLICATION_FOCUS_IN)
	assert(surface.material_override == blank and controls.terminal.seated_panel.visible, "return keeps the seated panel and obscured monitor")
	controls.terminal.suspend(true)
	assert(surface.material_override == glass, "the original live monitor remains when the panel is suspended")
	controls.terminal.suspend(false)


func _run() -> void:
	var session := root.get_node("Session") as SessionState
	var loader := Loader.new()
	root.add_child(loader)
	var card := Card.new()
	card.hide()
	root.add_child(card)
	loader.switch_to(&"meridian")
	var room := loader.world
	var board := loader.binder.board
	var surface := loader.binder.stations[0].desk.get_node("monitor_surface") as MeshInstance3D
	var other := loader.binder.stations[1].desk.get_node("monitor_surface") as MeshInstance3D
	var idle := other.material_override
	session.mirror.apply({"type":"world.snapshot", "rev":1, "machines":{}, "agents":{
		"a":{"key":"a", "label":"Atlas", "attention":"blocked", "needsYou":true},
		"b":{"key":"b", "label":"Beryl", "attention":"working"}}})
	controls = Desktop.new()
	room.add_child(controls)
	controls.setup(room, loader.user, card, loader.binder)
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
		if not pad:
			_key(KEY_SHIFT, true)
			_distance(15)
			assert(is_equal_approx(_distance(30), 0.675), "Shift leaves routes at walking speed")
			_key(KEY_SHIFT, false)
		_finish()
		assert(controls.walk.seated and controls.pointer.active != null)
		_terminal(session, surface)
		assert(other.material_override == idle)
		_stand()
		assert(not controls.walk.seated and not card.visible)
		assert(session.focused_agent_key.is_empty() and session.terminal_view.grid_size == Vector2i.ZERO)
		for tick in 60:
			controls.advance(1.0 / 60)
		_press(KEY_TAB, JOY_BUTTON_RIGHT_SHOULDER)
		assert(controls.pointer.current.key == "b")
		_press(KEY_TAB, JOY_BUTTON_RIGHT_SHOULDER)
		assert(controls.pointer.current.key == "a", "Tab cycles through agents only")
		controls.pointer.select(null)
		controls._aim = null
		loader.user.position = Vector3(0, 0, 2.0)
		eye.look_at(controls._rows.bounds.get_center())
		controls.advance(0.016)
		_press(KEY_ENTER, JOY_BUTTON_A)
		_finish()
		assert(loader.user.position.z < -1 and absf(loader.user.position.x) < 0.1)
		_press(KEY_UP if pad else KEY_DOWN, JOY_BUTTON_DPAD_UP if pad else JOY_BUTTON_DPAD_DOWN)
		_press(KEY_ENTER, JOY_BUTTON_A)
		assert(session.desk_agent_key.is_empty() and controls.pointer.active == controls._rows)
		_press(KEY_ESCAPE, JOY_BUTTON_B)
		loader.user.position = Vector3(0, 0, 2.0)
		eye.look_at(controls._lift_panel.bounds.get_center())
		controls.advance(0.016)
		_press(KEY_ENTER, JOY_BUTTON_A)
		_finish()
		assert(controls.picker.visible and controls.picker._floors[0].rooms.size() == 3)
		_press(KEY_ESCAPE, JOY_BUTTON_B)
		assert(not controls.picker.visible)
		loader.user.position = Vector3(0, 0, 2.0)
		eye.look_at(controls._panel.bounds.get_center())
		controls.advance(0.016)
		_press(KEY_ENTER, JOY_BUTTON_A)
		_finish()
		assert(card.visible and loader.user.position.z > 4)
		await process_frame
		assert(root.gui_get_focus_owner() is OptionButton)
		_press(KEY_DOWN, JOY_BUTTON_DPAD_DOWN)
		assert(root.gui_get_focus_owner().name == &"RenderScaleSlider")
		_press(KEY_DOWN, JOY_BUTTON_DPAD_DOWN)
		assert(root.gui_get_focus_owner() is CheckBox)
		var fps := card.find_child("FPSLimitSlider", true, false) as HSlider
		for step in 12:
			if root.gui_get_focus_owner() == fps:
				break
			_press(KEY_DOWN, JOY_BUTTON_DPAD_DOWN)
		assert(fps and root.gui_get_focus_owner() == fps)
		_press(KEY_LEFT, JOY_BUTTON_DPAD_LEFT)
		assert(Engine.max_fps == int(fps.max_value) - 1)
		_press(KEY_RIGHT, JOY_BUTTON_DPAD_RIGHT)
		assert(Engine.max_fps == 0)
		_press(KEY_ESCAPE, JOY_BUTTON_B)
		assert(not card.visible)
		print("gamepad" if pad else "keyboard", " desk → leave → directory → lift → settings → leave; Meridian=", room.scene_file_path.ends_with("meridian.tscn"))
	assert(session.focused_agent_key.is_empty())
	pad = false
	card.show()
	root.gui_release_focus()
	_press(KEY_ENTER, JOY_BUTTON_A)
	_settings(card, room, session)
	assert(session.focused_agent_key.is_empty(), "settings must not call a board row behind the card")
	card.hide()
	_sprint(session)
	_interrupt_sprint(card)
	for use_pad: bool in [false, true]:
		pad = use_pad
		eye.rotation = Vector3.ZERO
		_walk_and_look()
	pad = false
	_click(Vector2.ZERO, MOUSE_BUTTON_RIGHT)
	assert(not card.visible, "right click does not open settings")
	_click(Vector2.ZERO, MOUSE_BUTTON_MIDDLE)
	assert(card.visible, "middle click opens settings")
	_click(Vector2.ZERO, MOUSE_BUTTON_RIGHT)
	assert(card.visible, "right click does not close settings")
	_press(KEY_ESCAPE, JOY_BUTTON_B)
	assert(not card.visible, "escape closes settings")
	var floor_point := Vector3(0, 0, 0.35)
	_click(eye.unproject_position(floor_point), MOUSE_BUTTON_LEFT)
	_finish()
	assert(loader.user.position.distance_to(floor_point) < 0.01)
	_click(eye.unproject_position(board.global_position), MOUSE_BUTTON_LEFT)
	_finish()
	_click(eye.unproject_position(board.to_global(Vector3(0, 0.05, 0))), MOUSE_BUTTON_LEFT)
	assert(controls.pointer.active == controls._rows and session.focused_agent_key.is_empty(), "row clicks only browse")
	_click(Vector2.ZERO, MOUSE_BUTTON_RIGHT)
	assert(controls.pointer.active == controls._rows, "right click does not leave directory")
	_press(KEY_ESCAPE, JOY_BUTTON_B)
	var mouse := InputEventMouseButton.new()
	mouse.button_index = MOUSE_BUTTON_RIGHT
	mouse.pressed = true
	root.push_input(mouse)
	var drag := InputEventMouseMotion.new()
	drag.screen_relative = Vector2(380, 0)
	root.push_input(drag)
	mouse.pressed = false
	root.push_input(mouse)
	assert(not card.visible and eye.rotation.y < -0.8)
	# Move clear of Atlas, who is between the directory and Beryl.
	_click(eye.unproject_position(Vector3(6, 0, -1)), MOUSE_BUTTON_LEFT)
	_finish()
	eye.look_at(other.global_position)
	_click(eye.unproject_position(other.global_position), MOUSE_BUTTON_LEFT)
	_finish()
	assert(controls.walk.seated)
	_click(root.size / 2, MOUSE_BUTTON_LEFT)
	assert(controls.walk.seated and not controls.walk.moving and session.focused_agent_key == "b")
	_click(Vector2.ZERO, MOUSE_BUTTON_RIGHT)
	assert(controls.walk.seated and not card.visible, "right click does not stand up from seated desk")
	_press(KEY_ESCAPE, JOY_BUTTON_B)
	assert(controls.walk.seated and not card.visible, "Escape stays at the desk without a grant")
	_stand()
	assert(not controls.walk.seated and not card.visible, "Ctrl+Shift+Q stands up from seated desk")
	print("mouse settings → leave → click desk → stand")
	# Stop the continuous beds, then let Dummy drain the accelerated walk.
	controls.queue_free()
	await create_timer(0.3).timeout
	quit()
