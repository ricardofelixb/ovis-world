extends "res://tests/case.gd"

const Desktop = preload("res://core/interaction/desktop.gd")
const Loader = preload("res://core/world_loader.gd")
const Card = preload("res://core/settings/graphics_card.gd")
const SessionState = preload("res://core/session.gd")
const Peer = preload("res://tests/interaction/speech-interrupt.gd").Peer


func _chord(echo := false) -> InputEventKey:
	var key := InputEventKey.new()
	key.keycode = KEY_F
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


func test_ctrl_shift_f_opens_and_toggles_floors_menu_while_roaming_and_seated() -> void:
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
	var controls := Desktop.new()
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
	check(reticle.is_visible_in_tree(), "reticle visible while roaming")

	# Roaming: Ctrl+Shift+F opens picker and hides reticle; echo stays open; second press closes.
	root.push_input(_chord())
	check(controls.picker.visible and not reticle.is_visible_in_tree(), "Ctrl+Shift+F opens picker while roaming")
	root.push_input(_chord(true))
	check(controls.picker.visible, "echo Ctrl+Shift+F does not immediately close picker")
	root.push_input(_chord())
	check(not controls.picker.visible and reticle.is_visible_in_tree(), "second Ctrl+Shift+F toggles picker closed")

	# Settings modal blocks Ctrl+Shift+F from stacking underneath it.
	card.show()
	root.push_input(_chord())
	check(not controls.picker.visible, "Ctrl+Shift+F does not open under Settings")
	card.hide()

	# Seated at a live terminal: Ctrl+Shift+F opens without leaking keys to the PTY.
	root.push_input(_key(KEY_TAB))
	controls._goal = controls.pointer.current
	controls._arrived()
	check(controls.walk.seated and session.focused_agent_key == "a", "seated at Atlas on floor 1")
	peer.received.emit({"type":"terminal.state", "agent_key":"a", "ready":true, "input_id":"grant"})
	peer.frames.clear()
	root.push_input(_chord())
	check(controls.picker.visible and controls.walk.seated, "Ctrl+Shift+F opens picker while seated")
	check(not _has_terminal_key(peer.frames), "Ctrl+Shift+F never sends a key to the terminal")

	# Toggling closed with Ctrl+Shift+F or Escape keeps the user seated at the terminal.
	root.push_input(_chord())
	check(not controls.picker.visible and controls.walk.seated and session.focused_agent_key == "a",
		"toggling picker closed keeps user seated")
	root.push_input(_chord())
	root.push_input(_key(KEY_ESCAPE))
	check(not controls.picker.visible and controls.walk.seated and session.focused_agent_key == "a",
		"cancelling shortcut picker with Escape keeps user seated")

	# Selecting the current floor while seated closes the picker without standing up.
	root.push_input(_chord())
	root.push_input(_key(KEY_ENTER))
	check(not controls.picker.visible and controls.walk.seated and loader.binder.current_floor == 1,
		"picking the current floor while seated keeps user seated")

	# Focus loss while seated closes the shortcut picker without standing up.
	root.push_input(_chord())
	controls.notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
	check(not controls.picker.visible and controls.walk.seated and session.focused_agent_key == "a",
		"focus loss closes shortcut picker without leaving seated desk")
	controls.notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)

	# Choosing another floor from a seated desk stands up and switches floors.
	root.push_input(_chord())
	root.push_input(_key(KEY_DOWN))
	root.push_input(_key(KEY_ENTER))
	check(not controls.picker.visible and not controls.walk.seated and loader.binder.current_floor == 2,
		"picking another floor stands up and switches floors")
	check(not _has_terminal_key(peer.frames), "navigation inside picker never leaks keys to PTY")

	# Opening from the lift panel still releases lift-panel focus on cancel or same-floor pick.
	controls._goal = controls._lift_panel
	controls._arrived()
	check(controls.picker.visible and controls.pointer.active == controls._lift_panel, "lift panel opens picker")
	root.push_input(_chord())
	check(not controls.picker.visible and controls.pointer.active == null,
		"Ctrl+Shift+F cancels lift-panel focus")
	controls._goal = controls._lift_panel
	controls._arrived()
	root.push_input(_key(KEY_ENTER))
	check(not controls.picker.visible and controls.pointer.active == null,
		"picking the current floor from lift panel releases focus")

	controls.free()
	card.free()
	loader.free()
	session.reduced_motion = saved_reduced
	session.link = saved_link
	session.mirror = saved_mirror
	session.mirror.apply({"type":"world.snapshot", "rev":session.mirror.rev + 1, "machines":{}, "agents":{}})
