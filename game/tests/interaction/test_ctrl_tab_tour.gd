extends "res://tests/interaction/desktop_case.gd"


func _chord(code: Key, shift := false, ctrl := true, echo := false) -> InputEventKey:
	var key := InputEventKey.new()
	key.keycode = code
	key.ctrl_pressed = ctrl
	key.shift_pressed = shift
	key.pressed = true
	key.echo = echo
	return key


func test_ctrl_tab_cycles_across_all_floors_and_leaves_seated_terminal_alone() -> void:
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
		"a":{"key":"a", "label":"Zenith", "machineId":"m1", "workspaceId":"w1", "workspaceLabel":"Garden",
			"paneId":"p1", "terminalId":"t1", "agentKind":"pi", "freshness":"live"},
		"c":{"key":"c", "label":"Cobalt", "machineId":"m1", "workspaceId":"w1", "workspaceLabel":"Garden",
			"paneId":"p3", "terminalId":"t3", "agentKind":"pi", "freshness":"live"},
		"e":{"key":"e", "label":"Elm", "machineId":"m1", "workspaceId":"w1", "workspaceLabel":"Garden",
			"paneId":"p5", "terminalId":"t5", "agentKind":"pi", "freshness":"live"},
		"h":{"key":"h", "label":"Scout", "machineId":"m1", "workspaceId":"w1", "workspaceLabel":"Garden",
			"paneId":"ph", "terminalId":"th", "agentKind":"pi", "freshness":"live", "helper":true, "parentKey":"a"},
		"away":{"key":"away", "label":"Drift", "machineId":"m1", "workspaceId":"w1", "workspaceLabel":"Garden",
			"paneId":"pa", "terminalId":"ta", "agentKind":"pi", "freshness":"away"},
		"b":{"key":"b", "label":"Beryl", "machineId":"m2", "workspaceId":"w2", "workspaceLabel":"Orchard",
			"paneId":"p2", "terminalId":"t2", "agentKind":"pi", "freshness":"live"},
		"d":{"key":"d", "label":"Dune", "machineId":"m2", "workspaceId":"w2", "workspaceLabel":"Orchard",
			"paneId":"p4", "terminalId":"t4", "agentKind":"pi", "freshness":"live"},
	}
	session.mirror.apply({"type":"world.snapshot", "rev":1,
		"machines":{"m1":{"name":"Sky", "state":"connected", "freshness":"live", "drive":true},
			"m2":{"name":"West", "state":"connected", "freshness":"live", "drive":true}},
		"agents":roster})
	for _i in 240:
		controls.advance(1.0 / 60.0)
	check(controls.lift.done and loader.binder.floors.size() == 2, "two floors ready")
	var eye := controls.walk.eye
	var away_desk := controls._people["e"]
	controls.walk.body.global_position = Vector3(4.2, 0, 7.5)
	eye.look_at(away_desk.bounds.get_center() + Vector3.RIGHT * 0.52)
	# Simulate a still-rendered desk that went away. Only Tab's long-range ray reaches it.
	var old_range: float = away_desk.max_distance
	away_desk.max_distance = 1.0
	session.mirror.agents["e"]["freshness"] = "away"
	var origin := eye.global_position
	var ray := -eye.global_basis.z
	check(not controls.pointer.hit(origin, ray) and controls.pointer.hit(origin, ray, true) == away_desk,
		"only the long-range reticle hits the away desk")
	for key: String in ["a", "c"]:
		var target := controls._people[key]
		var center := target.bounds.get_center()
		check(eye.is_position_in_frustum(center) and controls.pointer.hit(origin, origin.direction_to(center), true) == target,
			"desk %s is visible off the reticle" % key)
	root.push_input(_chord(KEY_TAB))
	_check_jump("c")
	session.mirror.agents["e"]["freshness"] = "live"
	away_desk.max_distance = old_range
	# Changing floors clears the last-hop anchor before trying a fresh reverse tour.
	loader.binder.travel(2)
	loader.binder.travel(1)
	# With no gaze or hop anchor, reverse starts at the last live desk on this floor.
	eye.look_at(eye.global_position + Vector3.UP + Vector3.FORWARD)
	root.push_input(_chord(KEY_TAB, true))
	check(loader.binder.current_floor == 1, "fresh Ctrl+Shift+Tab starts on floor 1")
	if loader.binder.current_floor == 1:
		_check_jump("e")

	# From floor 1's last lead, forward Ctrl+Tab finishes floor 1's room, then crosses to floor 2 and wraps.
	root.push_input(_chord(KEY_TAB))
	check(loader.binder.current_floor == 1, "Ctrl+Tab finishes floor 1 before crossing")
	if loader.binder.current_floor == 1:
		_check_jump("a")
	root.push_input(_chord(KEY_TAB))
	_check_jump("c")
	# Looking away still advances from the last hopped lead instead of restarting.
	eye.look_at(eye.global_position + Vector3.UP + Vector3.FORWARD)
	root.push_input(_chord(KEY_TAB))
	check(loader.binder.current_floor == 2, "Ctrl+Tab crosses onto floor 2 after finishing floor 1")
	if loader.binder.current_floor == 2:
		_check_jump("b")
	root.push_input(_chord(KEY_TAB, false, true, true))
	check(controls._people.has("b") and controls._action_target() == controls._people["b"],
		"held Ctrl+Tab does not advance")
	# Immediately reversing across a floor boundary returns to floor 1's previous lead.
	root.push_input(_chord(KEY_TAB, true))
	check(loader.binder.current_floor == 1, "Ctrl+Shift+Tab reverses back across the floor boundary")
	if loader.binder.current_floor == 1:
		_check_jump("c")
	# Stepping forward again crosses to floor 2, finishes it, and wraps back to floor 1's tour origin.
	root.push_input(_chord(KEY_TAB))
	if loader.binder.current_floor == 2:
		_check_jump("b")
	root.push_input(_chord(KEY_TAB))
	check(loader.binder.current_floor == 2, "Ctrl+Tab advances on floor 2")
	if loader.binder.current_floor == 2:
		_check_jump("d")
	root.push_input(_chord(KEY_TAB))
	check(loader.binder.current_floor == 1, "Ctrl+Tab wraps back to floor 1 after the last floor")
	if loader.binder.current_floor == 1:
		_check_jump("e")
	# Reversing right after wrapping back to the tour origin returns to floor 2's last lead.
	root.push_input(_chord(KEY_TAB, true))
	check(loader.binder.current_floor == 2, "reversing after wrapping returns to the previous floor")
	if loader.binder.current_floor == 2:
		_check_jump("d")

	# Two forward laps then one backward lap still reverses across floors on the next press.
	loader.binder.travel(1)
	controls._jump_to("c")
	for _i in 10:
		root.push_input(_chord(KEY_TAB))
	check(loader.binder.current_floor == 1 and controls._last_hop_key == "c", "two forward laps return to origin")
	for _i in 5:
		root.push_input(_chord(KEY_TAB, true))
	check(loader.binder.current_floor == 1 and controls._last_hop_key == "c", "one backward lap returns to origin")
	root.push_input(_chord(KEY_TAB, true))
	check(loader.binder.current_floor == 2, "reversing after unwinding one of two laps still crosses to floor 2")
	if loader.binder.current_floor == 2:
		_check_jump("d")

	# Direct gaze takes precedence over hop memory. Reverse finishes the floor, then walks previous floors.
	loader.binder.travel(1)
	var cobalt := controls._people["c"]
	controls.walk.body.global_position = cobalt.approach
	eye.look_at(cobalt.bounds.get_center())
	root.push_input(_chord(KEY_TAB, true))
	_check_jump("a")
	root.push_input(_chord(KEY_TAB, true))
	_check_jump("e")
	root.push_input(_chord(KEY_TAB, true))
	check(loader.binder.current_floor == 2, "Ctrl+Shift+Tab wraps backward onto floor 2")
	if loader.binder.current_floor == 2:
		_check_jump("d")
	root.push_input(_chord(KEY_TAB, true))
	if loader.binder.current_floor == 2:
		_check_jump("b")
	root.push_input(_chord(KEY_TAB, true))
	check(loader.binder.current_floor == 1, "Ctrl+Shift+Tab returns to floor 1")
	if loader.binder.current_floor == 1:
		_check_jump("c")

	# Backtracking to the tour origin mid-room stays in the room on the next reverse press.
	loader.binder.travel(2)
	loader.binder.travel(1)
	cobalt = controls._people["c"]
	controls.walk.body.global_position = cobalt.approach
	eye.look_at(cobalt.bounds.get_center())
	root.push_input(_chord(KEY_TAB))
	_check_jump("e")
	root.push_input(_chord(KEY_TAB, true))
	_check_jump("c")
	root.push_input(_chord(KEY_TAB, true))
	check(loader.binder.current_floor == 1, "backtracking past origin stays on floor 1")
	if loader.binder.current_floor == 1:
		_check_jump("a")
	# Symmetric reverse: backtracking forward past origin also finishes the room before crossing floors.
	loader.binder.travel(2)
	loader.binder.travel(1)
	cobalt = controls._people["c"]
	controls.walk.body.global_position = cobalt.approach
	eye.look_at(cobalt.bounds.get_center())
	root.push_input(_chord(KEY_TAB, true))
	_check_jump("a")
	root.push_input(_chord(KEY_TAB))
	_check_jump("c")
	root.push_input(_chord(KEY_TAB))
	check(loader.binder.current_floor == 1, "backtracking forward past origin stays on floor 1")
	if loader.binder.current_floor == 1:
		_check_jump("e")

	# If the destination agent changes during a cross-floor hop's fade, the hop cancels cleanly.
	controls._jump_to("e")
	session.reduced_motion = false
	root.push_input(_chord(KEY_TAB))
	check(controls._fade.visible, "the cross-floor hop is pending")
	session.mirror.agents["b"]["terminalId"] = "replaced"
	controls.advance(0.5)
	check(loader.binder.current_floor == 1 and not controls._fade.visible,
		"a stale target cancels the cross-floor hop cleanly")
	session.mirror.agents["b"]["terminalId"] = "t2"
	session.reduced_motion = true

	# Seated at a live terminal: Ctrl+Tab and Ctrl+Shift+Tab reach the terminal instead of hopping.
	loader.binder.travel(2)
	controls._goal = controls._people["b"]
	controls.pointer.select(controls._goal)
	controls._arrived()
	peer.received.emit({"type":"terminal.state", "agent_key":"b", "ready":true, "input_id":"grant"})
	peer.frames.clear()
	root.push_input(_chord(KEY_TAB))
	root.push_input(_chord(KEY_TAB, true))
	check(controls.walk.seated and session.focused_agent_key == "b" and loader.binder.current_floor == 2,
		"seated Ctrl+Tab never hops away")
	check(peer.frames == [
		{"v":1, "type":"terminal.key", "agent_key":"b", "input_id":"grant",
			"key":"Tab", "text":"", "shift":false, "ctrl":true, "alt":false},
		{"v":1, "type":"terminal.key", "agent_key":"b", "input_id":"grant",
			"key":"Tab", "text":"", "shift":true, "ctrl":true, "alt":false},
	], "seated Ctrl+Tab and Ctrl+Shift+Tab forward to the terminal")

	# An empty middle floor hops forward to the next occupied floor and backward to the previous one.
	var three_floors := {
		"a":roster["a"],
		"away2":{"key":"away2", "label":"IdleTwo", "machineId":"m2", "workspaceId":"w2", "workspaceLabel":"Orchard",
			"paneId":"p2", "terminalId":"t2", "agentKind":"pi", "freshness":"away"},
		"d":{"key":"d", "label":"Delta", "machineId":"m3", "workspaceId":"w3", "workspaceLabel":"Summit",
			"paneId":"p4", "terminalId":"t4", "agentKind":"pi", "freshness":"live"},
		"f":{"key":"f", "label":"Fern", "machineId":"m3", "workspaceId":"w3", "workspaceLabel":"Summit",
			"paneId":"p6", "terminalId":"t6", "agentKind":"pi", "freshness":"live"},
	}
	session.mirror.apply({"type":"world.snapshot", "rev":2,
		"machines":{"m1":{"name":"Sky", "state":"connected", "freshness":"live", "drive":true},
			"m2":{"name":"West", "state":"connected", "freshness":"live", "drive":true},
			"m3":{"name":"North", "state":"connected", "freshness":"live", "drive":true}},
		"agents":three_floors})
	controls._cancel()
	# First hop to floor 3 so _last_hop_key points to floor 3 ("d").
	controls._jump_to("d")
	check(loader.binder.current_floor == 3 and controls._last_hop_key == "d", "landed on floor 3")
	# Open overview, switch to empty floor 2, pick a vacant desk to move there, then close hire.
	root.push_input(_chord(KEY_O, true))
	root.push_input(_chord(KEY_2, false, false))
	var vacant_num: int = controls._vacancies.keys()[0]
	controls._overview_desk(vacant_num)
	controls.hire.close()
	check(loader.binder.current_floor == 2, "overview landed on empty floor 2")
	root.push_input(_chord(KEY_TAB))
	check(loader.binder.current_floor == 3, "Ctrl+Tab from empty floor 2 jumps to floor 3")
	if loader.binder.current_floor == 3:
		_check_jump("d")
	loader.binder.travel(2)
	root.push_input(_chord(KEY_TAB, true))
	check(loader.binder.current_floor == 1, "Ctrl+Shift+Tab from empty floor 2 jumps to floor 1")
	if loader.binder.current_floor == 1:
		_check_jump("a")
	# Cycling forward from floor 1 skips empty floor 2 cleanly.
	root.push_input(_chord(KEY_TAB))
	check(loader.binder.current_floor == 3, "Ctrl+Tab skips empty floor 2")
	if loader.binder.current_floor == 3:
		_check_jump("d")
	root.push_input(_chord(KEY_TAB))
	if loader.binder.current_floor == 3:
		_check_jump("f")
	root.push_input(_chord(KEY_TAB))
	check(loader.binder.current_floor == 1, "Ctrl+Tab wraps from floor 3 back to floor 1")
	if loader.binder.current_floor == 1:
		_check_jump("a")

	# When no floor has a live lead, both shortcuts stay put and show No live agents.
	session.mirror.apply({"type":"world.snapshot", "rev":3,
		"machines":{"m2":{"name":"West", "state":"connected", "freshness":"live", "drive":true}},
		"agents":{"away2":three_floors["away2"]}})
	var caption := controls.feedback._caption
	var position := controls.walk.body.global_position
	for reverse: bool in [false, true]:
		caption.text = ""
		caption.hide()
		root.push_input(_chord(KEY_TAB, reverse))
		check(loader.binder.current_floor == 1 and controls.walk.body.global_position == position,
			"the shortcut leaves you in place when no floor has live agents")
		check(caption.visible and "No live agents" in caption.text, "an empty office shows No live agents")

	# Verify single-lead on another floor jumps there, then in-place Ctrl+Tab is a no-op.
	session.mirror.apply({"type":"world.snapshot", "rev":4,
		"machines":{"m1":{"name":"Sky", "state":"connected", "freshness":"live", "drive":true},
			"m2":{"name":"West", "state":"connected", "freshness":"live", "drive":true}},
		"agents":{"away":roster["away"], "b":roster["b"]}})
	loader.binder.travel(1)
	root.push_input(_chord(KEY_TAB))
	check(loader.binder.current_floor == 2, "single live lead on another floor still jumps there")
	if loader.binder.current_floor == 2:
		_check_jump("b")
	session.reduced_motion = false
	root.push_input(_chord(KEY_TAB))
	check(not controls._fade.visible and controls._people.has("b") and controls._action_target() == controls._people["b"],
		"already standing at the only live lead does not re-fade")

	controls.free()
	NavigationServer3D.free_rid(map)
	card.free()
	loader.free()
	root.size = saved_size
	session.reduced_motion = saved_reduced
	session.link = saved_link
	session.mirror = saved_mirror
	session.mirror.apply({"type":"world.snapshot", "rev":session.mirror.rev + 1, "machines":{}, "agents":{}})


func test_tab_and_ctrl_tab_start_in_the_room_you_stand_in() -> void:
	var root := (Engine.get_main_loop() as SceneTree).root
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
	loader.binder.seating.configure("")
	controls = Desktop.new()
	loader.world.add_child(controls)
	controls.setup(loader.world, loader.user, card, loader.binder)
	controls.set_physics_process(false)
	var map := _navigation_map()
	var agents := {}
	for i in 8:
		var key := "k%02d" % i
		var ws := "w0" if i < 4 else "w1"
		agents[key] = {"key":key, "label":key, "machineId":"m1", "workspaceId":ws, "workspaceLabel":"W",
			"paneId":key, "terminalId":key, "agentKind":"pi", "freshness":"live"}
	agents["f2_0"] = {"key":"f2_0", "label":"f2_0", "machineId":"m2", "workspaceId":"w2", "workspaceLabel":"W2",
		"paneId":"f2_0", "terminalId":"f2_0", "agentKind":"pi", "freshness":"live"}
	agents["f2_1"] = {"key":"f2_1", "label":"f2_1", "machineId":"m2", "workspaceId":"w2", "workspaceLabel":"W2",
		"paneId":"f2_1", "terminalId":"f2_1", "agentKind":"pi", "freshness":"live"}
	var machines := {"m1":{"name":"Sky", "state":"connected", "freshness":"live", "drive":true},
		"m2":{"name":"West", "state":"connected", "freshness":"live", "drive":true}}
	session.mirror.apply({"type":"world.snapshot", "rev":session.mirror.rev + 1, "machines":machines, "agents":agents.duplicate(true)})
	for i in range(8, 12):
		var key := "k%02d" % i
		agents[key] = {"key":key, "label":key, "machineId":"m1", "workspaceId":"w0", "workspaceLabel":"W",
			"paneId":key, "terminalId":key, "agentKind":"pi", "freshness":"live"}
	session.mirror.apply({"type":"world.snapshot", "rev":session.mirror.rev + 1, "machines":machines, "agents":agents})
	for _i in 240:
		controls.advance(1.0 / 60.0)
	check(loader.binder.floors.size() == 2, "two floors ready for room-first test")
	var stations := loader.binder.stations
	for i in stations.size():
		var spot := stations[i].desk.to_global(Vector3.BACK * 1.5)
		check(_room_at(spot) == floori(i / 4.0), "desk %d is reached from its own room" % (i + 1))
	check(_room_at(Vector3.ZERO) == -1 and _room_at(Vector3(-7.5, 0, 5)) == -1, "lobby and gallery are no room")

	# Stand in the glass studio (room 1), looking through its wall at a team room lead (room 0).
	var eye := controls.walk.eye
	var other := controls._people[stations[0].key]
	controls.walk.body.global_position = Vector3(-4.2, 0, -1.2)
	eye.look_at(other.bounds.get_center())
	check(controls._hit(-eye.global_basis.z) == other or controls.pointer.hit(eye.global_position, -eye.global_basis.z, true) == other,
		"the other room's lead is under the reticle")
	var tab := _chord(KEY_TAB, false, false)
	var seen: Array[String] = []
	for _i in 4:
		root.push_input(tab)
		seen.append(controls.pointer.current.key)
		check(controls.pointer.current.room == 1 and seen.count(seen[-1]) == 1, "Tab covers this room first")
	root.push_input(tab)
	check(controls.pointer.current.room != 1 and loader.binder.current_floor == 1, "then Tab leaves the room on this floor")
	controls._cancel()
	controls.pointer.select(null)

	# A hop made in another room is forgotten after walking away from it.
	controls._last_hop_key = other.key
	eye.look_at(other.bounds.get_center())
	for i in 5:
		root.push_input(_chord(KEY_TAB))
		check(loader.binder.current_floor == 1 and (controls._people[controls._last_hop_key].room == 1) == (i < 4),
			"Ctrl+Tab hop %d" % (i + 1))

	# Turning back right after a fresh Ctrl+Tab stays in the room first before leaving.
	loader.binder.travel(2)
	loader.binder.travel(1)
	controls.walk.body.global_position = Vector3(-4.2, 0, -1.2)
	eye.look_at(eye.global_position + Vector3.UP + Vector3.FORWARD)
	root.push_input(_chord(KEY_TAB))
	var first_key := controls._last_hop_key
	check(controls._people[first_key].room == 1, "fresh Ctrl+Tab lands in room 1")
	root.push_input(_chord(KEY_TAB, true))
	check(loader.binder.current_floor == 1 and controls._people[controls._last_hop_key].room == 1
		and controls._last_hop_key != first_key, "turning back immediately stays in room 1")

	# Starting in room 0 (w0): finishes room 0, then room 2 (same workspace w0), then room 1, then floor 2.
	loader.binder.travel(2)
	loader.binder.travel(1)
	var room0_keys: Array[String] = []
	var room1_keys: Array[String] = []
	var room2_keys: Array[String] = []
	for i in 4:
		room0_keys.append(stations[i].key)
		room1_keys.append(stations[i + 4].key)
		room2_keys.append(stations[i + 8].key)
	controls._jump_to(room0_keys[0])
	var order: Array[String] = [controls._last_hop_key]
	for _i in 13:
		root.push_input(_chord(KEY_TAB))
		order.append(controls._last_hop_key)
	check(order.slice(0, 4) == room0_keys, "Ctrl+Tab covers room 0 first")
	check(order.slice(4, 8) == room2_keys, "then same workspace's other room on this floor")
	check(order.slice(8, 12) == room1_keys, "then the rest of this floor")
	check(order.slice(12, 14) == ["f2_0", "f2_1"], "then continues onto floor 2")
	root.push_input(_chord(KEY_TAB))
	check(loader.binder.current_floor == 1 and controls._last_hop_key == room0_keys[0],
		"then wraps back to the first lead on floor 1")

	controls.free()
	NavigationServer3D.free_rid(map)
	card.free()
	loader.free()
	session.reduced_motion = saved_reduced
	session.link = saved_link
	session.mirror = saved_mirror
	session.mirror.apply({"type":"world.snapshot", "rev":session.mirror.rev + 1, "machines":{}, "agents":{}})


func _room_at(point: Vector3) -> int:
	return controls.walk.floor_plan.room_at(point)


func test_ctrl_shift_e_shows_all_caught_up_and_no_other_alerts_captions() -> void:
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
	var roster := {
		"a":{"key":"a", "label":"Atlas", "machineId":"m1", "workspaceId":"w1", "workspaceLabel":"Garden",
			"paneId":"p1", "terminalId":"t1", "agentKind":"pi", "freshness":"live", "attention":"idle",
			"previewStamp":"stamp-a", "capabilities":{"reply_final":true}},
	}
	peer.receive({"v":1, "type":"world.snapshot", "rev":1,
		"machines":{"m1":{"name":"Sky", "state":"connected", "freshness":"live", "drive":true}},
		"agents":roster})
	peer.receive({"v":1, "type":"link.state", "state":"connected"})
	for _i in 240:
		controls.advance(1.0 / 60.0)
	var caption := controls.feedback._caption
	caption.text = ""
	caption.hide()

	root.push_input(_chord(KEY_E, true))
	check(caption.visible and "All caught up" in caption.text, "empty alert queue shows All caught up")

	# When seated at the only agent with a live alert, Ctrl+Shift+E reports No other alerts.
	controls._goal = controls._people["a"]
	controls.pointer.select(controls._goal)
	controls._arrived()
	var row_a: Dictionary = roster["a"]
	peer.receive({"v":1, "type":"world.patch", "baseRev":1, "rev":2,
		"ops":[{"op":"put", "collection":"agents", "key":"a",
			"value":row_a.merged({"attention":"blocked", "needsYou":true}, true)}]})
	caption.text = ""
	caption.hide()
	root.push_input(_chord(KEY_E, true))
	check(caption.visible and "No other alerts" in caption.text, "seated on the only alert shows No other alerts")

	# A finish waiting on its reply preview suppresses All caught up.
	controls._cancel()
	peer.receive({"v":1, "type":"world.patch", "baseRev":2, "rev":3,
		"ops":[{"op":"put", "collection":"agents", "key":"a",
			"value":row_a.merged({"attention":"done", "needsYou":false,
				"finish":{"pc":"m1", "pane":"p1", "epoch":"e", "id":1}, "finishSeen":false,
				"capabilities":{"reply_final":true}}, true)}]})
	check(controls.notice.next_target().is_empty() and controls.notice.has_pending_alert(),
		"unpresented finish preview is held from next_target but tracked as pending")
	caption.text = ""
	caption.hide()
	root.push_input(_chord(KEY_E, true))
	check(not caption.visible and caption.text.is_empty(),
		"pending finish preview suppresses All caught up")

	# Before the host reports connected (slow startup), suppress empty-roster and empty-alert captions.
	peer.receive({"v":1, "type":"world.snapshot", "rev":4, "machines":{}, "agents":{}})
	peer.host_state = ""
	caption.text = ""
	caption.hide()
	root.push_input(_chord(KEY_E, true))
	root.push_input(_chord(KEY_TAB))
	check(not caption.visible and caption.text.is_empty(),
		"startup before host connected suppresses All caught up and No live agents")

	# Disconnected link suppresses the empty-alert caption.
	peer.receive({"v":1, "type":"link.state", "state":"reconnecting"})
	caption.text = ""
	caption.hide()
	root.push_input(_chord(KEY_E, true))
	check(not caption.visible and caption.text.is_empty(), "disconnected link shows no All caught up caption")

	controls.free()
	card.free()
	loader.free()
	root.size = saved_size
	session.reduced_motion = saved_reduced
	session.link = saved_link
	session.mirror = saved_mirror
	session.mirror.apply({"type":"world.snapshot", "rev":session.mirror.rev + 1, "machines":{}, "agents":{}})
