extends "res://tests/interaction/desktop_case.gd"

const Overview = preload("res://core/interaction/office_overview.gd")
const Atmosphere = preload("res://worlds/meridian/atmosphere.gd")
const LEAKS := ["terminal.key", "terminal.wheel", "terminal.scroll"]

var root: Window
var session: SessionState
var peer: Peer
var loader: Loader
var card: Card
var _saved: Array = []


func _chord(echo := false) -> InputEventKey:
	var key := InputEventKey.new()
	key.keycode = KEY_O
	key.ctrl_pressed = true
	key.shift_pressed = true
	key.pressed = true
	key.echo = echo
	return key


func _key(code: Key, shift := false) -> InputEventKey:
	var key := InputEventKey.new()
	key.keycode = code
	key.shift_pressed = shift
	key.pressed = true
	return key


func _click(at: Vector2, button := MOUSE_BUTTON_LEFT) -> InputEventMouseButton:
	var click := InputEventMouseButton.new()
	click.button_index = button
	click.pressed = true
	click.position = at
	click.global_position = at
	return click


func _leaked() -> bool:
	for frame: Dictionary in peer.frames:
		if frame.get("type") in LEAKS:
			return true
	return false


func _world(name: StringName) -> void:
	root = (Engine.get_main_loop() as SceneTree).root
	session = root.get_node("Session") as SessionState
	_saved = [session.link, session.mirror, session.reduced_motion, root.size]
	root.size = Vector2i(1280, 720)
	peer = Peer.new()
	peer.mirror = session.mirror
	peer.state = Peer.State.READY
	peer.host_state = "connected"
	session.link = peer
	session.reduced_motion = true
	loader = Loader.new()
	root.add_child(loader)
	card = Card.new()
	card.hide()
	root.add_child(card)
	loader.switch_to(name)


func _office(world: StringName = &"meridian", extra := {}) -> void:
	_world(world)
	# The fixture puts Atlas on floor 1 regardless of saved machine order.
	loader.binder.seating.configure("")
	controls = Desktop.new()
	loader.world.add_child(controls)
	controls.setup(loader.world, loader.user, card, loader.binder)
	controls.set_physics_process(false)
	session.mirror.apply({"type":"world.snapshot", "rev":1,
		"machines":{"m1":{"name":"Sky", "state":"connected", "freshness":"live", "drive":true},
			"m2":{"name":"West", "state":"connected", "freshness":"live", "drive":true}},
		"agents":{
			"a":{"key":"a", "label":"Atlas", "machineId":"m1", "workspaceId":"w1", "workspaceLabel":"Garden",
				"paneId":"p1", "terminalId":"t1", "agentKind":"pi", "freshness":"live", "attention":"waiting", "needsYou":true},
			"c":{"key":"c", "label":"Cobalt", "machineId":"m1", "workspaceId":"w1", "workspaceLabel":"Garden",
				"paneId":"p3", "terminalId":"t3", "agentKind":"pi", "freshness":"live", "attention":"working"},
			"b":{"key":"b", "label":"Beryl", "machineId":"m2", "workspaceId":"w2", "workspaceLabel":"Orchard",
				"paneId":"p2", "terminalId":"t2", "agentKind":"pi", "freshness":"live", "attention":"working"},
		}.merged(extra)})
	for _i in 240:
		controls.advance(1.0 / 60.0)
	check(controls.lift.done and loader.binder.floors.size() == 2, "two floors ready after arrival")


func _teardown() -> void:
	if controls:
		controls.free()
	card.free()
	loader.free()
	session.link = _saved[0]
	session.mirror = _saved[1]
	session.reduced_motion = _saved[2]
	root.size = _saved[3]
	session.mirror.apply({"type":"world.snapshot", "rev":session.mirror.rev + 1, "machines":{}, "agents":{}})


func _sit(key: String) -> void:
	var place := loader.binder.seating.location(key)
	controls._goal = controls._people[key]
	controls.pointer.select(controls._goal)
	controls._arrived()
	peer.received.emit({"type":"terminal.state", "agent_key":key, "ready":true, "input_id":"grant"})
	check(controls.walk.seated and session.focused_agent_key == key and place.x == loader.binder.current_floor,
		"seated at %s" % key)


func _ceiling(name: String) -> Node3D:
	return loader.world.get_node("Studio/" + name) as Node3D


func _desk_point(number: int) -> Vector2:
	var desk := loader.binder.stations[number - 1].desk
	return controls.overview.camera.unproject_position(desk.to_global(Vector3(0, 0.78, 0)))


func test_overview_selects_seat_then_waiting_then_first_occupied_in_reading_order() -> void:
	_office()
	var desks := controls.overview.desks
	var binder := loader.binder
	var waiting := binder.seating.location("a").y
	var working := binder.seating.location("c").y
	_sit("c")
	root.push_input(_chord())
	check(desks.hover == working, "the current seat wins over a waiting desk")
	root.push_input(_key(KEY_ESCAPE))
	controls._cancel()
	root.push_input(_chord())
	check(desks.hover == waiting, "roaming starts at Needs You, ahead of hireable desks")
	var agents := session.mirror.agents.duplicate(true)
	agents.a.attention = "working"
	agents.a.needsYou = false
	var extra: Dictionary = agents.c
	agents.d = extra.merged({"key":"d", "paneId":"p4", "workspaceId":"w3"}, true)
	session.mirror.apply({"type":"world.snapshot", "rev":2, "agents":agents, "machines":session.mirror.machines})
	check(desks.hover == waiting, "roster edits preserve a still-clickable selection")
	root.push_input(_key(KEY_ESCAPE))
	root.push_input(_chord())
	check(desks.hover == binder.seating.location("d").y, "studio comes before the reading room visually")
	agents.erase("d")
	session.mirror.apply({"type":"world.snapshot", "rev":3, "agents":agents, "machines":session.mirror.machines})
	check(desks.hover == waiting, "a departed agent's newly vacant desk is not silently selected for hire")
	agents.erase("a")
	agents.erase("c")
	session.mirror.apply({"type":"world.snapshot", "rev":4, "agents":agents, "machines":session.mirror.machines})
	check(desks.hover == 10, "first hireable desk is the back left gallery desk")
	root.push_input(_key(KEY_TAB))
	check(desks.hover == 10, "Tab stays put when there are no agents")
	_teardown()


func test_labels_follow_occupied_desks_and_only_selected_vacancies_show_a_plus() -> void:
	_office()
	var agents := session.mirror.agents.duplicate(true)
	var lead: Dictionary = agents.c
	for i in 2:
		var id := "extra%d" % i
		agents[id] = lead.merged({"key":id, "paneId":id}, true)
	session.mirror.apply({"type":"world.snapshot", "rev":2, "agents":agents, "machines":session.mirror.machines})
	root.push_input(_chord())
	var view := controls.overview
	var desks := view.desks
	check(view.strip_row(1).size.x < 160, "leave room for desks at 720p")
	for mark in desks._marks:
		var anchor := _desk_point(mark.number)
		check(view.desk_at(anchor) == mark.number, "desk remains clickable")
		if mark.key.is_empty():
			check(not mark.rect.has_area(), "no floating hire targets on idle vacancies")
		else:
			check(mark.rect.end.y < anchor.y and anchor.y - mark.rect.end.y < 48, "label just above desk")
			check(view.desk_at(mark.rect.get_center()) == mark.number, "label selects its desk")
	var selected := desks._marks[0]
	var compact := desks._marks[1]
	check(selected.rect.size.y > compact.rect.size.y, "only selection shows status text")
	root.push_input(_key(KEY_LEFT))
	var vacant := desks._marks[desks.hover - 1]
	check(vacant.hire and vacant.rect.has_area() and view.desk_at(vacant.rect.get_center()) == vacant.number,
		"focused vacancy offers a clickable plus")
	check(selected.rect.size.y == compact.rect.size.y, "old selection collapses")
	root.push_input(_key(KEY_TAB))
	check(not vacant.rect.has_area(), "plus hides when selection leaves")
	_teardown()


func test_pane_names_fit_six_columns_at_both_window_sizes() -> void:
	_office()
	var agents := session.mirror.agents.duplicate(true)
	var name := "Review session persistence"
	agents.a.paneName = name
	agents.c.paneName = "Investigate flaky integration tests"
	session.mirror.apply({"type":"world.snapshot", "rev":2, "agents":agents, "machines":session.mirror.machines})
	root.push_input(_chord())
	var desks := controls.overview.desks
	for size: Vector2i in [Vector2i(1920, 1080), Vector2i(1280, 720)]:
		root.size = size
		check(desks.size == Vector2(size), "overview resized to %s" % size)
		check(desks._marks[0].label == name, "26-character pane name fits at %s" % size)
		check(desks._marks[1].label.length() >= 25 and desks._marks[1].label.ends_with("ests"),
			"longer names keep their distinguishing suffix at %s" % size)
		for mark in desks._marks:
			if not mark.rect.has_area():
				continue
			check(Rect2(Vector2.ZERO, desks.size).encloses(mark.rect), "desk %d stays on screen" % mark.number)
			for other in desks._marks:
				if other.number > mark.number:
					check(not mark.rect.intersects(other.rect), "desks %d and %d do not overlap" % [mark.number, other.number])
	_teardown()


func test_keyboard_follows_visual_columns_rails_and_strip_during_takeoff() -> void:
	_office()
	session.reduced_motion = false
	var view := controls.overview
	var binder := loader.binder
	root.push_input(_chord())
	for step: Array in [[KEY_LEFT, 5], [KEY_A, 6], [KEY_H, 9], [KEY_DOWN, 11], [KEY_J, 11],
		[KEY_D, 8], [KEY_L, 7], [KEY_UP, 5], [KEY_S, 7], [KEY_W, 5], [KEY_J, 7],
		[KEY_K, 5], [KEY_RIGHT, 1], [KEY_RIGHT, 2], [KEY_TAB, 1],
		[KEY_LEFT, 5], [KEY_LEFT, 6], [KEY_LEFT, 9], [KEY_LEFT, 10]]:
		var code: Key = step[0]
		var number: int = step[1]
		root.push_input(_key(code))
		check(view.desks.hover == number, "key %s reaches desk %d" % step)
	root.push_input(_key(KEY_LEFT))
	root.push_input(_key(KEY_DOWN))
	check(binder.current_floor == 2, "left edge enters floor strip")
	root.push_input(_key(KEY_K))
	check(binder.current_floor == 1, "strip keeps focus across floor changes")
	root.push_input(_key(KEY_S))
	root.push_input(_key(KEY_RIGHT))
	root.push_input(_key(KEY_DOWN))
	check(binder.current_floor == 2 and view.desks.hover == 3, "Right returns to the new floor's desks")
	controls.advance(0.1)
	root.push_input(_key(KEY_W))
	root.push_input(_key(KEY_ENTER))
	check(controls._fade.visible and controls._jump_key == "b", "early Enter dives to the selected agent")
	root.push_input(_key(KEY_1))
	check(binder.current_floor == 2, "dive owns the keyboard")
	_teardown()


func test_sparse_navigation_prefers_the_same_rail_then_falls_back() -> void:
	_office()
	var machines := session.mirror.machines.duplicate(true)
	machines.m1.drive = false
	var agents := session.mirror.agents.duplicate(true)
	var waiting: Dictionary = agents.a
	for key: String in ["d", "e", "f"]:
		agents[key] = waiting.merged({"key":key, "paneId":key, "workspaceId":"w3"}, true)
	session.mirror.apply({"type":"world.snapshot", "rev":2, "machines":machines, "agents":agents})
	agents.erase("d")
	session.mirror.apply({"type":"world.snapshot", "rev":3, "machines":machines, "agents":agents})
	root.push_input(_chord())
	var desks := controls.overview.desks
	check(desks.hover == 6, "leftmost back desk breaks a Needs You tie")
	root.push_input(_key(KEY_RIGHT))
	check(desks.hover == 1, "skip a closer front desk if the back rail continues")
	root.push_input(_key(KEY_DOWN))
	check(desks.hover == 7, "switch rails to the closest clickable column")
	root.push_input(_key(KEY_LEFT))
	check(desks.hover == 6, "use the opposite rail when the front rail ends")
	_teardown()


func test_tab_wraps_and_mouse_motion_resumes_keyboard_selection() -> void:
	_office()
	root.push_input(_chord())
	var view := controls.overview
	var motion := InputEventMouseMotion.new()
	motion.position = _desk_point(10)
	motion.relative = Vector2.ONE
	root.push_input(motion)
	check(view.desks.hover == 10, "mouse picks a desk")
	root.push_input(_key(KEY_TAB, true))
	motion.relative = Vector2.ZERO
	root.push_input(motion)
	check(view.desks.hover == 2, "Shift+Tab from a vacancy wraps to the last agent")
	root.push_input(_key(KEY_TAB))
	check(view.desks.hover == 1, "Tab wraps to the first agent")
	root.push_input(_key(KEY_TAB))
	check(view.desks.hover == 2, "Tab skips empty desks")
	motion.relative = Vector2.ONE
	root.push_input(motion)
	root.push_input(_key(KEY_H))
	root.push_input(_key(KEY_ENTER))
	check(view.visible and not controls._fade.visible, "Enter leaves the strip without diving")
	root.push_input(_key(KEY_A))
	root.push_input(_key(KEY_TAB))
	root.push_input(_key(KEY_DOWN))
	check(loader.binder.current_floor == 1 and view.desks.hover == 3,
		"Tab from the strip selects the first agent, then Down can reach a vacancy")
	root.push_input(_key(KEY_LEFT))
	motion.relative = Vector2.ONE
	motion.position = view.strip_row(2).get_center()
	root.push_input(motion)
	check(view._hover_row == 2, "strip hover follows the mouse")
	motion.position = _desk_point(6)
	root.push_input(motion)
	root.push_input(_key(KEY_DOWN))
	check(view._hover_row == 0 and view.desks.hover == 8, "mouse returns focus to desks")
	session.reduced_motion = false
	root.push_input(_key(KEY_SPACE))
	check(controls._fade.visible and controls._goal == controls._vacancies[8], "Space visits the selected vacancy")
	_teardown()


func test_floor_shortcuts_and_empty_floor_keep_the_strip_usable() -> void:
	_office()
	var binder := loader.binder
	root.push_input(_chord())
	for step: Array in [[KEY_PAGEDOWN, 2], [KEY_PAGEUP, 1], [KEY_BRACKETRIGHT, 2], [KEY_BRACKETLEFT, 1],
		[KEY_2, 2], [KEY_9, 2], [KEY_1, 1]]:
		var code: Key = step[0]
		var number: int = step[1]
		root.push_input(_key(code))
		check(binder.current_floor == number, "floor key %s goes to %d" % step)
	var machines := session.mirror.machines.duplicate(true)
	machines.m2.drive = false
	var agents := session.mirror.agents.duplicate(true)
	agents.erase("b")
	session.mirror.apply({"type":"world.snapshot", "rev":2, "machines":machines, "agents":agents})
	root.push_input(_key(KEY_2))
	for code: Key in [KEY_RIGHT, KEY_TAB, KEY_ENTER, KEY_SPACE]:
		root.push_input(_key(code))
	check(controls.overview.visible and not controls.overview.desks.hover, "empty floor has no activation target")
	root.push_input(_key(KEY_UP))
	check(binder.current_floor == 1, "Up still works from an empty floor")
	root.push_input(_key(KEY_J))
	check(binder.current_floor == 2, "strip focus survives returning to a populated floor")
	_teardown()


func test_cutaway_restores_the_shell_lights_and_original_environment() -> void:
	_office()
	var room := loader.world
	var light := room.get_node("Lighting/Library") as Light3D
	var lamp := loader.binder.stations[0].desk.get_node("lamp/Bulb") as Light3D
	var night := room.get_world_3d().environment
	var fog := night.volumetric_fog_enabled
	var shell := ["Coffers", "Beams", "Reveals", "Armillary", "Rear", "Cab", "Curtainwall",
		"Panorama", "Lamps", "GalleryLow", "GalleryDrawn", "GalleryWalnut"]
	check(light.distance_fade_enabled and lamp.distance_fade_enabled, "room and desk use distance fades")
	root.push_input(_chord())
	var view := controls.overview.camera.environment
	check(view != null and view != night and not view.volumetric_fog_enabled, "fog-free camera override")
	check(not light.distance_fade_enabled and not lamp.distance_fade_enabled, "keep local pools at overview distance")
	for mesh: String in shell:
		check(not _ceiling(mesh).visible, "remove obstruction: " + mesh)
	check(_ceiling("Parquet").visible and _ceiling("Sofa").visible, "retain furnishings")
	controls.free()
	check(light.distance_fade_enabled and lamp.distance_fade_enabled, "restore distance fades on exit")
	check(room.get_world_3d().environment == night and night.volumetric_fog_enabled == fog, "night unchanged")
	for mesh: String in shell:
		check(_ceiling(mesh).visible, "restore " + mesh)
	check(loader.binder.range_eye == null and loader.user.get_child(0) == root.get_camera_3d(), "walk eye restored")
	_teardown()


func test_neon_fades_with_the_shell_and_restores_the_current_floor() -> void:
	_office()
	var sky := loader.world.get_node("Atmosphere") as Atmosphere
	var agents := session.mirror.agents.duplicate(true)
	var other: Dictionary = agents.b
	agents.d = other.merged({"key":"d", "workspaceId":"w3", "workspaceLabel":"Ovis"}, true)
	session.mirror.apply({"type":"world.snapshot", "rev":2, "agents":agents, "machines":session.mirror.machines})
	var faces: Array[MeshInstance3D] = []
	var washes: Array[OmniLight3D] = []
	var energies: Array[float] = []
	for neon in loader.binder.neon_signs:
		faces.append_array(neon.find_children("*", "MeshInstance3D", true, false))
		washes.append_array(neon.find_children("*", "OmniLight3D", true, false))
	check(faces.size() == 3 and washes.size() == 3, "One face and wash per room, including vacant rooms")
	for wash in washes:
		energies.append(wash.light_energy)
	for hour: int in [23, 13]:
		sky.capture(hour, &"clear", true)
		check(faces[0].is_visible_in_tree() and washes[0].is_visible_in_tree(), "Day and night neon")
	var cutaway := preload("res://worlds/meridian/cutaway.gd").new(loader.binder)
	var camera := root.get_camera_3d()
	cutaway.reveal(camera, 0.5)
	for i in 3:
		check(is_equal_approx(faces[i].transparency, 0.5), "Fade tubes with the shell")
		check(energies[i] > 0 and is_equal_approx(washes[i].light_energy, energies[i] * 0.5), "Fade local spill")
	cutaway.reveal(camera, 1)
	loader.binder.travel(2)
	for i in 3:
		check(not faces[i].is_visible_in_tree(), "No floating neon during floor travel")
		check(not washes[i].is_visible_in_tree() and is_zero_approx(washes[i].light_energy), "No overview spill")
	cutaway.restore(camera)
	for i in 3:
		var title: String = ["Orchard", "Ovis", ""][i]
		var labels := loader.binder.neon_signs[i].find_children("*", "Label", true, false)
		check(labels.size() == 1 and (labels[0] as Label).text == title, "Restore the destination name: " + title)
		check(faces[i].is_visible_in_tree() == (i < 2) and is_zero_approx(faces[i].transparency), "Restore occupied signs only")
		check(washes[i].is_visible_in_tree() == (i < 2) and is_equal_approx(washes[i].light_energy, energies[i]), "Restore occupied washes only")
	_teardown()


func test_sign_backlights_follow_house_lights_and_leave_with_the_shell() -> void:
	_office()
	var sky := loader.world.get_node("Atmosphere") as Atmosphere
	sky.capture(23, &"clear", true)
	var backlights: Array[MeshInstance3D] = []
	for index in range(1, 4):
		var backlight := loader.world.get_node_or_null("room_sign_%d/Backlight" % index) as MeshInstance3D
		check(backlight != null, "Backlit workspace %d" % index)
		if backlight:
			backlights.append(backlight)
			var material := backlight.get_active_material(0) as StandardMaterial3D
			check(material.emission_enabled and material.emission_energy_multiplier > 0, "Lit at night")
	sky.capture(13, &"clear", true)
	for backlight in backlights:
		var material := backlight.get_active_material(0) as StandardMaterial3D
		check(is_zero_approx(material.emission_energy_multiplier), "Sign dims with house lights")
	root.push_input(_chord())
	for backlight in backlights:
		check(not backlight.is_visible_in_tree(), "No floating sign light in overview")
	root.push_input(_key(KEY_ESCAPE))
	for backlight in backlights:
		check(backlight.is_visible_in_tree() and is_zero_approx(backlight.transparency), "Restore the sign on exit")
	_teardown()


func test_daylight_cutaway_keeps_warm_pools_and_restores_live_weather() -> void:
	_office()
	var sky := loader.world.get_node("Atmosphere") as Atmosphere
	var light := loader.world.get_node("Lighting/Library") as Light3D
	sky.capture(13, &"clear", true)
	var noon := sky._sun.light_energy
	check(not light.visible and noon > 0, "sun replaces house lights by day")
	root.push_input(_chord())
	check(light.visible and light.light_energy > 0 and sky._sun.light_energy < noon,
		"warm pools remain visible without direct sun bleaching out desks")
	sky.capture(14, &"rain", true)
	root.push_input(_key(KEY_ESCAPE))
	var restored := sky._sun.light_energy
	sky.capture(14, &"rain", true)
	check(not light.visible and is_equal_approx(restored, sky._sun.light_energy) and restored < noon,
		"return to current weather, not a snapshot of noon")
	_teardown()


func test_roaming_overview_hides_ceiling_counts_waiting_and_flips_floors() -> void:
	_office()
	var binder := loader.binder
	var beams := _ceiling("Beams")
	var coffers := _ceiling("Coffers")
	beams.visible = false # A world may already hide an occluder; closing must not reveal it.
	var reticle := controls.feedback.find_child("Reticle", true, false) as Control
	check(binder.floors[0].waiting == 1 and binder.floors[1].waiting == 0, "floors count leads waiting on you")

	var stand := _chord()
	stand.keycode = KEY_Q
	root.push_input(stand)
	var overview := controls.overview
	check(not overview.visible, "Ctrl+Shift+Q does not open overview while roaming")
	root.push_input(_chord())
	check(overview.visible and overview.camera.current, "Ctrl+Shift+O opens the overview camera")
	check(not coffers.visible and not _ceiling("Oculus").visible, "ceiling occluders hidden from above")
	check(not reticle.is_visible_in_tree(), "roaming reticle hidden in overview")
	check(overview.camera.global_position.y > 20, "camera high above the floor")
	root.push_input(_chord(true))
	check(overview.visible, "echo chord keeps overview open")
	root.push_input(_chord())
	check(not overview.visible and controls.walk.eye.current, "second chord closes and restores the eye")
	check(coffers.visible and not beams.visible, "ceiling visibility restored exactly")
	check(reticle.is_visible_in_tree(), "reticle back after closing")

	root.push_input(_chord())
	root.push_input(_key(KEY_PAGEDOWN))
	check(binder.current_floor == 2 and overview.visible and overview.flipped, "PageDown flips floors instantly")
	check(not controls._ride.visible, "no lift ride while peeking")
	root.push_input(_key(KEY_PAGEUP))
	check(binder.current_floor == 1, "PageUp flips back")
	root.push_input(_click(Vector2.ZERO, MOUSE_BUTTON_WHEEL_DOWN))
	check(binder.current_floor == 2, "wheel flips floors")
	root.push_input(_click(overview.strip_row(1).get_center()))
	check(binder.current_floor == 1 and overview.visible, "clicking a strip row flips floors")
	root.push_input(_key(KEY_2))
	root.push_input(_key(KEY_ESCAPE))
	check(not overview.visible and binder.current_floor == 1 and not controls.walk.seated,
		"Escape returns to the origin floor")
	check(controls.walk.eye.current and coffers.visible, "Escape restores eye and ceiling")

	# Desks answer from any distance and through partitions.
	root.push_input(_chord())
	for station in binder.stations:
		var number := binder.stations.find(station) + 1
		var vacant := station.key.is_empty() and binder.vacancy(1, number).is_empty()
		if not vacant:
			check(overview.desk_at(_desk_point(number)) == number, "desk %d hit from above" % number)

	# Settings and focus loss close cleanly.
	card.show()
	check(not overview.visible and controls.walk.eye.current and coffers.visible, "settings closes overview")
	card.hide()
	root.push_input(_chord())
	controls.notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
	check(not overview.visible and controls.walk.eye.current and coffers.visible, "focus loss closes overview")
	controls.notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
	_teardown()


func test_desk_shortcuts_require_exact_modifiers_and_yield_to_travel() -> void:
	_office()
	_sit("a")
	peer.frames.clear()
	for code: Key in [KEY_Q, KEY_O]:
		var extra := _chord()
		extra.keycode = code
		extra.alt_pressed = true
		root.push_input(extra)
	check(controls.walk.seated and not controls.overview.visible and peer.frames.size() == 2,
		"Ctrl+Shift+Alt combinations still go to the terminal")
	peer.frames.clear()
	controls._fade.start(false)
	root.push_input(_key(KEY_ESCAPE))
	check(not controls._fade.visible and not _leaked(), "Escape cancels travel instead of typing under cover")
	_teardown()


func test_escape_reaches_the_focused_desk_and_stand_never_types() -> void:
	_office()
	var stand := _chord()
	stand.keycode = KEY_Q
	for fullscreen: bool in [false, true]:
		_sit("a")
		if fullscreen:
			root.push_input(_key(KEY_F11))
		peer.frames.clear()
		session.notification(MainLoop.NOTIFICATION_APPLICATION_FOCUS_OUT)
		root.push_input(_key(KEY_ESCAPE))
		root.push_input(stand)
		session.notification(MainLoop.NOTIFICATION_APPLICATION_FOCUS_IN)
		check(controls.walk.seated and not _leaked(), "blur blocks Escape and stand")
		var esc := _key(KEY_ESCAPE)
		root.push_input(esc)
		esc.echo = true
		root.push_input(esc)
		esc.pressed = false
		root.push_input(esc)
		check(peer.frames == [{"v":1, "type":"terminal.key", "agent_key":"a", "input_id":"grant",
			"key":"Escape", "text":"", "shift":false, "ctrl":false, "alt":false}],
			"one named Escape goes to the current grant")
		check(controls.walk.seated and controls.terminal.screen.visible == fullscreen, "Escape keeps the view")
		peer.frames.clear()
		root.push_input(_chord())
		root.push_input(stand)
		check(controls.overview.visible and controls.walk.seated, "overview owns Q while open")
		root.push_input(_key(KEY_ESCAPE))
		check(controls.walk.seated and controls.terminal.screen.visible == fullscreen, "overview restores the view")
		stand.echo = true
		root.push_input(stand)
		stand.echo = false
		check(controls.walk.seated and not _leaked(), "overlay and repeated shortcuts never type or stand")
		root.push_input(stand)
		check(not controls.walk.seated and not controls.terminal.screen.visible and not controls.overview.visible
			and session.focused_agent_key.is_empty() and controls.terminal._id.is_empty() and not _leaked(),
			"Ctrl+Shift+Q leaves the desk directly without typing")
	_teardown()


func test_seated_overview_keeps_terminal_and_never_leaks_input() -> void:
	_office()
	var binder := loader.binder
	_sit("a")
	peer.frames.clear()
	root.push_input(_chord())
	var overview := controls.overview
	check(overview.visible and controls.walk.seated, "overview opens while seated")
	binder._process(1.0 / 60.0)
	check(session.focused_agent_key == "a", "peeking from above keeps the desk in range")
	root.push_input(_click(Vector2.ZERO, MOUSE_BUTTON_WHEEL_UP))
	for code: Key in [KEY_DOWN, KEY_UP, KEY_LEFT, KEY_RIGHT, KEY_W, KEY_A, KEY_S, KEY_D, KEY_1, KEY_9, KEY_UP, KEY_ENTER]:
		root.push_input(_key(code))
	check(not overview.visible and controls.walk.seated and session.focused_agent_key == "a",
		"Enter on the current desk closes and keeps the seat")
	check(controls.walk.eye.current, "eye restored when seated")
	root.push_input(_chord())
	root.push_input(_key(KEY_ESCAPE))
	check(not overview.visible and controls.walk.seated and session.focused_agent_key == "a",
		"Escape closes overview without standing")
	check(not _leaked(), "overview never sends keys, wheel or scroll to the terminal")

	root.push_input(_chord())
	root.push_input(_key(KEY_BRACKETRIGHT))
	check(binder.current_floor == 2, "seated peek flips floors")
	root.push_input(_key(KEY_ESCAPE))
	check(binder.current_floor == 1 and not controls.walk.seated, "returning from a flip leaves the user standing")
	check(not _leaked(), "flipping never leaks to the terminal")
	_teardown()


func test_overview_releases_movement_before_roaming_resumes() -> void:
	_office()
	root.push_input(_chord())
	# push_input bypasses Input's global action state. Simulate held WASD.
	for action: String in ["forward", "back", "left", "right"]:
		Input.action_press(action)
	root.push_input(_key(KEY_ESCAPE))
	for action: String in ["forward", "back", "left", "right"]:
		check(not Input.is_action_pressed(action), "closing releases " + action)
		Input.action_release(action)
	_teardown()


func test_camera_eases_into_overview_without_pitching_past_the_floor() -> void:
	_office()
	session.reduced_motion = false
	var view := controls.overview
	root.push_input(_chord())
	var step := Overview.FLIGHT / 20
	var start := view.camera.global_position
	var previous := view.camera.global_rotation.x
	var poses: Array[Transform3D] = [view.camera.global_transform]
	for i in 20:
		controls.advance(step)
		var pitch := view.camera.global_rotation.x
		check(pitch <= previous + 0.0001, "tilt continuously toward the final angle")
		previous = pitch
		poses.append(view.camera.global_transform)
		if i == 14:
			check(view.desks.modulate.a > 0 and view.desks.modulate.a < 1, "labels fade in before settling")
	var end := view.camera.global_position
	check(poses[1].origin.distance_to(start) < start.distance_to(end) * 0.01, "gentle lift")
	check(poses[19].origin.distance_to(end) < start.distance_to(end) * 0.01, "gentle stop")
	root.push_input(_key(KEY_ESCAPE))
	for i in range(19, 0, -1):
		controls.advance(step)
		check(view.camera.global_position.distance_to(poses[i].origin) < 0.001, "return retraces the flight")
	controls.advance(step * 2)
	check(not view.visible and controls.walk.eye.current, "restore eye without a final jump")
	_teardown()


func test_seated_flight_keeps_the_desk_in_view_as_the_shell_opens() -> void:
	_office()
	_sit("a")
	session.reduced_motion = false
	root.push_input(_chord())
	var view := controls.overview
	check(not view.desks.visible, "no desk overlays at eye height")
	controls.advance(Overview.FLIGHT * 0.375)
	var point := _desk_point(loader.binder.seating.location("a").y)
	check(root.get_visible_rect().has_point(point), "camera clears the desk before looking over the back wall")
	controls.advance(Overview.FLIGHT)
	check(view.desks.visible, "overview labels are visible once overhead")
	root.push_input(_key(KEY_ESCAPE))
	controls.advance(Overview.FLIGHT * 0.8)
	check(not view.desks.visible, "stop drawing projected outlines before descending to the seat")
	_teardown()


func test_flight_reverses_to_the_eye_and_keeps_input_until_landing() -> void:
	_office()
	_sit("a")
	peer.frames.clear()
	session.reduced_motion = false
	var overview := controls.overview
	var eye := controls.walk.eye
	var pose := eye.global_transform
	root.push_input(_chord())
	check(overview.camera.global_transform.is_equal_approx(pose) and overview.camera.fov == eye.fov,
		"take off at the live pose and lens")
	controls.advance(0.19)
	var halfway := overview.camera.global_position.y
	controls.advance(Overview.FLIGHT - 0.18)
	var top := overview.camera.global_position.y
	check(halfway > eye.global_position.y and halfway < top, "camera climbs over time")
	root.push_input(_key(KEY_ESCAPE))
	controls.advance(0.19)
	var height := overview.camera.global_position.y
	check(overview.visible and overview.camera.current and height > eye.global_position.y and height < top,
		"camera glides down before handing back the eye")
	root.push_input(_key(KEY_A))
	root.push_input(_click(Vector2.ZERO, MOUSE_BUTTON_WHEEL_UP))
	controls.advance(Overview.FLIGHT - 0.18)
	check(not overview.visible and eye.current and pose.is_equal_approx(eye.global_transform), "land exactly at seat")
	check(not _leaked() and controls.walk.seated, "return flight consumes input without leaving seat")
	root.push_input(_chord())
	controls.advance(0.14)
	var rising := overview.camera.global_transform
	root.push_input(_chord())
	check(overview.camera.global_transform.is_equal_approx(rising), "no snap on mid-flight cancel")
	controls.advance(0.2)
	check(eye.current and _ceiling("Coffers").visible, "short flight reverses cleanly")
	_teardown()


func test_floor_settle_and_interrupted_flight() -> void:
	_office()
	var overview := controls.overview
	root.push_input(_chord())
	var top := overview.camera.global_position
	session.reduced_motion = false
	root.push_input(_key(KEY_PAGEDOWN))
	controls.advance(0.07)
	check(not overview.camera.global_position.is_equal_approx(top), "floor change lifts the camera")
	controls.advance(0.22)
	check(overview.camera.global_position.is_equal_approx(top), "settles back into registration")
	root.push_input(_key(KEY_ESCAPE))
	controls.advance(0.1)
	card.show()
	check(not overview.visible and controls.walk.eye.current and _ceiling("Coffers").visible,
		"settings immediately restores an interrupted return")
	_teardown()


func test_clicking_a_desk_closes_overview_and_jumps_there() -> void:
	_office()
	var binder := loader.binder
	root.push_input(_chord())
	root.push_input(_key(KEY_2))
	var number := binder.seating.location("b").y
	var map := _navigation_map()
	session.reduced_motion = false
	root.push_input(_click(_desk_point(number)))
	var top := controls.overview.camera.global_position.y
	controls.advance(0.09)
	check(controls.overview.camera.current and controls.overview.camera.global_position.y < top, "dive toward desk")
	check(binder.current_floor == 2 and controls._fade.visible and controls._jump_key == "b",
		"desk click fades toward the agent")
	controls.advance(0.1)
	check(not controls.overview.visible and controls.walk.eye.current, "handoff under travel fade")
	check(_ceiling("Coffers").visible, "ceiling back after jumping")
	controls.advance(0.3)
	_check_jump("b")
	check(peer.frames.is_empty(), "overview jump never requests terminal control")
	_teardown()
	NavigationServer3D.free_rid(map)


func test_vacant_desk_dive_and_picker_exclusion() -> void:
	_office()
	var floors := _chord()
	floors.keycode = KEY_F
	root.push_input(floors)
	root.push_input(_chord())
	check(controls.picker.visible and not controls.overview.visible, "picker owns the overview shortcut")
	controls.picker.close()
	root.push_input(_chord())
	root.push_input(floors)
	check(controls.overview.visible and not controls.picker.visible, "overview owns the picker shortcut")
	var number: int = controls._vacancies.keys()[0]
	session.reduced_motion = false
	root.push_input(_click(_desk_point(number)))
	check(controls._fade.visible and controls._goal == controls._vacancies[number], "dive to hireable desk")
	controls.advance(0.09)
	root.push_input(_chord())
	check(not controls._fade.visible and not controls._goal, "cancel releases the pending visit")
	controls.advance(0.5)
	check(not controls.overview.visible and controls.walk.eye.current and not controls._goal and not controls.hire.visible,
		"shortcut cancels a dive before travel commits")
	var map := _navigation_map()
	session.reduced_motion = true
	root.push_input(_chord())
	root.push_input(_click(_desk_point(number)))
	check(controls.hire.visible and not controls.overview.visible, "a completed vacancy dive opens the hire card")
	_teardown()
	NavigationServer3D.free_rid(map)


func test_overview_on_testbench_frames_and_restores() -> void:
	_world(&"testbench")
	var overview := Overview.new()
	loader.world.add_child(overview)
	var eye := Camera3D.new()
	loader.world.add_child(eye)
	eye.make_current()
	overview.open(loader.binder, eye)
	check(overview.visible and overview.camera.current and overview.camera.environment == null,
		"reduced motion opens immediately without Meridian overrides")
	check(overview.desk_at(Vector2(-100, -100)) == 0, "no desk outside the view")
	session.mirror.apply({"type":"world.snapshot", "rev":1, "machines":{},
		"agents":{"a":{"key":"a", "label":"Atlas", "freshness":"live"}}})
	var chosen: Array[int] = []
	overview.desk_chosen.connect(func(number: int) -> void: chosen.append(number))
	for code: Key in [KEY_L, KEY_TAB, KEY_UP, KEY_LEFT, KEY_RIGHT, KEY_ENTER]:
		overview.handle(_key(code))
	check(chosen == [1], "one testbench desk cycles and activates without room headers")
	overview.close()
	check(not overview.visible and eye.current, "testbench eye restored")
	overview.free()
	eye.free()
	_teardown()


func test_overview_and_agents_palette_exclude_each_other() -> void:
	_office()
	var palette_chord := _chord()
	palette_chord.keycode = KEY_A
	root.push_input(_chord())
	root.push_input(palette_chord)
	check(controls.overview.visible and not controls.palette.visible, "Ctrl+Shift+A stays inside the overview")
	root.push_input(_key(KEY_ESCAPE))
	root.push_input(palette_chord)
	check(controls.palette.visible, "palette opens after the overview closes")
	root.push_input(_chord())
	check(controls.palette.visible and not controls.overview.visible, "Ctrl+Shift+O stays inside the palette")
	controls.palette.close()
	_teardown()


# Sit at x upstairs while a room opens up on m1's first floor.
func _hold_overflow() -> void:
	_office()
	var agents := {}
	for id: String in ["a", "b", "c", "e", "x"]:
		var machine := "m2" if id == "b" else "m1"
		agents[id] = {"key":id, "label":id, "machineId":machine, "workspaceId":"w-" + id, "paneId":id,
			"terminalId":id, "agentKind":"pi", "freshness":"live", "attention":"working"}
	var lead: Dictionary = agents.x
	agents["x2"] = lead.merged({"key":"x2", "label":"x2", "paneId":"x2", "terminalId":"x2"}, true)
	_roster(agents)
	var binder := loader.binder
	binder.travel(binder.seating.location("x").x)
	_sit("x")
	agents.erase("a")
	_roster(agents)
	check(binder.floors.size() == 3 and session.focused_agent_key == "x" and controls.walk.seated,
		"the freed room waits while the user is seated")


func _roster(agents: Dictionary) -> void:
	session.mirror.apply({"type":"world.snapshot", "rev":session.mirror.rev + 1,
		"machines":session.mirror.machines.duplicate(true), "agents":agents.duplicate(true)})


func test_leaving_a_held_desk_still_reaches_the_chosen_agent() -> void:
	for key: String in ["b", "x2"]:
		_hold_overflow()
		var map := _navigation_map()
		var binder := loader.binder
		controls._jump_to(key)
		for _i in 60:
			controls.advance(1.0 / 60.0)
		check(binder.floors.size() == 2, "leaving packs the floor away")
		check(binder.current_floor == binder.seating.location(key).x, "land on the agent's new floor: " + key)
		_check_jump(key)
		_teardown()
		NavigationServer3D.free_rid(map)


func test_leaving_a_held_desk_still_reaches_the_chosen_floor() -> void:
	_hold_overflow()
	var binder := loader.binder
	controls._travel(3)
	check(binder.floors.size() == 2 and binder.seating.floor_machine(binder.current_floor) == "m2",
		"the lift follows the chosen machine to its new number")
	_teardown()


func test_flipping_from_a_held_desk_returns_to_its_machine() -> void:
	_hold_overflow()
	var binder := loader.binder
	root.push_input(_chord())
	root.push_input(_key(KEY_BRACKETRIGHT))
	check(binder.floors.size() == 2 and binder.seating.floor_machine(binder.current_floor) == "m2", "peek at the next machine")
	root.push_input(_key(KEY_ESCAPE))
	check(binder.seating.floor_machine(binder.current_floor) == "m1" and not controls.walk.seated,
		"Escape returns to the machine left behind, standing")
	_teardown()


func test_new_workspace_from_a_held_desk_opens_on_the_chosen_machine() -> void:
	_hold_overflow()
	var machines: Dictionary = session.mirror.machines.duplicate(true)
	machines["m3"] = {"name":"Coast", "state":"connected", "freshness":"live", "drive":true}
	session.mirror.apply({"type":"world.snapshot", "rev":session.mirror.rev + 1,
		"machines":machines, "agents":session.mirror.agents.duplicate(true)})
	check(loader.binder.seating.floor_machine(3) == "m2" and loader.binder.seating.floor_machine(4) == "m3", "m2 sits below m3")
	controls._open_new_workspace(3)
	check(loader.binder.floors.size() == 3, "leaving packs the floor away")
	var room: Dictionary = controls.hire._room
	check(controls.hire.visible and room == {"machine_id":"m2", "workspace_id":""}, "the form opens for the chosen machine")
	controls.hire.close()
	_teardown()


# Floor 1's lounge is full before the three colleagues take desks on floor 2.
# Their teams free up desks while the user sits on floor 3, so leaving drops floor 2.
func _hold_above_a_dropping_floor() -> void:
	_office()
	var agents := {}
	for ids: Array in [["a0", "a1", "a2", "a3", "b0", "b1", "b2", "b3", "c0", "c1", "c2", "c3"],
			["al0", "al1", "al2", "al3", "al4", "al5", "al6"],
			["a4", "b4", "c4"], ["d0", "e0", "f0"], ["g0", "h0", "i0"], ["j0"]]:
		for id: String in ids:
			agents[id] = {"key":id, "label":id, "machineId":"m1", "workspaceId":id[0], "paneId":id,
				"terminalId":id, "agentKind":"pi", "freshness":"live", "attention":"working"}
		_roster(agents)
	loader.binder.travel(3)
	_sit("d0")
	for id: String in ["a0", "b0", "c0"]:
		agents.erase(id)
	_roster(agents)
	check(session.focused_agent_key == "d0" and loader.binder.seating.location("j0") == Vector2i(5, 1), "floor 2 waits")


func test_lift_and_overview_follow_floors_above_a_dropped_one() -> void:
	_hold_above_a_dropping_floor()
	controls._travel(4)
	check(loader.binder.stations[0].key == "g0", "the lift opens on the chosen floor")
	_teardown()
	_hold_above_a_dropping_floor()
	root.push_input(_chord())
	root.push_input(_key(KEY_BRACKETRIGHT))
	check(loader.binder.stations[0].key == "g0", "flip to the next floor")
	root.push_input(_key(KEY_ESCAPE))
	check(loader.binder.stations[0].key == "d0" and not controls.walk.seated, "Escape returns to the floor left behind")
	_teardown()


func test_startup_overflow_laptop_is_visitable_and_can_be_recalled() -> void:
	for floor_number: int in [1, 2]:
		var extra := {}
		var machine := "m%d" % floor_number
		var workspace := "w%d" % floor_number
		var label := "Garden" if floor_number == 1 else "Orchard"
		var last := 16 if floor_number == 1 else 17
		var key := "extra%02d" % last
		for i in range(last + 1):
			var id := "extra%02d" % i
			extra[id] = {"key":id, "machineId":machine, "workspaceId":workspace, "workspaceLabel":label,
				"paneId":id, "terminalId":id, "agentKind":"pi", "freshness":"live", "needsYou":id == key,
				"attention":"waiting" if id == key else "working"}
		var lead_row: Dictionary = extra[key]
		extra["helper"] = lead_row.merged({"key":"helper", "paneId":"helper", "terminalId":"helper",
			"helper":true, "parentKey":key, "needsYou":false, "attention":"working"}, true)
		_office(&"meridian", extra)
		var binder := loader.binder
		var place := Vector2i(floor_number, 19)
		check(binder.stations.size() == 19 and binder.seating.location(key) == place, "last couch exists on the first snapshot")
		var directory_place: Vector2i = binder.board._locations.get(key, Vector2i.ZERO)
		var helper_place: Vector2i = binder.board._locations.get("helper", Vector2i.ZERO)
		check(directory_place == place and helper_place == place, "directory has both addresses")
		check(binder.floors[floor_number - 1].waiting == (2 if floor_number == 1 else 1)
			and binder.floors[floor_number - 1].rooms[0] == label, "lounge alerts count without replacing room labels")
		check(controls._live_leads().any(func(lead: Desktop._HopLead) -> bool: return lead.key == key), "Ctrl+Tab can find the couch")
		var initial: Desktop.Target = controls._people.get(key)
		var map := _navigation_map()
		controls._jump_to(key)
		if binder.current_floor == floor_number and controls._people.has(key):
			var target: Desktop.Target = controls._people[key]
			if initial:
				check(initial == target, "the startup target becomes visitable without being replaced")
			_check_jump(key)
			check(binder.desk_for_agent("helper") == target.desk and controls._voice_key(target) == key, "helper and gaze resolve to the laptop")
			root.push_input(_key(KEY_E))
			check(controls.walk.seated and session.focused_agent_key == key, "E uses the actual laptop")
			var agents := session.mirror.agents.duplicate(true)
			var vacancy := binder.seating.location("extra00")
			agents.erase("extra00")
			_roster(agents)
			check(session.focused_agent_key == key and binder.seating.location(key) == place, "a vacancy does not interrupt the laptop")
			root.push_input(_chord())
			controls.overview.desks.hover = place.y
			root.push_input(_key(KEY_ENTER))
			check(binder.seating.location(key) == vacancy and controls.walk.seated
				and session.focused_agent_key == key, "overview recalls the lead to the vacant desk")
		else:
			check(false, "jump finds the laptop even when it starts off-floor")
		_teardown()
		NavigationServer3D.free_rid(map)


func test_break_laptop_and_overview_recall() -> void:
	_office()
	var map := _navigation_map()
	var binder := loader.binder
	var home := binder.seating.location("a")
	var chord := _key(KEY_D)
	chord.alt_pressed = true
	controls._aim = controls._people["a"]
	root.push_input(chord)
	var place := binder.seating.location("a")
	check(place.x == home.x and place.y > 12, "Alt+D sends Atlas to the lounge")
	if place.y > 12:
		check(controls._vacancies.has(home.y) and binder.floors[0].waiting == 1, "desk freed, alert preserved")
		var laptop := binder.desk_for_agent("a")
		check(laptop.has_node("monitor_surface") and laptop.visible, "a real terminal screen")
		chord.echo = true
		root.push_input(chord)
		check(binder.seating.location("a") == place, "held chord cannot recall")
		controls._jump_to("a")
		root.push_input(_key(KEY_E))
		check(controls.walk.seated and session.focused_agent_key == "a", "E opens the laptop")
		root.push_input(_chord())
		controls.overview.desks.hover = place.y
		root.push_input(_key(KEY_ENTER))
		check(binder.seating.location("a") == home, "Enter recalls from overview")
		check(controls.walk.seated and session.focused_agent_key == "a", "ready for input during recall")
		check(not _leaked(), "office shortcuts stay out of terminal")
	controls._cancel()
	_teardown()
	NavigationServer3D.free_rid(map)


func test_break_steps_alternate_and_pet_settles_back_on_the_seat() -> void:
	_office()
	var map := _navigation_map()
	var binder := loader.binder
	var agents := session.mirror.agents.duplicate(true)
	var home := binder.seating.location("a")
	for species: String in ["sheep", "bot", "penguin", "herald", "arch", "pi", "crab"]:
		agents.a.species = species
		_roster(agents)
		session.reduced_motion = false
		controls.breaks.toggle("a")
		var station := binder.stations[binder.seating.location("a").y - 1]
		var actor := station.cues.actor
		var rig := actor.get_node_or_null("Rig/SheepRig/Skeleton3D") as Skeleton3D
		var left := false
		var right := false
		var smooth := true
		var previous := actor.global_transform
		for i in 720:
			if not station.trip.advance(1.0 / 60, false):
				break
			actor._process(1.0 / 60)
			smooth = smooth and previous.basis.z.dot(actor.global_basis.z) > 0.94
			previous = actor.global_transform
			if i < 75 or i > 160:
				continue
			var lead := 0.0
			if rig:
				var a := rig.get_bone_global_pose(rig.find_bone("DEF-foot.L"))
				var b := rig.get_bone_global_pose(rig.find_bone("DEF-foot.R"))
				lead = a.origin.z - b.origin.z
			elif actor.has_node("Foot1"):
				lead = (actor.get_node("Foot1") as Node3D).position.z - (actor.get_node("Foot-1") as Node3D).position.z
			left = left or lead > 0.08
			right = right or lead < -0.08
		check(left and right, species + " takes alternating steps")
		check(smooth, species + " turns without snapping")
		check(actor.transform.is_equal_approx(Transform3D.IDENTITY), species + " settles exactly at the laptop")
		session.reduced_motion = true
		check(binder.move_lead("a", home.y, map), "recall " + species)
	_teardown()
	NavigationServer3D.free_rid(map)


func test_recall_mid_stride_keeps_the_pet_on_its_feet() -> void:
	_office()
	var map := _navigation_map()
	var binder := loader.binder
	var home := binder.seating.location("a")
	session.reduced_motion = false
	controls.breaks.toggle("a")
	var couch := binder.stations[binder.seating.location("a").y - 1]
	couch.trip.advance(2.0, false)
	var origin := couch.cues.actor.global_position
	check(binder.move_lead("a", home.y, map), "recall while running")
	var desk := binder.stations[home.y - 1]
	var actor := desk.cues.actor
	check(actor.global_position.is_equal_approx(origin), "turn starts where the pet was")
	var peak := 0.0
	for i in 35:
		desk.trip.advance(1.0 / 60, false)
		peak = maxf(peak, actor.global_position.y)
	check(peak < 0.2, "turn in place without a second leap off an imaginary chair")
	check(not desk.trip.advance(0, true) and actor.transform.is_equal_approx(Transform3D.IDENTITY),
		"reduced motion settles the pet at the desk immediately")
	_teardown()
	NavigationServer3D.free_rid(map)


func test_recall_retraces_the_sofa_aisle_without_skipping_to_the_gallery() -> void:
	_office()
	var map := _navigation_map()
	var binder := loader.binder
	var home := binder.seating.location("a")
	session.reduced_motion = false
	binder.prepare_lounge()
	check(binder.move_lead("a", 15, map), "take the sofa behind the library")
	var sofa := binder.stations[14]
	var halfway := Vector3(-17.55, 0.12, 1.75)
	for i in 1800:
		if not sofa.trip.advance(1.0 / 60, false) or sofa.cues.actor.global_position.distance_to(halfway) < 0.06:
			break
	check(sofa.cues.actor.global_position.distance_to(halfway) < 0.06, "partway down the aisle")
	check(binder.move_lead("a", home.y, map), "return from the aisle")
	var desk := binder.stations[home.y - 1]
	desk.trip.advance(0.18, false)
	check(desk.cues.actor.global_position.distance_to(halfway) < 0.12, "turn on the spot")
	desk.trip.advance(0.9, false)
	var p := desk.cues.actor.global_position
	check(absf(p.x - halfway.x) < 0.09 and p.z > halfway.z and p.z < 2.45, "walk back along the aisle")
	_teardown()
	NavigationServer3D.free_rid(map)


func test_reduced_motion_returns_walking_hands_to_the_keyboard() -> void:
	_office()
	var map := _navigation_map()
	var agents := session.mirror.agents.duplicate(true)
	agents.c.species = "penguin"
	_roster(agents)
	var binder := loader.binder
	session.reduced_motion = false
	controls.breaks.toggle("c")
	var seat := binder.stations[binder.seating.location("c").y - 1]
	var actor := seat.cues.actor
	seat.trip.advance(1.3, false)
	actor._process(0.1)
	session.reduced_motion = true
	binder._render()
	binder._process(0.016)
	var hand := actor.get_node("Hand1") as Node3D
	check(not actor.is_processing() and hand.position.z > 0.27, "restore typing even when animation stops")
	_teardown()
	NavigationServer3D.free_rid(map)


func test_break_walk_reverses_and_vacancy_offers_recall() -> void:
	_office()
	var map := _navigation_map()
	var binder := loader.binder
	var home := binder.seating.location("a")
	var origin := binder.stations[home.y - 1].cues.actor.global_position
	session.reduced_motion = false
	controls.breaks.toggle("a")
	var couch := binder.seating.location("a")
	check(couch.y in [13, 14], "nearest seat is in the east bay")
	var actor := binder.stations[couch.y - 1].cues.actor
	check(actor.global_position.distance_to(origin) < 0.05, "start the walk at the desk")
	session.reduced_motion = true
	controls._fade_to(controls._vacancies[home.y])
	check(controls.breaks.visible and not controls.hire.visible, "choose recall or hire")
	root.push_input(_key(KEY_ENTER))
	check(controls.walk.seated and binder.seating.location("a") == home, "call back while walking")
	controls._cancel()
	_teardown()
	NavigationServer3D.free_rid(map)


func test_alt_d_recall_keeps_the_player_in_place_without_terminal_control() -> void:
	for mode: String in ["standing", "laptop", "reversal", "swap"]:
		_office()
		var map := _navigation_map()
		var binder := loader.binder
		var chord := _key(KEY_D)
		chord.alt_pressed = true
		session.reduced_motion = mode != "reversal"
		controls._aim = controls._people["a"]
		root.push_input(chord)
		if mode == "reversal":
			binder._process(1.4)
		else:
			controls._jump_to("a")
		if mode in ["laptop", "swap"]:
			root.push_input(_key(KEY_E))
			check(controls.walk.seated, "E opens laptop before " + mode)
		if mode == "swap":
			var agents := session.mirror.agents.duplicate(true)
			var lead: Dictionary = agents.c
			for i in 11:
				var id := "p%d" % i
				agents[id] = lead.merged({"key":id, "paneId":id, "terminalId":id}, true)
			_roster(agents)
		var before := controls.walk.body.global_position
		var eye := controls.walk.eye.global_transform
		session.reduced_motion = false
		peer.frames.clear()
		root.push_input(chord)
		if mode == "swap":
			check(controls.breaks.visible, "Alt+D offers a swap")
			root.push_input(_key(KEY_ENTER))
		check(controls.walk.eye.global_transform.is_equal_approx(eye), mode + ": no camera cut")
		check(not controls._fade.visible, mode + ": no travel fade")
		for i in 120:
			controls.advance(1.0 / 60)
			binder._process(1.0 / 60)
		var slot := binder.seating.location("a").y
		check(slot <= 12 and binder.stations[slot - 1].trip != null, mode + ": walking back")
		check(before.is_equal_approx(controls.walk.body.global_position) and controls._roaming()
			and session.focused_agent_key.is_empty(), mode + ": free to watch the walk")
		for frame: Dictionary in peer.frames:
			var kind: String = frame.type
			check(kind not in ["terminal.begin", "terminal.resize"] and
				(kind != "focus.set" or frame.agent_key == null), mode + ": " + str(frame))
		check(not _leaked(), mode + ": no terminal input")
		controls._cancel()
		_teardown()
		NavigationServer3D.free_rid(map)


func test_full_floor_swap_uses_the_selected_lead_and_keeps_both_sessions() -> void:
	_office()
	var map := _navigation_map()
	var binder := loader.binder
	controls.breaks.toggle("a")
	var couch := binder.seating.location("a")
	var agents := session.mirror.agents.duplicate(true)
	for i in 11:
		var key := "p%d" % i
		agents[key] = {"key":key, "label":key, "machineId":"m1", "workspaceId":"w1",
			"paneId":"extra" + key, "freshness":"live", "attention":"working"}
	session.mirror.apply({"type":"world.snapshot", "rev":2, "machines":session.mirror.machines.duplicate(true), "agents":agents})
	var other := binder.seating.occupant(1, 2)
	controls.breaks.toggle("a")
	check(controls.breaks.visible, "choose a swap when full")
	root.push_input(_key(KEY_DOWN))
	root.push_input(_key(KEY_ENTER))
	check(binder.seating.location(other) == couch and binder.seating.location("a") == Vector2i(1, 2), "swap places")
	check(controls.walk.seated and session.focused_agent_key == "a", "returned lead has the terminal")
	controls._cancel()
	_teardown()
	NavigationServer3D.free_rid(map)


func test_laptop_shortcuts_and_terminal_input_without_notebooks() -> void:
	_office()
	check(not controls.pointer.targets.any(func(target: Desktop.Target) -> bool: return target.action == "Open notebook"),
		"no notebook targets in the office")
	var map := _navigation_map()
	var chord := _key(KEY_D)
	chord.alt_pressed = true
	_sit("a")
	root.push_input(chord)
	var binder := loader.binder
	check(not controls.walk.seated and binder.seating.location("a").y > 12, "stand and send on break")
	var home := binder.seating.home("a")
	controls._fade_to(controls._people["a"])
	peer.received.emit({"type":"terminal.state", "agent_key":"a", "ready":true, "input_id":"grant"})
	peer.frames.clear()
	var letter := _key(KEY_B)
	letter.unicode = KEY_B + 32
	root.push_input(letter)
	var old_chord := _key(KEY_N, true)
	old_chord.ctrl_pressed = true
	root.push_input(old_chord)
	var keys := peer.frames.filter(func(frame: Dictionary) -> bool: return frame.type == "terminal.key")
	check(keys.size() == 2 and str(keys[0].text) == "b" and str(keys[1].key) == "n"
		and str(keys[1].ctrl) == "true" and str(keys[1].shift) == "true",
		"both old shortcuts reach the seated terminal")
	check(not peer.frames.any(func(frame: Dictionary) -> bool: return str(frame.type).begins_with("notes.")),
		"neither key sends a notebook request")
	peer.frames.clear()
	root.push_input(chord)
	check(binder.seating.location("a").y == home, "recall from laptop")
	check(not _leaked(), "recall does not reach the shell")
	controls._cancel()
	_teardown()
	NavigationServer3D.free_rid(map)


func test_every_laptop_is_reachable_with_a_full_lounge() -> void:
	for world: StringName in [&"meridian", &"selva", &"costa", &"vinter"]:
		_office(world)
		var map := _navigation_map()
		var binder := loader.binder
		var agents := session.mirror.agents.duplicate(true)
		for i in binder.seating.LOUNGE_SEATS:
			var key := "p%d" % i
			agents[key] = {"key":key, "machineId":"m1", "workspaceId":"w1", "paneId":key,
				"freshness":"live", "attention":"working"}
		session.mirror.apply({"type":"world.snapshot", "rev":2, "machines":session.mirror.machines.duplicate(true), "agents":agents})
		session.reduced_motion = false
		for i in binder.seating.LOUNGE_SEATS:
			controls.breaks.toggle("p%d" % i)
		controls.breaks.toggle("a")
		check(binder.seating.location("a").y <= 12, "a full lounge leaves the desk untouched")
		# The far couches are half a minute's walk and a climb away.
		for frame in 320:
			binder._process(0.1)
		session.reduced_motion = true
		for i in binder.seating.LOUNGE_SEATS:
			var key := "p%d" % i
			var slot := binder.seating.location(key).y
			var station := binder.stations[slot - 1]
			check(slot > 12 and station.cues.actor.position.is_zero_approx(), "settled at a laptop")
			controls._jump_to(key)
			root.push_input(_key(KEY_E))
			check(controls.walk.seated and session.focused_agent_key == key, "%s laptop %d" % [world, slot])
			controls._cancel()
			controls.advance(1)
		_teardown()
		NavigationServer3D.free_rid(map)


func test_replacing_a_walking_agent_cancels_untargeted_recall() -> void:
	_office()
	var map := _navigation_map()
	var binder := loader.binder
	session.reduced_motion = false
	controls.breaks.toggle("a")
	var place := binder.seating.location("a")
	var agents := session.mirror.agents.duplicate(true)
	agents.a.terminalId = "replacement"
	session.mirror.apply({"type":"world.snapshot", "rev":2, "machines":session.mirror.machines.duplicate(true), "agents":agents})
	var alt := _key(KEY_D)
	alt.alt_pressed = true
	root.push_input(alt)
	check(binder.seating.location("a") == place, "Alt+D must not recall a different terminal")
	controls._cancel()
	_teardown()
	NavigationServer3D.free_rid(map)
