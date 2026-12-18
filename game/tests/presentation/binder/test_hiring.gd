extends "res://tests/case.gd"

const Binder = preload("res://core/presentation/desk_binder.gd")
const SessionState = preload("res://core/session.gd")
const Meridian = preload("res://worlds/meridian/meridian.tscn")
const MACHINE := {"state":"connected", "freshness":"live", "drive":true}
const STARTED := {"v":1, "type":"hire.result", "id":"request", "status":"started",
	"machine_id":"pc", "workspace_id":"garden", "pane_id":"pane", "kind":"pi"}
const LEAD := {"key":"conv:pc:new", "machineId":"pc", "workspaceId":"garden", "paneId":"pane",
	"terminalId":"terminal", "agentKind":"pi", "freshness":"live"}


func _mount(session: SessionState, scene := Meridian) -> Binder:
	var room := scene.instantiate() as Node3D
	(Engine.get_main_loop() as SceneTree).root.add_child(room)
	room.add_child(session)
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
	var empty := {"machine_id":"", "workspace_id":""}
	var rows := {LEAD.key:LEAD}
	for change: Dictionary in [{"drive":false}, {"state":"offline"}, {"freshness":"stale"}]:
		var pc := MACHINE.merged(change, true)
		_snapshot(session, rows, {"pc":pc})
		check(binder.vacancy(1, 5).is_empty(), "empty room still needs a live drive")
		_snapshot(session, rows, {"pc":pc, "other":MACHINE})
		check(binder.vacancy(1, 2).is_empty(), "another machine cannot authorize this project")
		check(binder.vacancy(1, 12) == empty, "wholly empty room offers any eligible machine")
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


func test_only_the_started_lead_gets_the_vacancy_in_either_arrival_order() -> void:
	for roster_first: bool in [false, true]:
		var session := SessionState.new()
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
			binder.place_hire(1, desk, STARTED)
			check(binder.stations[2].key.is_empty(), "release the automatic seat")
		check(binder.stations[desk - 1].key == LEAD.key, "honor requested desk on refresh")
		check(binder.seating.location("helper") == Vector2i(1, desk), "helper follows its lead")
		check(binder.stations[0].key == "incumbent" and binder.stations[2 if not roster_first else 1].key == "a", "stable peers")
		check(session.focused_agent_key.is_empty(), "placement does not select a terminal")
		binder.get_parent().free()
