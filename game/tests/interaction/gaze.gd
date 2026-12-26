extends "res://tests/interaction/keyboard-only.gd"

const Peer = preload("speech-interrupt.gd").Peer
var peer := Peer.new()
var rendered := DisplayServer.get_name() != "headless"


func _motion(delta: Vector2) -> void:
	var mouse := InputEventMouseMotion.new()
	mouse.screen_relative = delta
	root.push_input(mouse)


func _cursor(roaming: bool, prompt := "") -> void:
	if rendered:
		assert(Input.mouse_mode == (Input.MOUSE_MODE_CAPTURED if roaming else Input.MOUSE_MODE_VISIBLE))
	var dot := controls.feedback.find_child("Reticle", true, false) as Control
	var label := controls.feedback.find_child("Action", true, false) as Label
	assert(dot.is_visible_in_tree() == roaming)
	assert(label.is_visible_in_tree() == (not prompt.is_empty()))
	if prompt:
		assert(label.text == prompt, label.text)


# Utility prompts appear before occupied lead prompts.
func _dwell() -> void:
	controls.advance(0.15)


func _run() -> void:
	var session := root.get_node("Session") as SessionState
	peer.mirror = session.mirror
	peer.state = Peer.State.READY
	peer.host_state = "connected"
	session.link = peer
	var loader := Loader.new()
	root.add_child(loader)
	var card := Card.new()
	card.hide()
	root.add_child(card)
	loader.switch_to(&"meridian")
	var board := loader.binder.board
	var binder := loader.binder
	var agents := {
		"a":{"key":"a", "label":"Atlas", "machineId":"m", "workspaceId":"w", "attention":"working"},
		"b":{"key":"b", "label":"Beryl", "attention":"working", "machineId":"m", "workspaceId":"w", "terminalId":"t",
		"paneId":"p", "agentKind":"pi", "freshness":"live", "previewStamp":"test",
		"capabilities":{"dictate":true, "speak":true}}}
	for i in 4:
		var helper := "mini%d" % i
		agents[helper] = {"key":helper, "machineId":"m", "parentKey":"b", "helper":true}
	session.mirror.apply({"type":"world.snapshot", "rev":1, "agents":agents,
		"machines":{"m":{"drive":true, "speech":true, "state":"connected", "freshness":"live"}}})
	controls = Desktop.new()
	loader.world.add_child(controls)
	controls.setup(loader.world, loader.user, card, binder)
	controls.set_physics_process(false)
	for frame in 6:
		await physics_frame
		await process_frame
	var eye := controls.walk.eye
	_motion(Vector2(20, 40))
	assert(eye.rotation == Vector3.ZERO and Input.mouse_mode == Input.MOUSE_MODE_VISIBLE)
	for tick in 240:
		controls.advance(1.0 / 60)
	session.comfort.values.sensitivity = 200
	session.comfort.values.invert_y = true
	_motion(Vector2(20, 40))
	assert(eye.rotation.is_equal_approx(Vector3(0.2, -0.1, 0)), "free look with sensitivity and inversion")
	controls.advance(0.016)
	_cursor(true)
	_press(KEY_E, JOY_BUTTON_A)
	assert(not controls.walk.moving)
	eye.rotation = Vector3.ZERO
	controls.advance(0.016)
	_cursor(true) # A quick glance shows only the dot.
	controls.advance(0.1)
	_cursor(true)
	_dwell()
	_cursor(true, "E · Browse agents")
	eye.rotation = Vector3(-0.6, 0, 0)
	controls.advance(0.016)
	_cursor(true)
	eye.rotation = Vector3.ZERO
	controls.advance(0.016)
	_cursor(true) # Empty space restarts the dwell.
	_dwell()
	_cursor(true, "E · Browse agents")
	_press(KEY_TAB, JOY_BUTTON_RIGHT_SHOULDER)
	controls.advance(0.016)
	assert(controls.pointer.current.key == "a", "Tab skips the board and keeps Atlas selected during the turn")
	_cursor(true, "E · Atlas") # Tab selection needs no dwell.
	_motion(Vector2(-20, 0))
	eye.rotation = Vector3.ZERO
	controls.advance(0.016)
	root.propagate_notification(MainLoop.NOTIFICATION_APPLICATION_FOCUS_OUT)
	_motion(Vector2(20, 40))
	controls.advance(0.016)
	_cursor(false)
	assert(eye.rotation == Vector3.ZERO)
	root.propagate_notification(MainLoop.NOTIFICATION_APPLICATION_FOCUS_IN)
	controls.advance(0.016)
	_cursor(true) # Losing focus restarts the dwell.
	_dwell()
	_cursor(true, "E · Browse agents")
	_hold(KEY_W, JOY_AXIS_LEFT_Y, 45)
	_hold(KEY_D, JOY_AXIS_LEFT_X, 75)
	_cursor(true)
	_hold(KEY_A, JOY_AXIS_LEFT_X, 75)
	_cursor(true, "E · Browse agents")
	_press(KEY_ENTER, JOY_BUTTON_A)
	assert(controls.walk.moving and not controls._fade.visible, "Enter walks to gazed target")
	_motion(Vector2(500, 0)) # Look away during the approach.
	_finish()
	for tick in 60:
		controls.advance(1.0 / 60)
	_cursor(false)
	assert(eye.is_position_in_frustum(board.global_position), "board must be usable when the cursor unlocks")
	var facing := eye.rotation
	_motion(Vector2(20, 40))
	assert(eye.rotation == facing)
	_click(eye.unproject_position(board.to_global(Vector3(0, 0.05, 0))), MOUSE_BUTTON_LEFT)
	assert(controls._fade.visible and controls.pointer.active == null and peer.frames.is_empty()
		and session.focused_agent_key.is_empty(), "clicking a live directory row jumps without focusing a terminal")
	_press(KEY_ESCAPE, JOY_BUTTON_B)
	controls.advance(0.016)
	eye.look_at(controls._panel.bounds.get_center())
	controls.advance(0.016)
	_cursor(true) # Click acts before the banner appears.
	_click(Vector2.ZERO if rendered else eye.unproject_position(controls._panel.bounds.get_center()), MOUSE_BUTTON_LEFT)
	assert(controls.walk.moving and not controls._fade.visible, "left-click walks to gazed target")
	_finish()
	assert(card.visible)
	_cursor(false)
	assert(session.comfort.remap("interact", KEY_F))
	_press(KEY_ESCAPE, JOY_BUTTON_B)
	eye.look_at(controls._panel.bounds.get_center())
	controls.advance(0.016)
	_dwell()
	_cursor(true, "F · Settings")
	var floor_point := Vector3(0, 0, 0.35)
	eye.look_at(floor_point)
	controls.advance(0.016)
	_cursor(true)
	_click(Vector2.ZERO if rendered else eye.unproject_position(floor_point), MOUSE_BUTTON_LEFT)
	_finish()
	assert(loader.user.position.distance_to(floor_point) < 0.01)
	var beryl_desk := binder.desk_for_agent("b")
	var monitor := beryl_desk.to_global(Vector3.UP)
	eye.look_at(monitor)
	controls.advance(0.016)
	_cursor(true)
	assert(controls._action_target() == controls._people["b"], "E targets Beryl across the lobby at 10 m")
	var ray := Desktop.Pointer.GamepadPointer.ray(eye)
	assert(controls._voice_key(controls._hit(ray)) == "b", "R and V target Beryl across the lobby")
	_click(eye.unproject_position(monitor), MOUSE_BUTTON_LEFT)
	assert(controls.walk.moving and controls.pointer.current == controls._people["b"], "click walks to Beryl")
	_press(KEY_ESCAPE, JOY_BUTTON_B)
	loader.user.position = Vector3(-4, 0, 0.35)
	eye.look_at(monitor)
	controls.advance(0.016)
	assert(controls._action_target() == controls._people.b, "gaze reaches Beryl beyond 13 m")
	for target: Desktop.Target in [controls._people.mini0, controls._people["+N:b"], controls._vacancies[4]]:
		assert(target.max_distance == 12.0, "helpers, badges and vacancies keep their 12 m cap")
		var direction := eye.global_position.direction_to(target.bounds.get_center())
		assert(controls._hit(direction) != target, "distant gaze cannot select " + target.action)
	var team_point := Vector3(9.4, 0, -1.2)
	loader.user.position = team_point
	# Empty guest stool and left blotter fall outside the agent hitbox.
	eye.look_at(beryl_desk.to_global(Vector3(0, 0.45, 0.65)))
	controls.advance(0.016)
	assert(controls._action_target() == null, "guest stool misses")
	_cursor(true)
	eye.look_at(beryl_desk.to_global(Vector3(-0.75, 1.0, 0)))
	controls.advance(0.016)
	assert(controls._action_target() == null, "left blotter misses")
	_cursor(true)
	loader.user.global_position = beryl_desk.to_global(Vector3.BACK * 2.5)
	eye.look_at(monitor)
	controls.advance(0.016)
	controls.advance(0.6)
	assert(controls._action_target() == controls._people.b, "Beryl remains targeted at 2.5 m")
	_cursor(true)
	# Stepping back starts a fresh dwell shared by the mascot and monitor.
	loader.user.global_position = beryl_desk.to_global(Vector3.BACK * 2.6)
	eye.look_at(beryl_desk.to_global(Vector3(0.56, 1.15, -0.63)))
	controls.advance(0.016)
	_cursor(true)
	_dwell()
	assert(controls._action_target().key == "b")
	_cursor(true)
	eye.look_at(beryl_desk.to_global(Vector3.UP))
	controls.advance(0.39) # 0.54 s across the mascot and monitor.
	assert(controls._action_target().key == "b")
	_cursor(true)
	controls.advance(0.01)
	_cursor(true, "F · Beryl")
	loader.user.position = team_point
	eye.look_at(monitor)
	controls.advance(0.016)
	assert(controls._action_target() == controls._people.b)
	_cursor(true) # Walking up hides an already visible prompt.
	eye.look_at(beryl_desk.to_global(Vector3(0, 0.45, 0.65)))
	controls.advance(0.016)
	eye.look_at(beryl_desk.to_global(Vector3.UP))
	controls.advance(0.016)
	_cursor(true)
	var hint := controls.feedback.find_child("Secondary", true, false) as Label
	assert(not hint or not hint.is_visible_in_tree(), "gazed lead shows no dismiss hint")
	_press(KEY_X, JOY_BUTTON_INVALID)
	assert(controls.dismiss.visible, "X opens dismiss without a prompt")
	_cursor(false)
	controls.dismiss.close()
	assert(session.comfort.remap("dismiss", KEY_Z))
	_press(KEY_X, JOY_BUTTON_INVALID)
	assert(not controls.dismiss.visible)
	_press(KEY_Z, JOY_BUTTON_INVALID)
	assert(controls.dismiss.visible)
	controls.dismiss.close()
	controls.advance(0.016)
	_cursor(true)
	_dwell()
	assert(controls._action_target().key == "b")
	_cursor(true)
	assert(session.comfort.remap("interact", KEY_E))
	for code: Key in [KEY_E, KEY_ENTER]:
		loader.user.position = team_point
		eye.look_at(beryl_desk.to_global(Vector3(0, 0.45, 0.65)))
		controls.advance(0.016)
		eye.look_at(beryl_desk.to_global(Vector3.UP))
		controls.advance(0.016)
		controls.advance(0.2)
		_cursor(true) # E and Enter act without waiting for lead dwell.
		var key := InputEventKey.new()
		key.keycode = code
		key.unicode = 101 if code == KEY_E else 13
		var start := peer.frames.size()
		key.pressed = true
		root.push_input(key)
		if code == KEY_E:
			assert(controls._fade.visible and not controls.walk.moving, "gazed E quick-travels with fade")
		else:
			assert(controls.walk.moving and not controls._fade.visible, "gazed Enter walks")
		_cursor(true) # Roaming activation never flashes the lead prompt during fade or walk.
		# Check mid-fade for E, and past the dwell threshold on the longer Enter walk.
		controls.advance(0.1 if code == KEY_E else 0.40)
		_cursor(true)
		_finish()
		assert(controls._gaze_target == null and controls._gaze_dwell == 0.0, "sitting restarts the dwell")
		assert(controls.walk.seated and peer.frames.slice(start).any(func(f: Dictionary) -> bool:
			return f.type == "terminal.begin" and f.agent_key == "b"))
		var count := peer.frames.size()
		_cursor(false)
		peer.received.emit({"type":"terminal.state", "agent_key":"b", "ready":true, "input_id":"grant"})
		key.echo = true
		root.push_input(key)
		key.echo = false
		key.pressed = false
		root.push_input(key)
		assert(peer.frames.size() == count, "no held activation key in TUI")
		for letter: Key in [KEY_E, KEY_F, KEY_Z, KEY_V]:
			key.pressed = true
			key.keycode = letter
			key.unicode = letter + 32
			root.push_input(key)
			key.pressed = false
			root.push_input(key)
			assert(peer.frames[-1].text == String.chr(key.unicode))
		var before := eye.rotation
		_motion(Vector2(20, 40))
		assert(eye.rotation == before and not controls.walk.moving)
		controls.terminal.close()
		_press(KEY_E, JOY_BUTTON_A)
		assert(peer.frames[-1].type == "terminal.end" and controls.walk.seated)
		_stand()
		for tick in 75: # Allow the stand animation and a fresh lead dwell to finish.
			controls.advance(1.0 / 60)
		assert(controls._action_target() == controls._people.b)
		_cursor(true)
	# The hidden prompt doesn't gate activation after standing up.
	controls.gaze_voice.mic.stream = null
	_press(KEY_V, JOY_BUTTON_INVALID)
	assert(peer.frames[-1].type == "talk.begin" and peer.frames[-1].agent_key == "b")
	_press(KEY_ESCAPE, JOY_BUTTON_B)
	_press(KEY_R, JOY_BUTTON_INVALID)
	assert(peer.frames[-1].type == "speech.replay" and peer.frames[-1].agent_key == "b")
	_press(KEY_ESCAPE, JOY_BUTTON_B)
	_press(KEY_E, JOY_BUTTON_A)
	assert(controls._fade.visible and controls.pointer.current == controls._people.b)
	_press(KEY_ESCAPE, JOY_BUTTON_B)
	_click(eye.unproject_position(monitor), MOUSE_BUTTON_LEFT)
	assert(controls.walk.moving and controls.pointer.current == controls._people.b)
	_press(KEY_ESCAPE, JOY_BUTTON_B)
	# Gamepad A while gazing still walks over rather than fading.
	loader.user.position = team_point
	eye.look_at(beryl_desk.to_global(Vector3.UP))
	controls.advance(0.016)
	pad = true
	_press(KEY_ENTER, JOY_BUTTON_A)
	pad = false
	assert(controls.walk.moving and not controls._fade.visible, "gazed gamepad A walks")
	_finish()
	assert(controls.walk.seated)
	_stand()
	for tick in 60:
		controls.advance(1.0 / 60)
	controls.free()
	assert(Input.mouse_mode == Input.MOUSE_MODE_VISIBLE)
	await create_timer(0.3).timeout
	print("Free look → board → settings → floor → desk → terminal → exit")
	quit()
