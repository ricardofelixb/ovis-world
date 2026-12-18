extends "res://tests/case.gd"

const Binder = preload("res://core/presentation/desk_binder.gd")
const SessionState = preload("res://core/session.gd")
const Room = preload("res://worlds/meridian/meridian.tscn")


func test_glass_tracks_the_seated_team_and_status_clock() -> void:
	var session := SessionState.new()
	var room := Room.instantiate() as Node3D
	(Engine.get_main_loop() as SceneTree).root.add_child(room)
	var binder := Binder.new()
	room.add_child(binder)
	binder.mount(session, room, "")
	var now := roundi(Time.get_unix_time_from_system() * 1000)
	var a := {"key":"lead", "label":"Terminal", "agentKind":"codex", "attention":"working",
		"machineId":"pc-id", "workspaceId":"private", "workspaceLabel":"Garden", "changedAt":now - 75000}
	var rows := {"lead":a, "peer":a.merged({"key":"peer", "label":"Linden"}, true)}
	for parent: String in ["lead", "child", "peer"]:
		var key := "child" if parent == "lead" else parent + "-helper"
		rows[key] = {"key":key, "machineId":"pc-id", "parentKey":parent, "helper":true, "attention":"working"}
	var snapshot := {"type":"world.snapshot", "rev":1, "agents":rows, "machines":{"pc-id":{"name":"Studio"}}}
	session.mirror.apply(snapshot)
	var view := binder.desk_for_agent("lead").get_node("Terminal") as SubViewport
	var glass := view.get_node("Idle")
	check([glass.get("agent_name"), glass.get("status")] == ["CODEX", "WORKING"], "identify generic terminals")
	check([glass.get("project"), glass.get("machine"), glass.get("address")] == ["GARDEN", "STUDIO", "F01 / D01"], "place")
	check([glass.get("active"), glass.get("age")] == [2, "1m"], "include nested helpers, not peers")
	check(glass.get_child_count() == 0, "one card without a second footer")
	if check_clock(glass):
		view.render_target_update_mode = SubViewport.UPDATE_DISABLED
		glass.call("refresh_age", now + 5000)
		check(view.render_target_update_mode == SubViewport.UPDATE_DISABLED, "same minute needs no paint")
		glass.call("refresh_age", now + 60000)
		check(str(glass.get("age")) == "2m" and view.render_target_update_mode == SubViewport.UPDATE_ONCE, "age without new frames")
	rows.child.attention = "idle"
	a.pendingPrompt = true
	a.changedAt = now + 60000
	session.mirror.apply(snapshot)
	check([glass.get("alert"), glass.get("active"), glass.get("age")] == ["APPROVAL PENDING", 1, ""], "no future age")
	a.pendingPrompt = false
	a.needsYou = true
	a.label = "Fern"
	a.erase("changedAt")
	session.mirror.apply(snapshot)
	check([glass.get("alert"), glass.get("agent_name"), glass.get("age")] == ["NEEDS INPUT", "FERN", ""], "named agent, no time")
	a.label = "/private/path"
	a.agentKind = null
	a.workspaceLabel = a.workspaceId
	a.changedAt = 1
	snapshot.machines = {}
	session.mirror.apply(snapshot)
	check([glass.get("agent_name"), glass.get("machine"), glass.get("project"), glass.get("age")] == ["AGENT", "MACHINE", "WORKSPACE", ""], "safe fallbacks")
	snapshot.needsSnapshot = true
	session.mirror.apply(snapshot)
	check([glass.get("status"), glass.get("alert"), glass.get("active")] == ["RECONNECTING", "", 0], "no stale claims")
	snapshot.needsSnapshot = false
	rows.clear()
	session.mirror.apply(snapshot)
	check([glass.get("agent_name"), glass.get("status"), glass.get("age")] == ["VACANT", "", ""], "clear occupant")
	room.free()
	session.free()


func check_clock(glass: Node) -> bool:
	check(glass.has_method("refresh_age"), "clock can advance independently of snapshots")
	return glass.has_method("refresh_age")


func test_project_rooms_restore_by_key_without_watching() -> void:
	var path := "user://test-%s.json" % OS.get_process_id()
	var agents := {}
	for i in 13:
		var pc := "east" if i < 8 else "west"
		var key := "conv:%s:%02d" % [pc, i]
		agents[key] = {"key":key, "machineId":pc, "label":"Desk %d" % i, "workspaceId":"private%d" % floori(i / 4.0),
			"workspaceLabel":"Project %d" % floori(i / 4.0), "attention":"working"}
	# The first terminal may be unconfirmed while its neighbour names the project.
	var unnamed: Dictionary = agents["conv:east:00"]
	unnamed.erase("workspaceLabel")
	var key := "conv:east:01"
	agents.h = {"key":"h", "helper":true, "machineId":"east", "parentKey":key}
	for restart: bool in [false, true]:
		var session := SessionState.new()
		var room := Room.instantiate() as Node3D
		preload("res://worlds/meridian/desk/hero_desk.gd").mount(room)
		(Engine.get_main_loop() as SceneTree).root.add_child(room)
		var binder := Binder.new()
		room.add_child(binder)
		binder.mount(session, room, path)
		agents[key].paneId = "new" if restart else "old"
		session.mirror.apply({"type":"world.snapshot", "rev":1, "agents":agents, "machines":{}})
		check(room.find_children("HeroDesk*", "Node3D", true, false).size() == 12, "one complete desk per station")
		check(not binder.has_method("bind") and not binder.board.has_signal("called"), "no manual assignment")
		var second := room.get_node("desk_slot_02/HeroDesk")
		check(binder.desk_for_agent(key) == second and binder.desk_for_agent("h") == second, "restore team by key, not pane")
		check(binder.desk_for_agent("conv:west:12") == null, "hide other floors")
		for n in 3:
			var sign := room.get_node("room_sign_%d" % (n + 1)) as Label3D
			check("PROJECT %d" % n in sign.text.to_upper() and not "PRIVATE" in sign.text, "project per room")
			check(sign.scale.is_equal_approx(Vector3.ONE), "fitting the title must not shrink the sign or its address")
			check(ThemeDB.fallback_font.get_string_size(sign.text, HORIZONTAL_ALIGNMENT_LEFT, -1, sign.font_size).x * sign.pixel_size < 2.4, "title inside rim")
		check(str(second.get_node("Terminal/Idle").get("project")) == "PROJECT 0", "project on idle glass")
		binder.travel(2)
		check(binder.desk_for_agent("conv:west:12") != null and binder.desk_for_agent(key) == null, "reuse only active floor")
		check(second.get_node("seat_mascot").get_child_count() == 0, "vacant seats have no sheep")
		check((second.get_node("nameplate/Inscription") as Label3D).text == "Vacant", "placard follows cues")
		binder.board.activate()
		check(session.focused_agent_key.is_empty(), "boarding, paging and restart never start a watch")
		room.free()
		session.free()
	DirAccess.remove_absolute(path)
