extends "res://tests/interaction/desktop_case.gd"


func _chord(echo := false) -> InputEventKey:
	var key := InputEventKey.new()
	key.keycode = KEY_A
	key.ctrl_pressed = true
	key.shift_pressed = true
	key.pressed = true
	key.echo = echo
	return key


func _key(code: Key) -> InputEventKey:
	var key := InputEventKey.new()
	key.keycode = code
	key.pressed = true
	return key


func _has_terminal_key(frames: Array) -> bool:
	for frame: Dictionary in frames:
		if frame.get("type") == "terminal.key":
			return true
	return false


func _type(root: Window, text: String) -> void:
	for letter in text:
		var key := _key(OS.find_keycode_from_string(letter.to_upper()))
		key.unicode = letter.unicode_at(0)
		root.push_input(key)


func test_ctrl_shift_a_opens_searches_and_jumps_across_floors() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var root := tree.root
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
			"paneId":"p1", "terminalId":"t1", "agentKind":"pi", "freshness":"live"},
		"b":{"key":"b", "label":"Beryl", "machineId":"m2", "workspaceId":"w2", "workspaceLabel":"Orchard",
			"paneId":"p2", "terminalId":"t2", "agentKind":"pi", "freshness":"live"},
	}
	session.mirror.apply({"type":"world.snapshot", "rev":1,
		"machines":{"m1":{"name":"Sky", "state":"connected", "freshness":"live", "drive":true},
			"m2":{"name":"West", "state":"connected", "freshness":"live", "drive":true}},
		"agents":roster})
	for _i in 240:
		controls.advance(1.0 / 60.0)
	check(controls.lift.done and loader.binder.floors.size() == 2, "two floors ready after arrival")
	var reticle := controls.feedback.find_child("Reticle", true, false) as Control
	var palette := controls.palette

	# Roaming: the chord opens the palette with search focused; echo stays open; a second press closes.
	root.push_input(_chord())
	check(palette.visible and not reticle.is_visible_in_tree(), "Ctrl+Shift+A opens the palette while roaming")
	check(root.gui_get_focus_owner() == palette.search, "search box is focused on open")
	check(Input.mouse_mode != Input.MOUSE_MODE_CAPTURED, "cursor is free to click rows")
	root.push_input(_chord(true))
	check(palette.visible, "held Ctrl+Shift+A does not close the palette")
	root.push_input(_chord())
	check(not palette.visible and reticle.is_visible_in_tree() and root.gui_get_focus_owner() == null,
		"second Ctrl+Shift+A closes and returns to roaming")

	# Typing filters the list and never walks, travels or dismisses.
	var spot: Vector3 = loader.user.global_position
	root.push_input(_chord())
	_type(root, "west")
	_type(root, "ex")
	check(palette.search.text == "westex", "letters go into the search box")
	for _i in 30:
		controls.advance(1.0 / 60.0)
	check(not controls.walk.moving and not controls._fade.visible and not controls.hire.visible
		and not controls.dismiss.visible and loader.user.global_position == spot, "typing never moves or acts")
	for action: String in ["forward", "back", "left", "right"]:
		check(not Input.is_action_pressed(action), "no movement key stays held: " + action)
	palette.search.text = ""
	_type(root, "west")
	root.push_input(_key(KEY_UP))
	check(palette.selected == "b", "machine name finds the agent on the other floor")
	root.push_input(_key(KEY_ESCAPE))
	check(not palette.visible and reticle.is_visible_in_tree(), "Escape closes the palette")

	# Settings and window blur close it; it never opens under Settings.
	root.push_input(_chord())
	card.show()
	check(not palette.visible, "opening Settings closes the palette")
	root.push_input(_chord())
	check(not palette.visible, "Ctrl+Shift+A does not open under Settings")
	card.hide()
	root.push_input(_chord())
	controls.notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
	check(not palette.visible and root.gui_get_focus_owner() == null, "window blur closes the palette")
	controls.notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)

	# Seated at a live terminal: opening keeps the seat and nothing reaches the PTY.
	root.push_input(_key(KEY_TAB))
	controls._goal = controls.pointer.current
	controls._arrived()
	check(controls.walk.seated and session.focused_agent_key == "a", "seated at Atlas on floor 1")
	peer.received.emit({"type":"terminal.state", "agent_key":"a", "ready":true, "input_id":"grant"})
	peer.frames.clear()
	root.push_input(_chord())
	check(palette.visible and controls.walk.seated, "Ctrl+Shift+A opens while seated")
	_type(root, "beryl")
	root.push_input(_key(KEY_DOWN))
	root.push_input(_key(KEY_UP))
	check(not _has_terminal_key(peer.frames), "chord, typing and arrows never reach the terminal")
	root.push_input(_key(KEY_ESCAPE))
	check(not palette.visible and controls.walk.seated and session.focused_agent_key == "a",
		"Escape keeps the user seated")
	_type(root, "q")
	check(_has_terminal_key(peer.frames), "the terminal takes keys again once the palette closes")
	peer.frames.clear()

	var map := _navigation_map()
	root.push_input(_chord())
	_type(root, "atlas")
	root.push_input(_key(KEY_ENTER))
	check(not palette.visible and controls.walk.seated and session.focused_agent_key == "a" and peer.frames.is_empty(),
		"choosing the current agent keeps the seat and grant")

	# Enter jumps to an agent on another machine's floor.
	root.push_input(_chord())
	check(palette.selected == "a", "opening while seated pre-selects the current seated agent")
	_type(root, "beryl")
	root.push_input(_key(KEY_ENTER))
	check(not palette.visible and loader.binder.current_floor == 2 and session.focused_agent_key.is_empty(),
		"Enter closes the palette and jumps to the West floor without focusing a terminal")
	_check_jump("b")
	check(not _has_terminal_key(peer.frames), "choosing never leaks Enter to the terminal")

	# Re-opening while standing with Beryl pre-selects Beryl; walking away falls back to top row.
	root.push_input(_chord())
	check(palette.visible and palette.selected == "b", "opening right after jumping pre-selects the agent you are with")
	root.push_input(_key(KEY_ESCAPE))
	loader.user.global_position = Vector3(0, 0, 5.1)
	controls.walk.eye.rotation = Vector3.ZERO
	root.push_input(_chord())
	check(palette.visible and palette.selected == "a", "opening away from any desk falls back to the default top row")
	root.push_input(_key(KEY_ESCAPE))

	controls.free()
	NavigationServer3D.free_rid(map)
	card.free()
	loader.free()
	session.reduced_motion = saved_reduced
	session.link = saved_link
	session.mirror = saved_mirror
	session.mirror.apply({"type":"world.snapshot", "rev":session.mirror.rev + 1, "machines":{}, "agents":{}})
