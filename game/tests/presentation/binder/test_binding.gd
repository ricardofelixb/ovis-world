extends "res://tests/case.gd"

const Binder = preload("res://core/presentation/desk_binder.gd")
const SessionState = preload("res://core/session.gd")
const Room = preload("res://worlds/meridian/meridian.tscn")
const Neon = preload("res://worlds/shared/workspace_neon.gd")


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
	var address := binder.stations[0].desk.get_node("nameplate/Status") as Label3D
	binder.travel(2)
	check(address.text.begins_with("F2"), "vacant desks also change address on arrival")
	binder.travel(1)
	check(address.text.begins_with("F1"), "return restores the vacant desk address")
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


func _check_neon(room: Node3D, number: int, title: String) -> void:
	var neon := room.get_node_or_null("Neon%d" % number) as Node3D
	check(neon != null, "Neon for room %d" % number)
	if not neon:
		return
	check(neon.visible == (not title.is_empty()), "Vacancies hide the whole sign")
	var faces := neon.find_children("*", "GeometryInstance3D", true, false)
	var washes := neon.find_children("*", "OmniLight3D", true, false)
	check(faces.size() == 1 and washes.size() == 1, "One face and wash per room, no backing or duplicates")
	if faces.size() != 1:
		return
	var face := faces[0] as MeshInstance3D
	check(face.mesh is QuadMesh and face.get_active_material(0) is ShaderMaterial, "Bare tube shader, no box or raised lettering")
	var bounds := face.global_transform * face.get_aabb()
	var bay: float = [6.75, -6.75, -23.25][number - 1]
	check(bounds.position.x > bay - 0.69 and bounds.end.x < bay + 0.69 and absf(bounds.get_center().z + 7) < 0.1,
		"Inside the room's rear pane, clear of mullions and the directory")
	var labels := neon.find_children("*", "Label", true, false)
	check(labels.size() == 1 and (labels[0] as Label).text == title, "Single live inscription: " + title)
	if title and labels.size() == 1:
		var letters := labels[0] as Label
		check(letters.get_viewport_rect().encloses(letters.get_rect()) and letters.get_visible_line_count() == letters.get_line_count(),
			"Fit every line inside the sign, including long names")
	for light: OmniLight3D in washes:
		check(light.is_visible_in_tree() == (not title.is_empty()), "No wash on an empty room")
		check(not light.shadow_enabled and light.omni_range <= 2, "Keep spill local and shadowless")


func test_room_sign_tracks_only_the_current_workspace() -> void:
	var session := SessionState.new()
	var room := Room.instantiate() as Node3D
	(Engine.get_main_loop() as SceneTree).root.add_child(room)
	var binder := Binder.new()
	room.add_child(binder)
	binder.mount(session, room, "")
	var sign := room.get_node("room_sign_1") as Label3D
	var back := sign.get_node_or_null("BackInscription") as Label3D
	check(back != null, "double-sided back inscription present")
	var glass := binder.stations[0].screen
	var lead := {"key":"lead", "machineId":"pc-id", "workspaceId":"private", "workspaceLabel":"North Star"}
	var snapshot := {"type":"world.snapshot", "rev":1, "agents":{"lead":lead}, "machines":{"pc-id":{"name":"Sky"}}}
	session.mirror.apply(snapshot)
	_check_neon(room, 1, "North Star")
	check(sign.text == "North Star", "only the workspace name on the sign")
	check(back and back.text == sign.text and is_equal_approx(back.pixel_size, sign.pixel_size), "back matches initial inscription")
	check(binder.floors[0].machine == "Sky" and binder.floors[0].rooms == PackedStringArray(["North Star", "", ""]), "one machine above the rooms")
	check(glass.text == "" and glass.lines.is_empty(), "workspace and machine names stay on the signs, not the glass")
	var size := sign.pixel_size
	lead.workspaceLabel = "WWWWWWWWWWWWWWWWWWWWWWWWWWWWWWWW0042"
	session.mirror.apply(snapshot)
	var width := ThemeDB.fallback_font.get_string_size(sign.text, HORIZONTAL_ALIGNMENT_LEFT, -1, sign.font_size).x
	_check_neon(room, 1, sign.text)
	check(sign.text.ends_with("0042") and width * sign.pixel_size <= 2.321 and sign.pixel_size < size, "fit wide names inside the rim")
	check(back and back.text == sign.text and is_equal_approx(back.pixel_size, sign.pixel_size), "back shrinks identically for long names")
	lead.workspaceLabel = "Garden"
	session.mirror.apply(snapshot)
	_check_neon(room, 1, "Garden")
	check(sign.text == "Garden" and is_equal_approx(sign.pixel_size, size), "rename restores full size")
	check(back and back.text == "Garden" and is_equal_approx(back.pixel_size, size), "back restores full size on rename")
	session.link.receive({"v":1, "type":"link.state", "state":"reconnecting"})
	_check_neon(room, 1, "Workspace")
	check(sign.text == "Workspace" and binder.floors[0].rooms[0] == "Workspace" and binder.floors[0].machine == "Sky" and glass.text == "Reconnecting", "hide stale workspace")
	check(back and back.text == "Workspace" and is_equal_approx(back.pixel_size, sign.pixel_size), "back hides stale workspace on reconnect")
	session.link.receive({"v":1, "type":"link.state", "state":"connected"})
	_check_neon(room, 1, "Garden")
	check(sign.text == "Garden", "recover after reconnect")
	check(back and back.text == "Garden" and is_equal_approx(back.pixel_size, sign.pixel_size), "back recovers after reconnect")
	for label: Variant in [null, "private", "/private/path"]:
		lead.workspaceLabel = label
		session.mirror.apply(snapshot)
		_check_neon(room, 1, "Workspace")
		check(sign.text == "Workspace", "never substitute an ID, path or machine for a missing name")
		check(back and back.text == "Workspace" and is_equal_approx(back.pixel_size, sign.pixel_size), "back keeps safe fallback")
	snapshot.agents = {}
	session.mirror.apply(snapshot)
	_check_neon(room, 1, "")
	check(sign.text == "Vacant" and binder.floors[0].rooms[0].is_empty(), "clear the last workspace")
	check(back and back.text == "Vacant" and is_equal_approx(back.pixel_size, sign.pixel_size), "back clears to Vacant")
	room.free()
	session.free()


func test_glass_leaves_names_to_the_desk_and_keeps_actionable_alerts() -> void:
	var session := SessionState.new()
	var room := Room.instantiate() as Node3D
	(Engine.get_main_loop() as SceneTree).root.add_child(room)
	var binder := Binder.new()
	room.add_child(binder)
	binder.mount(session, room, "")
	var a := {"key":"lead", "label":"Terminal", "agentKind":"codex", "attention":"working", "freshness":"live",
		"machineId":"pc-id", "workspaceId":"private", "workspaceLabel":"Garden", "changedAt":1,
		"plan":{"done":1, "total":2, "current":"Audit tokens"}}
	var rows := {"lead":a, "child":{"key":"child", "machineId":"pc-id", "parentKey":"lead", "helper":true, "attention":"working"}}
	var snapshot := {"type":"world.snapshot", "rev":1, "agents":rows, "machines":{"pc-id":{"name":"Studio"}}}
	session.mirror.apply(snapshot)
	var glass := binder.stations[0].screen
	var plate := binder.desk_for_agent("lead").get_node("nameplate/Inscription") as Label3D
	var fingerprint := binder.identity("lead")
	for title: String in ["Turborepo análisis", "Fix terminal scaling"]:
		a.paneName = title
		session.mirror.apply(snapshot)
		check(plate.text == title and title not in " ".join(glass.lines), "pane name on brass only: " + title)
		check(binder.identity("lead") == fingerprint, "a rename is not a focus change")
	check(glass.text == "Audit tokens" and glass.alert == "", "current plan, no status heading or helper count")
	var station := binder.stations[0]
	session.mirror.agents.lead.plan.current = "Review permissions"
	session.mirror.changed.emit()
	check(glass.text == "Review permissions", "an in-place plan edit updates the glass")
	session.mirror.agents.child.species = "penguin"
	session.mirror.changed.emit()
	var helper := station.team.targets()["child"] as Binder.Team.Miniature
	check(helper.species == &"penguin", "a helper edit updates its miniature without changing the lead")
	session.comfort.values.reduce_motion = true
	session.comfort.changed.emit()
	check(not helper.is_processing() and not station.cues._vapour.visible, "reduced motion reaches both seats")
	a.pendingPrompt = true
	session.mirror.apply(snapshot)
	check(glass.alert == "Approval pending", "approval stays visible")
	a.pendingPrompt = false
	a.needsYou = true
	session.mirror.apply(snapshot)
	check(glass.alert == "Needs input", "input request stays visible")
	snapshot.needsSnapshot = true
	session.mirror.apply(snapshot)
	check([glass.text, glass.alert] == ["Reconnecting", ""], "no stale claims")
	snapshot.needsSnapshot = false
	session.mirror.apply(snapshot)
	check(glass.alert == "Needs input", "reconnect restores the same lead")
	rows.clear()
	session.mirror.apply(snapshot)
	check(glass.text == "Vacant", "clear occupant")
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
		var mounts := room.find_children("*", "Node3D", true, false).filter(func(node: Node) -> bool: return node is Neon)
		check(mounts.size() == 3, "Exactly three neon mounts on the floor, counting even unnamed duplicates")
		check(not binder.has_method("bind") and not binder.board.has_signal("called"), "no manual assignment")
		var second := room.get_node("desk_slot_02/HeroDesk")
		check(binder.desk_for_agent(key) == second and binder.desk_for_agent("h") == second, "restore team by key, not pane")
		check(binder.desk_for_agent("conv:west:12") == null, "hide other floors")
		for n in 3:
			var sign := room.get_node("room_sign_%d" % (n + 1)) as Label3D
			var back := sign.get_node_or_null("BackInscription") as Label3D
			_check_neon(room, n + 1, "Project %d" % n)
			check(sign.text == "Project %d" % n, "use the named room-mate even when the first terminal is unnamed")
			check(back and back.text == sign.text and is_equal_approx(back.pixel_size, sign.pixel_size), "back matches room %d" % (n + 1))
			check(sign.scale.is_equal_approx(Vector3.ONE), "fitting must not shrink the plaque")
		binder.travel(2)
		_check_neon(room, 1, "Project 3")
		_check_neon(room, 2, "")
		_check_neon(room, 3, "")
		var sign1 := room.get_node("room_sign_1") as Label3D
		var sign2 := room.get_node("room_sign_2") as Label3D
		var back1 := sign1.get_node_or_null("BackInscription") as Label3D
		var back2 := sign2.get_node_or_null("BackInscription") as Label3D
		check(sign1.text == "Project 3" and sign2.text == "Vacant", "repaint on arrival")
		check(back1 and back1.text == "Project 3" and is_equal_approx(back1.pixel_size, sign1.pixel_size) and
			back2 and back2.text == "Vacant" and is_equal_approx(back2.pixel_size, sign2.pixel_size),
			"repaint back inscriptions on floor travel")
		check(binder.desk_for_agent("conv:west:12") != null and binder.desk_for_agent(key) == null, "reuse only active floor")
		check(second.get_node("seat_mascot").get_child_count() == 0, "vacant seats have no sheep")
		check((second.get_node("nameplate/Inscription") as Label3D).text == "Vacant", "placard follows cues")
		binder.board.activate()
		check(session.focused_agent_key.is_empty(), "boarding, paging and restart never start a watch")
		room.free()
		session.free()
	DirAccess.remove_absolute(path)
