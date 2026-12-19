extends "res://tests/case.gd"

const Binder = preload("res://core/presentation/desk_binder.gd")
const SessionState = preload("res://core/session.gd")
const Room = preload("res://worlds/meridian/meridian.tscn")


func test_directory_names_idle_machines_and_numbers_their_overflow_separately() -> void:
	var session := SessionState.new()
	var room := Room.instantiate() as Node3D
	(Engine.get_main_loop() as SceneTree).root.add_child(room)
	var binder := Binder.new()
	room.add_child(binder)
	binder.mount(session, room, "")
	var east := {"state":"connected", "name":"Sky"}
	var west := {"state":"connected", "name":"Orchard"}
	var agents := {}
	var snapshot := {"type":"world.snapshot", "rev":1, "agents":agents, "machines":{"east":east, "west":west}}
	session.mirror.apply(snapshot)
	check(binder.floors.size() == 2 and binder.floors[0].machine == "Sky" and binder.floors[1].machine == "Orchard", "name both idle floors")
	for entry in binder.floors:
		check(entry.rooms == PackedStringArray(["", "", ""]) and entry.part.is_empty(), "three vacancies without an overflow badge")
	for unsafe: Variant in [null, " ", "east", "/private/path", "bad\nname"]:
		east.name = unsafe
		session.mirror.apply(snapshot)
		check(binder.floors[0].machine == "Machine", "do not expose unsafe names or substitute IDs")
	east.name = "Observatory"
	session.mirror.apply(snapshot)
	check(binder.floors[0].machine == "Observatory", "follow a rename without any leads")
	binder.travel(2)
	check(binder.current_floor == 2 and binder.floors[1].machine == "Orchard", "stand on Orchard before Observatory overflows")
	for pc: String in ["east", "west"]:
		for i in 4:
			var key := "%s-%d" % [pc, i]
			agents[key] = {"key":key, "machineId":pc, "workspaceId":key, "workspaceLabel":"Project %d" % i}
	session.mirror.apply(snapshot)
	check(binder.floors.size() == 4, "both machines overflow")
	check(binder.current_floor == 3 and binder.floors[2].machine == "Orchard", "current_floor follows Orchard when Observatory overflows")
	for i in 4:
		var entry := binder.floors[i]
		check(entry.machine == ("Observatory" if i < 2 else "Orchard"), "machine floors stay grouped together")
		check(entry.part == ("1 of 2" if i % 2 == 0 else "2 of 2"), "count within each machine")
		var rooms := ["Project 0", "Project 1", "Project 2"] if i % 2 == 0 else ["Project 3", "", ""]
		check(entry.rooms == PackedStringArray(rooms), "workspaces match A, B and C on this floor")
	east.name = "east-3"
	session.mirror.apply(snapshot)
	check(binder.floors[0].machine == "Machine" and binder.floors[1].machine == "Machine", "a lead ID on overflow must not become the home floor name")
	room.free()
	session.free()


func test_room_sign_tracks_only_the_current_workspace() -> void:
	var session := SessionState.new()
	var room := Room.instantiate() as Node3D
	(Engine.get_main_loop() as SceneTree).root.add_child(room)
	var binder := Binder.new()
	room.add_child(binder)
	binder.mount(session, room, "")
	var sign := room.get_node("room_sign_1") as Label3D
	var glass := binder.stations[0].screen
	var lead := {"key":"lead", "machineId":"pc-id", "workspaceId":"private", "workspaceLabel":"North Star"}
	var snapshot := {"type":"world.snapshot", "rev":1, "agents":{"lead":lead}, "machines":{"pc-id":{"name":"Sky"}}}
	session.mirror.apply(snapshot)
	check(sign.text == "North Star", "only the workspace name on the sign")
	check(binder.floors[0].machine == "Sky" and binder.floors[0].rooms == PackedStringArray(["North Star", "", ""]), "one machine above the rooms")
	check([glass.project, glass.machine] == ["NORTH STAR", "SKY"], "desk keeps machine name")
	var size := sign.pixel_size
	lead.workspaceLabel = "WWWWWWWWWWWWWWWWWWWWWWWWWWWWWWWW0042"
	session.mirror.apply(snapshot)
	var width := ThemeDB.fallback_font.get_string_size(sign.text, HORIZONTAL_ALIGNMENT_LEFT, -1, sign.font_size).x
	check(sign.text.ends_with("0042") and width * sign.pixel_size <= 2.321 and sign.pixel_size < size, "fit wide names inside the rim")
	lead.workspaceLabel = "Garden"
	session.mirror.apply(snapshot)
	check(sign.text == "Garden" and is_equal_approx(sign.pixel_size, size), "rename restores full size")
	session.link.receive({"v":1, "type":"link.state", "state":"reconnecting"})
	check(sign.text == "Workspace" and binder.floors[0].rooms[0] == "Workspace" and binder.floors[0].machine == "Sky" and glass.project == "WORKSPACE", "hide stale workspace")
	session.link.receive({"v":1, "type":"link.state", "state":"connected"})
	check(sign.text == "Garden", "recover after reconnect")
	for label: Variant in [null, "private", "/private/path"]:
		lead.workspaceLabel = label
		session.mirror.apply(snapshot)
		check(sign.text == "Workspace", "never substitute an ID, path or machine for a missing name")
	snapshot.agents = {}
	session.mirror.apply(snapshot)
	check(sign.text == "Vacant" and binder.floors[0].rooms[0].is_empty(), "clear the last workspace")
	room.free()
	session.free()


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
	var glass := binder.stations[0].screen
	check(glass.agent_name == "CODEX" and glass.status == "WORKING", "identify generic terminals")
	var plate := binder.desk_for_agent("lead").get_node("nameplate/Inscription") as Label3D
	var fingerprint := binder.identity("lead")
	for title: String in ["Turborepo análisis", "Phase 3 CI & Secrets", "Fix terminal scaling",
			"Fix terminal and lighting pop", "Push chat dismissal fixes"]:
		a.paneName = title
		session.mirror.apply(snapshot)
		check(glass.agent_name == title.to_upper() and plate.text == title, "fit the pane name on glass and brass: " + title)
		check(binder.identity("lead") == fingerprint, "a rename is not a focus change")
	a.paneName = "Turborepo análisis and terminal scaling 0042"
	session.mirror.apply(snapshot)
	check("…" in plate.text and plate.text.ends_with("0042") and glass.agent_name == plate.text.to_upper(), "elide together")
	snapshot.needsSnapshot = true
	session.mirror.apply(snapshot)
	check(glass.agent_name == "CODEX" and plate.text == "codex", "hide last known pane while reconnecting")
	snapshot.needsSnapshot = false
	a.erase("paneName")
	session.mirror.apply(snapshot)
	check(glass.agent_name == "CODEX" and plate.text == "codex", "clear both surfaces")
	check([glass.project, glass.machine, glass.address] == ["GARDEN", "STUDIO", "F01 / D01"], "place")
	check(glass.active == 2 and glass.age == "1m", "include nested helpers, not peers")
	check(glass.get_child_count() == 0, "one card without a second footer")
	view.render_target_update_mode = SubViewport.UPDATE_DISABLED
	glass.refresh_age(now + 5000)
	check(view.render_target_update_mode == SubViewport.UPDATE_DISABLED, "same minute needs no paint")
	glass.refresh_age(now + 60000)
	check(glass.age == "2m" and view.render_target_update_mode == SubViewport.UPDATE_ONCE, "age without new frames")
	rows.child.attention = "idle"
	a.pendingPrompt = true
	session.mirror.apply(snapshot)
	check([glass.alert, glass.status, glass.age] == ["APPROVAL PENDING", "WORKING", "1m"], "approval keeps the status clock")
	a.changedAt = now + 60000
	session.mirror.apply(snapshot)
	check([glass.alert, glass.active, glass.age] == ["APPROVAL PENDING", 1, ""], "no future age")
	a.pendingPrompt = false
	a.needsYou = true
	a.label = "Fern"
	a.erase("changedAt")
	session.mirror.apply(snapshot)
	check([glass.alert, glass.agent_name, glass.age] == ["NEEDS INPUT", "FERN", ""], "named agent, no time")
	a.label = "/private/path"
	a.agentKind = null
	a.workspaceLabel = a.workspaceId
	a.changedAt = 1
	snapshot.machines = {}
	session.mirror.apply(snapshot)
	check(glass.project == "GARDEN", "skip the unsafe first label and use the neighbouring project name")
	rows.peer.workspaceLabel = "/private/path"
	session.mirror.apply(snapshot)
	check([glass.agent_name, glass.machine, glass.project, glass.age] == ["AGENT", "MACHINE", "WORKSPACE", ""], "safe fallbacks")
	snapshot.needsSnapshot = true
	session.mirror.apply(snapshot)
	check([glass.status, glass.alert, glass.active] == ["RECONNECTING", "", 0], "no stale claims")
	snapshot.needsSnapshot = false
	rows.clear()
	session.mirror.apply(snapshot)
	check([glass.agent_name, glass.status, glass.age] == ["VACANT", "", ""], "clear occupant")
	room.free()
	session.free()


func test_project_rooms_restore_by_key_without_watching() -> void:
	var path := "user://test-%s.json" % OS.get_process_id()
	var agents := {}
	for i in 13:
		var pc := "east" if i < 12 else "west"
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
			check(sign.text == "Project %d" % n, "use the named room-mate even when the first terminal is unnamed")
			check(sign.scale.is_equal_approx(Vector3.ONE), "fitting must not shrink the plaque")
		check(str(second.get_node("Terminal/Idle").get("project")) == "PROJECT 0", "project on idle glass")
		binder.travel(2)
		check((room.get_node("room_sign_1") as Label3D).text == "Project 3" and (room.get_node("room_sign_2") as Label3D).text == "Vacant", "repaint on arrival")
		check(binder.desk_for_agent("conv:west:12") != null and binder.desk_for_agent(key) == null, "reuse only active floor")
		check(second.get_node("seat_mascot").get_child_count() == 0, "vacant seats have no sheep")
		check((second.get_node("nameplate/Inscription") as Label3D).text == "Vacant", "placard follows cues")
		binder.board.activate()
		check(session.focused_agent_key.is_empty(), "boarding, paging and restart never start a watch")
		room.free()
		session.free()
	DirAccess.remove_absolute(path)


func test_binder_passes_live_helpers_and_metadata_to_idle_screen() -> void:
	var session := SessionState.new()
	var room := Room.instantiate() as Node3D
	(Engine.get_main_loop() as SceneTree).root.add_child(room)
	var binder := Binder.new()
	room.add_child(binder)
	binder.mount(session, room, "")
	var lead := {
		"key": "lead", "label": "Auth lead", "agentKind": "claude", "attention": "working", "freshness": "live",
		"machineId": "pc-id", "workspaceId": "ws", "workspaceLabel": "Garden",
		"plan": {"done": 2, "total": 4, "current": "Audit tokens"},
		"contextPercent": 54, "modelLabel": "claude-opus-4-6", "backgroundTasks": 2,
	}
	var rows := {
		"lead": lead,
		"h1": {"key": "h1", "label": "Builder", "agentRole": "implement", "machineId": "pc-id",
			"parentKey": "lead", "helper": true, "attention": "working", "freshness": "live", "snippet": "Running tests"},
		"h2": {"key": "h2", "label": "Reviewer", "agentRole": "review", "machineId": "pc-id",
			"parentKey": "lead", "helper": true, "attention": "blocked", "needsYou": true, "freshness": "live", "snippet": "Need sign-off"},
	}
	var snapshot := {"type": "world.snapshot", "rev": 1, "agents": rows, "machines": {"pc-id": {"name": "Studio"}}}
	session.mirror.apply(snapshot)
	var glass := binder.stations[0].screen
	var plan_val: Variant = glass.get("plan")
	var ctx_val: Variant = glass.get("context_percent")
	var model_val: Variant = glass.get("model_label")
	var bg_val: Variant = glass.get("background_tasks")
	var plan_dict: Dictionary = plan_val if plan_val is Dictionary else {}
	var ctx_int: int = ctx_val if ctx_val is int else -99
	var bg_int: int = bg_val if bg_val is int else -99
	check(plan_val is Dictionary and plan_dict == {"done": 2, "total": 4, "current": "Audit tokens"}, "binder forwards structured plan")
	check(ctx_int == 54 and model_val is String and str(model_val) == "claude-opus-4-6", "binder forwards context and model")
	check(bg_int == 2, "binder forwards background tasks")
	var raw_summaries: Variant = glass.get("helper_summaries")
	var summaries: Array = raw_summaries if raw_summaries is Array else []
	check(summaries.size() == 2, "binder forwards full live helper rows to idle screen")
	if summaries.size() == 2:
		var s0: Dictionary = summaries[0]
		var s1: Dictionary = summaries[1]
		check(str(s0.get("label", "")) == "Reviewer" and str(s0.get("role", "")) == "review", "urgent helper appears first")
		check(str(s1.get("label", "")) == "Builder" and str(s1.get("role", "")) == "implement", "working helper appears second")
	snapshot.needsSnapshot = true
	session.mirror.apply(snapshot)
	raw_summaries = glass.get("helper_summaries")
	plan_val = glass.get("plan")
	ctx_val = glass.get("context_percent")
	model_val = glass.get("model_label")
	summaries = raw_summaries if raw_summaries is Array else ["invalid"]
	plan_dict = plan_val if plan_val is Dictionary else {"invalid": true}
	ctx_int = ctx_val if ctx_val is int else -99
	check(summaries.is_empty() and plan_dict.is_empty() and ctx_int == -1
		and model_val is String and str(model_val) == "", "reconnect clears live feedback")
	room.free()
	session.free()
