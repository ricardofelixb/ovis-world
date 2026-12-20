extends "res://tests/case.gd"

const Desktop = preload("res://core/interaction/desktop.gd")
const Loader = preload("res://core/world_loader.gd")
const Card = preload("res://core/settings/graphics_card.gd")
const SessionState = preload("res://core/session.gd")
const Overview = preload("res://core/interaction/office_overview.gd")
const Peer = preload("res://tests/interaction/speech-interrupt.gd").Peer
const Atmosphere = preload("res://worlds/meridian/atmosphere.gd")
const LEAKS := ["terminal.key", "terminal.wheel", "terminal.scroll"]

var root: Window
var session: SessionState
var peer: Peer
var loader: Loader
var card: Card
var controls: Desktop
var _saved: Array = []


func _chord(echo := false) -> InputEventKey:
	var key := InputEventKey.new()
	key.keycode = KEY_Q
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


func _office() -> void:
	_world(&"meridian")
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
		}})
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

	root.push_input(_chord())
	var overview := controls.overview
	check(overview.visible and overview.camera.current, "Ctrl+Shift+Q opens the overview camera")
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
	root.push_input(_key(KEY_DOWN))
	check(binder.current_floor == 2 and overview.visible and overview.flipped, "Down flips floors instantly")
	check(not controls._ride.visible, "no lift ride while peeking")
	root.push_input(_key(KEY_UP))
	check(binder.current_floor == 1, "Up flips back")
	root.push_input(_click(Vector2.ZERO, MOUSE_BUTTON_WHEEL_DOWN))
	check(binder.current_floor == 2, "wheel flips floors")
	root.push_input(_click(overview.strip_row(1).get_center()))
	check(binder.current_floor == 1 and overview.visible, "clicking a strip row flips floors")
	root.push_input(_key(KEY_DOWN))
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
	root.push_input(_key(KEY_UP))
	root.push_input(_click(Vector2.ZERO, MOUSE_BUTTON_WHEEL_UP))
	root.push_input(_key(KEY_A))
	root.push_input(_chord())
	check(not overview.visible and controls.walk.seated and session.focused_agent_key == "a",
		"chord closes and keeps the seat")
	check(controls.walk.eye.current, "eye restored when seated")
	root.push_input(_chord())
	root.push_input(_key(KEY_ESCAPE))
	check(not overview.visible and controls.walk.seated and session.focused_agent_key == "a",
		"Escape closes overview without standing")
	check(not _leaked(), "overview never sends keys, wheel or scroll to the terminal")

	root.push_input(_chord())
	root.push_input(_key(KEY_DOWN))
	check(binder.current_floor == 2, "seated peek flips floors")
	root.push_input(_key(KEY_ESCAPE))
	check(binder.current_floor == 1 and not controls.walk.seated, "returning from a flip leaves the user standing")
	check(not _leaked(), "flipping never leaks to the terminal")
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
	controls.advance(0.25)
	var top := overview.camera.global_position.y
	check(halfway > eye.global_position.y and halfway < top, "camera climbs over time")
	root.push_input(_key(KEY_ESCAPE))
	controls.advance(0.19)
	var height := overview.camera.global_position.y
	check(overview.visible and overview.camera.current and height > eye.global_position.y and height < top,
		"camera glides down before handing back the eye")
	root.push_input(_key(KEY_A))
	root.push_input(_click(Vector2.ZERO, MOUSE_BUTTON_WHEEL_UP))
	controls.advance(0.25)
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
	root.push_input(_key(KEY_DOWN))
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
	root.push_input(_key(KEY_DOWN))
	var number := binder.seating.location("b").y
	session.reduced_motion = false # Keep the jump in flight; nav maps never sync in unit tests.
	root.push_input(_click(_desk_point(number)))
	var top := controls.overview.camera.global_position.y
	controls.advance(0.09)
	check(controls.overview.camera.current and controls.overview.camera.global_position.y < top, "dive toward desk")
	check(binder.current_floor == 2 and controls._fade.visible and controls._jump_key == "b",
		"desk click fades toward the agent")
	controls.advance(0.1)
	check(not controls.overview.visible and controls.walk.eye.current, "handoff under travel fade")
	check(_ceiling("Coffers").visible, "ceiling back after jumping")
	_teardown()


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
	_teardown()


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
	check(controls.palette.visible and not controls.overview.visible, "Ctrl+Shift+Q stays inside the palette")
	controls.palette.close()
	_teardown()
