extends "res://tests/interaction/desktop_case.gd"


func _key(code: Key, shift := false) -> InputEventKey:
	var key := InputEventKey.new()
	key.keycode = code
	key.shift_pressed = shift
	key.pressed = true
	return key


func _click(camera: Camera3D, point: Vector3) -> InputEventMouseButton:
	var mouse := InputEventMouseButton.new()
	mouse.button_index = MOUSE_BUTTON_LEFT
	mouse.position = camera.unproject_position(point)
	mouse.pressed = true
	return mouse


func _hover(camera: Camera3D, point: Vector3) -> InputEventMouseMotion:
	var motion := InputEventMouseMotion.new()
	motion.position = camera.unproject_position(point)
	motion.relative = Vector2(2, 0)
	motion.screen_relative = Vector2(2, 0)
	return motion


func _focus_board(root: Window, loader: Loader) -> void:
	var eye := controls.walk.eye
	controls.pointer.select(null)
	controls._aim = null
	loader.user.global_position = Vector3(0.0, 0.0, 1.5)
	eye.look_at(controls._rows.bounds.get_center())
	controls.advance(0.016)
	root.push_input(_key(KEY_E))
	check(controls.pointer.active == controls._rows, "E focuses the directory board")


func test_board_row_selection_paging_hover_and_cross_floor_jump() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var root := tree.root
	var session := root.get_node("Session") as SessionState
	var saved_link := session.link
	var saved_mirror := session.mirror
	var saved_reduced := session.reduced_motion
	var saved_size := root.size
	root.size = Vector2i(1280, 720)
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
	loader.binder.seating.configure("")
	controls = Desktop.new()
	loader.world.add_child(controls)
	controls.setup(loader.world, loader.user, card, loader.binder)
	controls.set_physics_process(false)
	var map := _navigation_map()

	var roster := {
		"a":{"key":"a", "label":"Atlas", "machineId":"m1", "workspaceId":"w1", "workspaceLabel":"Garden",
			"paneId":"p1", "terminalId":"t1", "agentKind":"pi", "freshness":"live", "attention":"blocked", "needsYou":true},
		"b":{"key":"b", "label":"Beryl", "machineId":"m1", "workspaceId":"w1", "workspaceLabel":"Garden",
			"paneId":"p2", "terminalId":"t2", "agentKind":"pi", "freshness":"live", "attention":"working"},
		"c":{"key":"c", "label":"Cleo", "machineId":"m1", "workspaceId":"w1", "workspaceLabel":"Garden",
			"paneId":"p3", "terminalId":"t3", "agentKind":"pi", "freshness":"live", "attention":"idle"},
		"d":{"key":"d", "label":"Dune", "machineId":"m1", "workspaceId":"w1", "workspaceLabel":"Garden",
			"paneId":"p4", "terminalId":"t4", "agentKind":"pi", "freshness":"live", "attention":"idle"},
		"e":{"key":"e", "label":"Ember", "machineId":"m2", "workspaceId":"w2", "workspaceLabel":"Orchard",
			"paneId":"p5", "terminalId":"t5", "agentKind":"pi", "freshness":"live", "attention":"working"},
		"away":{"key":"away", "label":"Drift", "machineId":"m1", "workspaceId":"w1", "workspaceLabel":"Garden",
			"paneId":"pa", "terminalId":"ta", "agentKind":"pi", "freshness":"away", "attention":"idle"},
	}
	var machines := {
		"m1":{"name":"Sky", "state":"connected", "freshness":"live", "drive":true},
		"m2":{"name":"West", "state":"connected", "freshness":"live", "drive":true},
	}
	session.mirror.apply({"type":"world.snapshot", "rev":1, "machines":machines, "agents":roster})
	for _i in 240:
		controls.advance(1.0 / 60.0)
	check(controls.lift.done and loader.binder.floors.size() == 2, "two floors ready")

	var board := loader.binder.board
	var eye := controls.walk.eye

	# Tab still skips the board and cycles lead agents only.
	root.push_input(_key(KEY_TAB))
	check(controls.pointer.current != controls._rows and controls.pointer.current != null and not controls.pointer.current.key.is_empty(),
		"Tab still targets lead agents only, never the directory board")

	# Focus the board, move down rows, and verify selection follows live reorder.
	_focus_board(root, loader)
	check(board.selected_key() == "a", "focusing selects the first visible row")
	root.push_input(_key(KEY_DOWN))
	var picked := board.selected_key()
	check(picked == "b" or picked == "e", "Down steps to the second row")

	# Live reorder promotes Cleo to urgent; selection must remain on the same picked agent.
	var row_c: Dictionary = roster["c"]
	row_c["attention"] = "approval"
	row_c["pendingPrompt"] = true
	session.mirror.apply({"type":"world.snapshot", "rev":2, "machines":machines, "agents":roster})
	check(board.selected_key() == picked, "focused selection follows its agent across a live reorder")
	row_c["attention"] = "idle"
	row_c.erase("pendingPrompt")
	session.mirror.apply({"type":"world.snapshot", "rev":3, "machines":machines, "agents":roster})

	# Right arrow / PageDown turns to page 2 without turning the camera.
	var yaw_before := eye.rotation.y
	root.push_input(_key(KEY_RIGHT))
	controls.advance(0.05)
	check(is_equal_approx(eye.rotation.y, yaw_before), "Right arrow pages the board instead of turning the camera")
	check(board.selected_key() in ["d", "away"], "Right arrow turns to the second page")

	# Selecting the away row shows AGENT AWAY and pressing Enter does not jump or leave the board.
	while board.selected_key() != "away":
		root.push_input(_key(KEY_DOWN))
	check(board._ticker.text == "AGENT AWAY", "highlighting an away row explains why it cannot be jumped to")
	root.push_input(_key(KEY_ENTER))
	check(controls.pointer.active == controls._rows and loader.binder.current_floor == 1,
		"activating an away row stays at the board")

	# Opening a modal over the focused board blocks board clicks from bleeding through.
	root.push_input(_key(KEY_LEFT))
	var palette_chord := _key(KEY_A, true)
	palette_chord.ctrl_pressed = true
	root.push_input(palette_chord)
	check(controls.palette.visible, "Ctrl+Shift+A opens over the focused board")
	var row0_under := board.to_global(Vector3(0.0, board._leaves[0].position.y, 0.0))
	var modal_accepted: bool = board.accepts_input.call(_click(eye, row0_under))
	check(not modal_accepted, "open modal blocks board mouse input")
	root.push_input(_key(KEY_ESCAPE))
	check(not controls.palette.visible, "closing modal returns to the focused board")
	# Mouse wheel turns pages while focused on the board.
	var wheel_down := InputEventMouseButton.new()
	wheel_down.button_index = MOUSE_BUTTON_WHEEL_DOWN
	wheel_down.pressed = true
	root.push_input(wheel_down)
	check(board.selected_key() in ["d", "away"], "mouse wheel down turns to the next page")
	var wheel_up := InputEventMouseButton.new()
	wheel_up.button_index = MOUSE_BUTTON_WHEEL_UP
	wheel_up.pressed = true
	root.push_input(wheel_up)
	check(board.selected_key() == "a", "mouse wheel up returns to the first page")
	while board.selected_key() != "e":
		root.push_input(_key(KEY_DOWN))
	root.push_input(_key(KEY_ENTER))
	check(controls.pointer.active == null and loader.binder.current_floor == 2 and session.focused_agent_key.is_empty(),
		"Enter on a floor-2 row leaves the board and jumps to floor 2 standing")
	_check_jump("e")

	# Jump back to floor 1, focus the board, hover row 2 with mouse, and click a row to jump.
	loader.binder.travel(1)
	_focus_board(root, loader)
	var row1_pos := board.to_global(Vector3(0.0, board._leaves[1].position.y, 0.0))
	var row1_key: String = board._keys[1]
	root.push_input(_hover(eye, row1_pos))
	check(board.selected_key() == row1_key, "mouse hover over a flap highlights that row")
	var row0_pos := board.to_global(Vector3(0.0, board._leaves[0].position.y, 0.0))
	root.push_input(_click(eye, row0_pos))
	check(controls.pointer.active == null and loader.binder.current_floor == 1 and session.focused_agent_key.is_empty(),
		"clicking a live row jumps straight to that agent standing")
	_check_jump("a")

	# Re-focus the board, verify highlight visibility, and jump via E.
	_focus_board(root, loader)
	while board.selected_key() != "b":
		root.push_input(_key(KEY_DOWN))
	check(board._bars.any(func(bar: MeshInstance3D) -> bool: return bar.visible),
		"focused board highlights the selected row")
	root.push_input(_key(KEY_E))
	check(controls.pointer.active == null and session.focused_agent_key.is_empty(),
		"E on a focused board row jumps to the selected agent")
	_check_jump("b")
	check(not board._focused, "jumping away unfocuses the board")
	for bar in board._bars:
		check(not bar.visible, "unfocused board hides row highlight bars")
	# Page arrow clicks turn pages without leaving board focus or jumping.
	_focus_board(root, loader)
	var next_arrow := board.to_global(Vector3(0.91, 0.44, 0.0))
	root.push_input(_click(eye, next_arrow))
	check(controls.pointer.active == controls._rows and board.selected_key() in ["d", "away"],
		"clicking the next page arrow turns the page without jumping")
	root.push_input(_key(KEY_ESCAPE))
	check(controls.pointer.active == null and not board._focused, "Escape leaves board focus cleanly")

	controls.free()
	NavigationServer3D.free_rid(map)
	card.free()
	loader.free()
	root.size = saved_size
	session.reduced_motion = saved_reduced
	session.link = saved_link
	session.mirror = saved_mirror
	session.mirror.apply({"type":"world.snapshot", "rev":session.mirror.rev + 1, "machines":{}, "agents":{}})
