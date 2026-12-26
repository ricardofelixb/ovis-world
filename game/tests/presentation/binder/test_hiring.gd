extends "res://tests/case.gd"

const Binder = preload("res://core/presentation/desk_binder.gd")
const SessionState = preload("res://core/session.gd")
const Meridian = preload("res://worlds/meridian/meridian.tscn")
const MACHINE := {"state":"connected", "freshness":"live", "drive":true}
const STARTED := {"v":1, "type":"hire.result", "id":"request", "status":"started",
	"machine_id":"pc", "workspace_id":"garden", "pane_id":"pane", "kind":"pi"}
const LEAD := {"key":"conv:pc:new", "machineId":"pc", "workspaceId":"garden", "paneId":"pane",
	"terminalId":"terminal", "agentKind":"pi", "freshness":"live"}


class Peer extends "res://core/link/link.gd":
	var frames: Array[Dictionary] = []
	func send(frame: Dictionary) -> void:
		if frame.type == "prs.watch":
			return # The room's own board, not a player action.
		frames.append(frame)


func _mount(session: SessionState, scene := Meridian) -> Binder:
	var room := scene.instantiate() as Node3D
	(Engine.get_main_loop() as SceneTree).root.add_child(room)
	room.add_child(session)
	if session.link is not Peer:
		session.link = Peer.new()
		session.link.mirror = session.mirror
	session.link.state = SessionState.Link.State.READY
	session.link.host_state = "connected"
	var binder := Binder.new()
	room.add_child(binder)
	binder.mount(session, room, "")
	return binder


func _snapshot(session: SessionState, agents: Dictionary, machines := {"pc":MACHINE}) -> void:
	session.mirror.apply({"type":"world.snapshot", "rev":session.mirror.rev + 1, "agents":agents, "machines":machines})


func test_vacancy_requires_a_physical_desk_and_live_drive_for_its_room() -> void:
	var session := SessionState.new()
	var binder := _mount(session)
	_snapshot(session, {}, {})
	check(binder.vacancy(1, 1).is_empty(), "unowned building")
	var rows := {LEAD.key:LEAD}
	for change: Dictionary in [{"drive":false}, {"state":"offline"}, {"freshness":"stale"}]:
		var pc := MACHINE.merged(change, true)
		_snapshot(session, rows, {"pc":pc})
		check(binder.vacancy(1, 5).is_empty(), "empty room still needs a live drive")
		_snapshot(session, rows, {"pc":pc, "other":MACHINE})
		check(binder.vacancy(1, 2).is_empty(), "another machine cannot authorize this project")
		check(binder.vacancy(1, 12).is_empty(), "another machine cannot authorize an empty room either")
		check(binder.vacancy(2, 12) == {"machine_id":"other", "workspace_id":""}, "idle machine gets its own floor")
	_snapshot(session, rows)
	check(binder.vacancy(1, 4) == {"machine_id":"pc", "workspace_id":"garden"}, "project ids, not labels")
	for place: Vector2i in [Vector2i(1, 1), Vector2i(1, 0), Vector2i(1, 13), Vector2i(0, 2), Vector2i(2, 2)]:
		check(binder.vacancy(place.x, place.y).is_empty(), "occupied or nonexistent desk")
	_snapshot(session, {LEAD.key:LEAD.merged({"workspaceId":""}, true)})
	check(binder.vacancy(1, 2).is_empty(), "unknown workspace is not a wholly empty room")
	session.link.state = SessionState.Link.State.STOPPED
	check(binder.vacancy(1, 5).is_empty(), "no link")
	session.link.state = SessionState.Link.State.READY
	session.link.receive({"v":1, "type":"link.state", "state":"reconnecting"})
	check(binder.vacancy(1, 5).is_empty(), "host lost")
	session.link.receive({"v":1, "type":"link.state", "state":"connected"})
	session.mirror.apply({"type":"world.patch", "rev":999})
	check(binder.vacancy(1, 5).is_empty(), "snapshot gap")
	binder.get_parent().free()
	session = SessionState.new()
	binder = _mount(session, preload("res://worlds/testbench/testbench.tscn"))
	_snapshot(session, {})
	check(binder.vacancy(1, 1).is_empty(), "testbench has no physical Meridian desks")
	binder.get_parent().free()


func test_drive_machine_and_floor_metadata_follow_live_drive_access() -> void:
	var session := SessionState.new()
	var binder := _mount(session)
	var full := {}
	for i in 12:
		var key := "a%02d" % i
		full[key] = LEAD.merged({"key":key, "workspaceId":"w%d" % (i / 4), "paneId":key, "terminalId":key}, true)
	_snapshot(session, full, {"pc":MACHINE, "watch":MACHINE.merged({"drive":false}, true)})
	check(binder.vacancy(1, 1).is_empty(), "floor 1 has no vacant desk")
	check(binder.drive_machine(1) == "pc" and binder.can_drive_machine("pc"), "full floor still reports drive machine")
	check(binder.floors[0].can_drive and binder.floors[0].machine_id == "pc", "floor entry carries drive capability")
	check(binder.drive_machine(2).is_empty() and not binder.can_drive_machine("watch"), "watch-only floor is not driveable")
	check(not binder.floors[1].can_drive and binder.floors[1].machine_id == "watch", "watch floor entry marks can_drive false")
	session.link.receive({"v":1, "type":"link.state", "state":"reconnecting"})
	check(binder.drive_machine(1).is_empty() and not binder.can_drive_machine("pc"), "reconnecting link revokes drive")
	check(not binder.floors[0].can_drive, "floor metadata updates on link loss")
	binder.get_parent().free()


func test_machine_only_refresh_and_receipts_on_empty_floors() -> void:
	var session := SessionState.new()
	var binder := _mount(session)
	_snapshot(session, {})
	_snapshot(session, {}, {"pc":MACHINE, "other":MACHINE})
	binder.travel(2)
	check(binder.current_floor == 2 and binder.vacancy(2, 8) == {"machine_id":"other", "workspace_id":""}, "reach new idle machine")
	binder.place_hire(2, 8, STARTED)
	check(binder._hire == null, "no pending placement on the wrong machine")
	_snapshot(session, {LEAD.key:LEAD}, {"pc":MACHINE, "other":MACHINE})
	binder.place_hire(2, 8, STARTED)
	check(binder.seating.location(LEAD.key) == Vector2i(1, 1), "wrong-machine result cannot move a lead")
	var remote := LEAD.merged({"key":"remote", "machineId":"other"}, true)
	_snapshot(session, {LEAD.key:LEAD, "remote":remote}, {"pc":MACHINE, "other":MACHINE})
	var address: Vector2i = binder.board._locations.remote
	check(address == Vector2i(2, 1), "directory uses the new machine's floor")
	_snapshot(session, {}, {"pc":MACHINE})
	check(binder.current_floor == 1, "retired floor clamps travel")
	binder.place_hire(1, 8, STARTED)
	_snapshot(session, {}, {"replacement":MACHINE})
	_snapshot(session, {LEAD.key:LEAD})
	check(binder.seating.location(LEAD.key) != Vector2i(1, 8), "replacement revokes pending placement permanently")
	binder.get_parent().free()


func test_only_the_started_lead_gets_the_vacancy_in_either_arrival_order() -> void:
	for roster_first: bool in [false, true]:
		var session := SessionState.new()
		var peer := Peer.new()
		peer.mirror = session.mirror
		session.link = peer
		var binder := _mount(session)
		var rows := {"incumbent":LEAD.merged({"key":"incumbent", "paneId":"old"}, true)}
		_snapshot(session, rows)
		var desk := 4 if roster_first else 2
		if not roster_first:
			binder.place_hire(1, desk, STARTED)
			check(binder.stations[1].key == "" and session.mirror.agents == rows, "no invented lead")
		rows["a"] = LEAD.merged({"key":"a", "paneId":"different"}, true)
		rows[LEAD.key] = LEAD
		rows["helper"] = {"key":"helper", "machineId":"pc", "parentKey":LEAD.key, "helper":true}
		_snapshot(session, rows)
		if roster_first:
			check(binder.stations[2].key == LEAD.key, "ordinary allocation before receipt")
			var camera := Camera3D.new()
			binder.add_child(camera)
			camera.make_current()
			camera.global_position = binder.stations[2].desk.global_position
			session.focus(LEAD.key)
			check(session.focused_agent_key == LEAD.key, "watching the automatic seat")
			binder.place_hire(1, desk, STARTED)
			check(binder.stations[2].key.is_empty(), "release the automatic seat")
			check(peer.frames.size() == 2 and peer.frames.back().agent_key == null, "revoke focus on move")
		else:
			check(peer.frames.is_empty(), "no unsolicited watches")
		check(binder.stations[desk - 1].key == LEAD.key, "honor requested desk on refresh")
		check(binder.seating.location("helper") == Vector2i(1, desk), "helper follows its lead")
		check(binder.stations[0].key == "incumbent" and binder.stations[2 if not roster_first else 1].key == "a", "stable peers")
		check(session.focused_agent_key.is_empty(), "placement does not select a terminal")
		var address: Vector2i = binder.board._locations[LEAD.key]
		check(address == Vector2i(1, desk), "directory follows the move")
		binder.get_parent().free()


func test_same_pane_can_gain_a_confirmed_identity_but_not_change_terminals() -> void:
	var term := LEAD.merged({"key":"term:pc:pane", "keyKind":"term"}, true)
	var selection := LEAD.merged({"key":"selection:pc:anon", "keyKind":"conv"}, true)
	for stage: String in ["terminal", "unidentified", "replaced", "gone"]:
		var session := SessionState.new()
		var binder := _mount(session)
		_snapshot(session, {})
		binder.place_hire(1, 8, STARTED)
		if stage == "unidentified":
			_snapshot(session, {term.key:term.merged({"agentKind":null}, true)})
			check(binder.stations[7].key.is_empty(), "a shell alone is not a matching agent")
		else:
			_snapshot(session, {term.key:term})
			check(binder.stations[7].key == str(term.key), "matching live terminal")
		if stage == "gone":
			_snapshot(session, {})
		elif stage != "replaced":
			_snapshot(session, {selection.key:selection})
			check(binder.stations[7].key == str(selection.key), "anonymous selection keeps the seat")
		var lead := LEAD.merged({"terminalId":"new"}, true) if stage == "replaced" else LEAD
		_snapshot(session, {lead.key:lead, selection.key:selection.merged({"freshness":"away"}, true)})
		check((binder.stations[7].key == LEAD.key) == (stage in ["terminal", "unidentified"]), stage)
		binder.get_parent().free()


func test_unidentified_terminal_can_confirm_but_a_replacement_cannot_claim_its_preference() -> void:
	var shell := LEAD.merged({"key":"term:pc:pane", "keyKind":"term", "agentKind":null}, true)
	for replaced: bool in [false, true]:
		var session := SessionState.new()
		var binder := _mount(session)
		_snapshot(session, {shell.key:shell})
		var desk := 4 if replaced else 1
		binder.place_hire(1, desk, STARTED)
		var lead := LEAD.merged({"terminalId":"other"}, true) if replaced else LEAD
		var peer := LEAD.merged({"key":"a", "paneId":"other"}, true)
		_snapshot(session, {LEAD.key:lead, "a":peer})
		check((binder.stations[desk - 1].key == LEAD.key) != replaced, "only follow the same terminal")
		binder.get_parent().free()


func test_reject_unverified_receipts_and_conflicting_roster_rows() -> void:
	var session := SessionState.new()
	var binder := _mount(session)
	_snapshot(session, {LEAD.key:LEAD})
	for change: Dictionary in [{"type":"hire.catalog"}, {"v":2}, {"status":"denied"}, {"status":"unavailable"},
			{"status":"failed"}, {"status":"unknown"}, {"pane_id":""}, {"kind":123}, {"machine_id":"other"},
			{"workspace_id":"other"}, {"pane_id":"other"}, {"kind":"other"}]:
		binder.place_hire(1, 4, STARTED.merged(change, true))
		check(binder.stations[0].key == LEAD.key, "not a matching started result: %s" % change)
	for change: Dictionary in [{"helper":true}, {"parentKey":"missing"}, {"workspaceId":"elsewhere"},
			{"agentKind":"different"}, {"freshness":"stale"}]:
		_snapshot(session, {})
		binder.place_hire(1, 8, STARTED)
		_snapshot(session, {LEAD.key:LEAD.merged(change, true)})
		check(binder.stations[7].key.is_empty(), "not a matching live lead: %s" % change)
		_snapshot(session, {LEAD.key:LEAD})
		check(binder.stations[7].key.is_empty(), "no later reuse of a conflicting pane: %s" % change)
	binder.get_parent().free()


func test_pending_placement_is_not_a_reservation_and_cannot_survive_lost_authority() -> void:
	for event: String in ["expiry", "gap", "link", "drive", "replacement", "room", "seat"]:
		var session := SessionState.new()
		var binder := _mount(session)
		_snapshot(session, {})
		var desk := 1 if event == "seat" else 4
		binder.place_hire(1, desk, STARTED)
		match event:
			"expiry": binder._hire.expires = 0
			"gap": session.mirror.apply({"type":"world.patch", "rev":999})
			"link":
				session.link.state = SessionState.Link.State.RECONNECTING
				session.link.state = SessionState.Link.State.READY
			"drive": _snapshot(session, {}, {"pc":MACHINE.merged({"drive":false}, true), "other":MACHINE})
			"replacement": binder.place_hire(1, 7, STARTED.merged({"pane_id":"next"}, true))
			"room", "seat":
				var workspace := "elsewhere" if event == "room" else "garden"
				var peer := LEAD.merged({"key":"peer", "paneId":"other", "workspaceId":workspace}, true)
				_snapshot(session, {peer.key:peer})
				check(binder.stations[0].key == "peer", "no reservation")
				_snapshot(session, {peer.key:peer, LEAD.key:LEAD})
				check(binder.stations[0].key == "peer", "never evict a peer")
				if event == "room":
					check(binder.stations[4].key == LEAD.key, "no mixed projects")
		_snapshot(session, {LEAD.key:LEAD})
		check(binder.stations[desk - 1].key != LEAD.key, "cancel on %s" % event)
		binder.get_parent().free()


func _overflow(session: SessionState) -> Dictionary:
	var rows := {}
	for id: String in ["a", "b", "c", "d"]:
		rows[id] = LEAD.merged({"key":id, "workspaceId":id, "paneId":id, "terminalId":id}, true)
	_snapshot(session, rows)
	return rows


func test_focused_overflow_desk_waits_to_pack_until_the_user_leaves() -> void:
	var session := SessionState.new()
	var binder := _mount(session)
	var rows := _overflow(session)
	binder.travel(2)
	var camera := Camera3D.new()
	binder.add_child(camera)
	camera.make_current()
	camera.global_position = binder.stations[0].desk.global_position
	session.focus("d")
	check(session.focused_agent_key == "d", "watching the overflow desk")
	rows.erase("b")
	_snapshot(session, rows)
	check(session.focused_agent_key == "d" and session.desk_agent_key == "d", "packing never ends a visit")
	check(binder.seating.location("d") == Vector2i(2, 1) and binder.current_floor == 2, "the desk stays under the user")
	session.depart()
	check(binder.seating.location("d") == Vector2i(1, 5) and binder.floors.size() == 1, "leaving packs it down")
	check(binder.current_floor == 1 and binder.stations[4].key == "d", "follow the machine off its dropped floor")
	binder.get_parent().free()


func test_travel_from_a_held_floor_reaches_the_chosen_floor_after_it_drops() -> void:
	var session := SessionState.new()
	var binder := _mount(session)
	var rows := _overflow(session)
	rows["z"] = LEAD.merged({"key":"z", "machineId":"z", "paneId":"z"}, true)
	var machines := {"pc":MACHINE, "z":MACHINE}
	_snapshot(session, rows, machines)
	binder.travel(2)
	var camera := Camera3D.new()
	binder.add_child(camera)
	camera.make_current()
	camera.global_position = binder.stations[0].desk.global_position
	session.focus("d")
	rows.erase("b")
	_snapshot(session, rows, machines)
	check(binder.floors.size() == 3 and session.focused_agent_key == "d", "the pack is held")
	binder.travel(3)
	check(binder.floors.size() == 2 and binder.current_floor == 2 and binder.seating.floor_machine(2) == "z",
		"arrive at the chosen machine under its new number")
	binder.get_parent().free()


func test_pending_hire_survives_packing_and_ends_with_its_floor() -> void:
	for drops: bool in [false, true]:
		var session := SessionState.new()
		var binder := _mount(session)
		var rows := _overflow(session)
		if not drops:
			rows["e"] = LEAD.merged({"key":"e", "workspaceId":"e", "paneId":"e"}, true)
			_snapshot(session, rows)
		binder.place_hire(2, 12, STARTED)
		check(binder._hire != null, "waiting for the new lead")
		rows.erase("b")
		_snapshot(session, rows)
		check((binder._hire == null) == drops, "the placement lives as long as its floor")
		check(binder.floors.size() == (1 if drops else 2), "overflow packed")
		rows[LEAD.key] = LEAD
		_snapshot(session, rows)
		check(binder.seating.location(LEAD.key) == (Vector2i(2, 1) if drops else Vector2i(2, 12)), "seat the hire")
		binder.get_parent().free()


# Fill floor 1's desks and couches first so floor 2 holds desk overflow.
# Floors 3 and 4 are full.
func _four_floors(session: SessionState) -> Dictionary:
	var rows := {}
	for ids: Array in [["a0", "a1", "a2", "a3", "b0", "b1", "b2", "b3", "c0", "c1", "c2", "c3"],
			["al0", "al1", "al2", "al3", "al4", "al5", "al6"],
			["a4", "b4", "c4"], ["d0", "e0", "f0"], ["g0", "h0", "i0"]]:
		for id: String in ids:
			rows[id] = LEAD.merged({"key":id, "workspaceId":id[0], "paneId":id, "terminalId":id}, true)
		_snapshot(session, rows)
	return rows


func test_current_floor_and_pending_hire_follow_their_floor_when_a_middle_one_drops() -> void:
	var session := SessionState.new()
	var binder := _mount(session)
	var rows := _four_floors(session)
	check(binder.seating.location("a4") == Vector2i(2, 1) and binder.seating.location("g0") == Vector2i(4, 1), "four floors")
	binder.travel(3)
	binder.place_hire(3, 4, STARTED.merged({"workspace_id":"d"}, true))
	for id: String in ["a0", "b0", "c0"]:
		rows.erase(id)
	_snapshot(session, rows)
	check(binder.floors.size() == 3 and binder.seating.location("d0") == Vector2i(2, 1), "floor 2 packs away")
	check(binder.current_floor == 2 and binder.stations[0].key == "d0", "stay on the same floor under its new number")
	rows[LEAD.key] = LEAD.merged({"workspaceId":"d"}, true)
	_snapshot(session, rows)
	check(binder.seating.location(LEAD.key) == Vector2i(2, 4), "the hire keeps the chosen desk")
	binder.get_parent().free()
