extends "res://tests/interaction/desktop_case.gd"


func _chord(code: Key, echo := false) -> InputEventKey:
	var key := InputEventKey.new()
	key.keycode = code
	key.ctrl_pressed = true
	key.shift_pressed = true
	key.pressed = true
	key.echo = echo
	return key


func _has_terminal_key(frames: Array) -> bool:
	for frame: Dictionary in frames:
		if frame.get("type") == "terminal.key":
			return true
	return false


func _press_key(code: Key, down: bool, ctrl := false, shift := false) -> void:
	var key := InputEventKey.new()
	key.keycode = code
	key.ctrl_pressed = ctrl
	key.shift_pressed = shift
	key.pressed = down
	Input.parse_input_event(key)
	Input.flush_buffered_events()


func test_ctrl_shift_left_and_right_step_back_and_forward_without_panning() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var root := tree.root
	var original_size := root.size
	root.size = Vector2i(1280, 720)
	var session := root.get_node("Session") as SessionState
	var saved_link := session.link
	var saved_mirror := session.mirror
	var saved_reduced := session.reduced_motion
	var peer := Peer.new()
	peer.mirror = session.mirror
	peer.state = Peer.State.READY
	peer.host_state = "connected"
	session.link = peer
	session.reduced_motion = true
	var loader := Loader.new()
	root.add_child(loader)
	var card := Card.new()
	card.hide()
	root.add_child(card)
	loader.switch_to(&"meridian")
	controls = Desktop.new()
	loader.world.add_child(controls)
	controls.setup(loader.world, loader.user, card, loader.binder)
	controls.set_physics_process(false)
	var roster := {
		"a":{"key":"a", "label":"Atlas", "machineId":"m1", "workspaceId":"w1", "workspaceLabel":"Garden",
			"paneId":"p1", "terminalId":"t1", "agentKind":"pi", "freshness":"live", "attention":"idle"},
		"b":{"key":"b", "label":"Beryl", "machineId":"m2", "workspaceId":"w2", "workspaceLabel":"Orchard",
			"paneId":"p2", "terminalId":"t2", "agentKind":"pi", "freshness":"live", "attention":"approval"},
		"c":{"key":"c", "label":"Cedar", "machineId":"m1", "workspaceId":"w1", "workspaceLabel":"Garden",
			"paneId":"p3", "terminalId":"t3", "agentKind":"pi", "freshness":"live", "attention":"blocked", "needsYou":true},
	}
	session.mirror.apply({"type":"world.snapshot", "rev":1,
		"machines":{"m1":{"name":"Sky", "state":"connected", "freshness":"live", "drive":true},
			"m2":{"name":"West", "state":"connected", "freshness":"live", "drive":true}},
		"agents":roster})
	for _i in 240:
		controls.advance(1.0 / 60.0)
	var map := _navigation_map()

	# Holding Ctrl+Shift+Left with empty history never pans the camera.
	var start_rot := controls.walk.eye.rotation
	_press_key(KEY_CTRL, true)
	_press_key(KEY_SHIFT, true)
	_press_key(KEY_LEFT, true, true, true)
	root.push_input(_chord(KEY_LEFT))
	for _i in 6:
		controls.advance(1.0 / 60.0)
	check(controls.walk.eye.rotation == start_rot, "Ctrl+Shift+Left does not pan the camera")
	_press_key(KEY_CTRL, false)
	_press_key(KEY_SHIFT, false)
	controls.advance(1.0 / 60.0)
	check(controls.walk.eye.rotation == start_rot, "releasing Ctrl+Shift before Left still does not twitch")
	_press_key(KEY_LEFT, false)

	# Sit at Atlas, then jump via Ctrl+Shift+E across floors to Beryl and Cedar.
	var atlas := controls._people["a"]
	check(controls.walk.approach(atlas.approach, atlas.bounds.get_center()), "stand with Atlas")
	controls.walk.sit(atlas.desk.get_node("focus_camera") as Camera3D, "a")
	controls.advance(1.0)
	check(controls.walk.seated and session.focused_agent_key == "a", "seated at Atlas")
	peer.received.emit({"type":"terminal.state", "agent_key":"a", "ready":true, "input_id":"grant"})
	peer.frames.clear()

	# Jump to Beryl, then Cedar.
	controls._jump_to("b")
	_check_jump("b")
	controls._jump_to("c")
	_check_jump("c")
	check(loader.binder.current_floor == 1, "Cedar is on floor 1")

	# Sit at Cedar and press Ctrl+Shift+Left: jumps back to Beryl on floor 2 without leaking to PTY.
	var cedar := controls._people["c"]
	controls.walk.sit(cedar.desk.get_node("focus_camera") as Camera3D, "c")
	controls.advance(1.0)
	peer.frames.clear()
	root.push_input(_chord(KEY_LEFT))
	check(not _has_terminal_key(peer.frames), "Ctrl+Shift+Left never leaks to seated terminal")
	_check_jump("b")
	check(loader.binder.current_floor == 2, "Back returned across floors to Beryl")

	# Second Ctrl+Shift+Left returns all the way to Atlas on floor 1.
	root.push_input(_chord(KEY_LEFT))
	_check_jump("a")
	check(loader.binder.current_floor == 1, "Second Back returned to Atlas")

	# Ctrl+Shift+Right walks forward to Beryl, then Cedar.
	root.push_input(_chord(KEY_RIGHT))
	_check_jump("b")
	root.push_input(_chord(KEY_RIGHT))
	_check_jump("c")

	# Offline/removed agent in history is skipped cleanly.
	root.push_input(_chord(KEY_LEFT))
	_check_jump("b")
	roster.erase("b")
	session.mirror.apply({"type":"world.snapshot", "rev":2,
		"machines":{"m1":{"name":"Sky", "state":"connected", "freshness":"live", "drive":true},
			"m2":{"name":"West", "state":"connected", "freshness":"live", "drive":true}},
		"agents":roster})
	root.push_input(_chord(KEY_LEFT))
	_check_jump("a")
	# Forward now skips dismissed Beryl and lands on Cedar.
	root.push_input(_chord(KEY_RIGHT))
	_check_jump("c")

	# Jumping to a new destination clears forward history.
	root.push_input(_chord(KEY_LEFT))
	_check_jump("a")
	controls._jump_to("c")
	_check_jump("c")
	check(controls._forward_history.is_empty(), "new jump clears forward history")

	controls.free()
	NavigationServer3D.free_rid(map)
	card.free()
	loader.free()
	root.size = original_size
	session.reduced_motion = saved_reduced
	session.link = saved_link
	session.mirror = saved_mirror
	session.mirror.apply({"type":"world.snapshot", "rev":session.mirror.rev + 1, "machines":{}, "agents":{}})
