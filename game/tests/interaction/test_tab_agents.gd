extends "res://tests/interaction/desktop_case.gd"

var root: Window
var session: SessionState
var loader: Loader
var card: Card
var saved_link: Variant
var saved_mirror: Variant
var saved_reduced := false
var saved_preset: String


func _tab(shift := false) -> InputEventKey:
	var key := InputEventKey.new()
	key.keycode = KEY_TAB
	key.shift_pressed = shift
	key.pressed = true
	return key


func _mount(agents: Dictionary) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	root = tree.root
	session = root.get_node("Session") as SessionState
	saved_link = session.link
	saved_mirror = session.mirror
	saved_reduced = session.reduced_motion
	saved_preset = session.graphics.preset
	var peer := Peer.new()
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
	loader.switch_to(&"meridian")
	controls = Desktop.new()
	loader.world.add_child(controls)
	controls.setup(loader.world, loader.user, card, loader.binder)
	controls.set_physics_process(false)
	session.mirror.apply({"type": "world.snapshot", "rev": session.mirror.rev + 1,
		"machines": {"m1": {"name": "Sky", "state": "connected", "freshness": "live", "drive": true}},
		"agents": agents})
	for _i in 240:
		controls.advance(1.0 / 60.0)


func _unmount() -> void:
	controls.free()
	card.free()
	loader.free()
	session.reduced_motion = saved_reduced
	session.graphics.preset = saved_preset
	session.link = saved_link
	session.mirror = saved_mirror
	session.mirror.apply({"type": "world.snapshot", "rev": session.mirror.rev + 1,
		"machines": {}, "agents": {}})


func test_tab_cycles_only_lead_agents_skipping_helpers_and_cycle_badge() -> void:
	var lead_a := {"key": "lead_a", "label": "Atlas", "machineId": "m1", "workspaceId": "w1",
		"workspaceLabel": "Garden", "paneId": "p1", "terminalId": "t1", "agentKind": "pi", "freshness": "live"}
	var roster := {
		"lead_a": lead_a,
		"lead_b": {"key": "lead_b", "label": "Beryl", "machineId": "m1", "workspaceId": "w1",
			"workspaceLabel": "Garden", "paneId": "p2", "terminalId": "t2", "agentKind": "pi", "freshness": "live"},
	}
	for i in 4:
		var key := "mini_%d" % i
		roster[key] = lead_a.merged({"key": key, "label": "Helper %d" % i,
			"parentKey": "lead_a", "helper": true}, true)
	_mount(roster)
	var team := loader.binder.stations[0].team.targets()
	check(team.has("mini_0") and team.has("+N"), "team mounted helper miniatures and +N badge")

	# Tab cycles forward and backward across lead agents only.
	var seen: Array[String] = []
	for _i in 4:
		root.push_input(_tab())
		var current := controls.pointer.current
		check(current != null and not current.miniature and not current.cycle_team.is_valid(),
			"Tab never selects a helper miniature or +N badge")
		seen.append(current.key if current else "")
	check(seen == ["lead_a", "lead_b", "lead_a", "lead_b"], "Tab wraps across lead agents only")

	root.push_input(_tab(true))
	check(controls.pointer.current != null and controls.pointer.current.key == "lead_a",
		"Shift+Tab reverses across lead agents only")

	# Direct gaze still reaches helpers and the +N badge up close.
	var mini_node: Node3D = team["mini_0"]
	var badge_node: Node3D = team["+N"]
	var origin := mini_node.global_position + Vector3(0, 0.2, 1.2)
	var hit_mini := controls.pointer.hit(origin, (mini_node.global_position - origin).normalized())
	check(hit_mini != null and hit_mini.key == "mini_0" and hit_mini.miniature,
		"direct gaze still hits helper miniatures")
	var badge_origin := badge_node.global_position + Vector3(0, 0.2, 1.2)
	var hit_badge := controls.pointer.hit(badge_origin, (badge_node.global_position - badge_origin).normalized())
	check(hit_badge != null and hit_badge.cycle_team.is_valid(),
		"direct gaze still hits the +N badge")
	_unmount()


func _focus_office(count := 1) -> Camera3D:
	var agents := {}
	for i in count:
		var key := "lead_%02d" % i
		agents[key] = {"key": key, "label": key, "machineId": "m1", "workspaceId": key, "attention": "working"}
	_mount(agents)
	session.graphics.preset = "ultra"
	session.reduced_motion = false
	return controls.walk.eye


func test_tab_samples_live_gaze_only_at_the_start_of_a_forward_cycle() -> void:
	_mount({"a": {"key": "a", "label": "Atlas", "machineId": "m1"},
		"b": {"key": "b", "label": "Beryl", "machineId": "m1"},
		"c": {"key": "c", "label": "Cleo", "machineId": "m1"}})
	session.reduced_motion = false
	var eye := controls.walk.eye
	var desk := loader.binder.desk_for_agent("b")
	loader.user.global_position = desk.to_global(Vector3(0, 0, 2.5))
	eye.look_at(desk.to_global(Vector3.UP))
	var pointer := controls.pointer
	root.push_input(_tab())
	check(pointer.current.key == "b", "Tab uses the live camera before a frame or dwell")
	root.push_input(_tab())
	check(pointer.current.key == "c", "a second Tab advances before the camera turns")
	controls.advance(0.005)
	root.push_input(_tab())
	check(pointer.current.key == "a", "Tab wraps during the automatic turn")
	root.push_input(_tab(true))
	check(pointer.current.key == "c", "Shift+Tab wraps backward")

	var motion := InputEventMouseMotion.new()
	motion.screen_relative = Vector2.ONE
	root.push_input(motion)
	root.push_input(_tab())
	check(pointer.current.key == "b", "mouse look restarts from gaze")
	Input.action_press("look_right")
	controls.advance(0.016)
	Input.action_release("look_right")
	root.push_input(_tab())
	check(pointer.current.key == "b", "stick look restarts from gaze")
	root.push_input(motion)
	root.push_input(_tab(true))
	check(pointer.current.key == "c", "fresh Shift+Tab starts at the last lead")
	_unmount()


func test_tab_can_start_on_a_visible_agent_whose_desk_center_is_offscreen() -> void:
	_mount({"a": {"key": "a", "label": "Atlas", "machineId": "m1"},
		"b": {"key": "b", "label": "Beryl", "machineId": "m1"}})
	var eye := controls.walk.eye
	var original_size := root.size
	root.size = Vector2i(1920, 1080)
	var desk := loader.binder.desk_for_agent("b")
	loader.user.global_position = desk.to_global(Vector3(1.35, 0, 1.25))
	eye.fov = 63
	eye.global_basis = desk.global_basis * Basis.from_euler(Vector3(-9, -17, 0) * PI / 180)
	var face := desk.to_global(Vector3(0.56, 1.15, -0.63))
	var center := desk.to_global(Desktop.AGENT_BOUNDS_CENTER)
	check(not eye.is_position_in_frustum(center) and eye.is_position_in_frustum(face), "only the agent is in view")
	root.push_input(_tab())
	check(controls.pointer.current.key == "b", "Tab prefers visible Beryl over offscreen Atlas")
	controls.pointer.select(null)
	controls.pointer.walls.append(desk.global_transform * AABB(Vector3(-0.4, 0, 0.65), Vector3(2, 3, 0.1)))
	root.push_input(_tab())
	check(controls.pointer.current.key == "a", "a wall in front of Beryl restores list fallback")
	root.size = original_size
	_unmount()


func test_tab_sees_the_carrel_agent_through_the_library_entrance() -> void:
	var agents := {}
	for i in 12:
		var key := "lead_%02d" % i
		agents[key] = {"key": key, "label": key, "machineId": "m1", "workspaceId": "library"}
	_mount(agents)
	var eye := controls.walk.eye
	loader.user.global_position = Vector3(-12.8, 0, 2.5)
	eye.rotation_degrees = Vector3(1.84, 86.76, 0)
	var desk := loader.binder.stations[10].desk
	var center := desk.to_global(Desktop.AGENT_BOUNDS_CENTER)
	var face := desk.to_global(Vector3(0.56, 1.15, -0.63))
	var origin := eye.global_position
	var pointer := controls.pointer
	check(eye.is_position_in_frustum(center) and not pointer.hit(origin, origin.direction_to(center), true),
		"the partition hides the desk center")
	var visible := pointer.hit(origin, origin.direction_to(face), true)
	check(visible and visible.tabbable and visible.desk == desk, "the agent is visible through the entrance")
	root.push_input(_tab())
	check(pointer.current == visible, "Tab selects the visible agent in carrel 11")
	_unmount()


func test_tabletop_retains_only_visible_focus_without_expanding_the_pointer() -> void:
	var eye := _focus_office(12)
	var pointer := controls.pointer
	for index: int in [0, 8]:
		var desk := loader.binder.stations[index].desk
		loader.user.global_position = desk.to_global(Vector3(0, 0, 1.5))
		var edge := desk.to_global(Vector3(-0.75, 1.04, 0))
		eye.look_at(edge)
		controls.advance(1.0)
		check(not eye.attributes, "the tabletop alone cannot acquire focus")
		var monitor := desk.to_global(Vector3.UP)
		eye.look_at(monitor)
		controls.advance(1.0)
		eye.look_at(edge)
		var ray := -eye.global_basis.z
		check(not pointer.hit(eye.global_position, ray), "the blotter is not clickable")
		controls.advance(0.1)
		var lens := eye.attributes as CameraAttributesPractical
		check(lens and lens.dof_blur_amount > 0.064, "looking across the desk keeps full focus")
		var block := AABB(eye.global_position + ray * 0.6 - Vector3.ONE * 0.1, Vector3.ONE * 0.2)
		pointer.walls.append(block)
		controls.advance(1.0)
		check(not eye.attributes, "a nearer partition blocks the work area")
		pointer.walls.pop_back()
		eye.look_at(monitor)
		controls.advance(1.0)
		eye.look_at(edge)
		pointer.targets.append(Desktop.Target.new(block.get_center(), block.size))
		controls.advance(1.0)
		check(not eye.attributes, "a nearer target also blocks the work area")
		pointer.targets.pop_back()
	_unmount()


func test_a_new_desk_earns_focus_but_a_glance_back_needs_no_dwell() -> void:
	var eye := _focus_office(12)
	var near := loader.binder.stations[4].desk
	var far_desk := loader.binder.stations[6].desk
	loader.user.global_position = near.to_global(Vector3(0, 0, 1.8))
	var reference := 0.0
	for rate: int in [30, 60, 120, 240]:
		eye.look_at(near.to_global(Vector3.UP))
		for frame in rate:
			controls.advance(1.0 / rate)
		var lens := eye.attributes as CameraAttributesPractical
		var plane := lens.dof_blur_far_distance
		var amount := lens.dof_blur_amount
		var room := loader.world.get_node("WorldEnvironment") as WorldEnvironment
		room.camera_attributes.exposure_multiplier += 0.05
		eye.look_at(far_desk.to_global(Vector3.UP))
		for frame in range(rate / 10):
			controls.advance(1.0 / rate)
		check(is_equal_approx(lens.exposure_multiplier, room.camera_attributes.exposure_multiplier), "daylight during dwell")
		check(is_equal_approx(lens.dof_blur_far_distance, plane), "100 ms glance leaves the plane alone")
		check(lens.dof_blur_amount > 0.85 * amount, "no sharp pulse during a glance")
		var low := lens.dof_blur_amount
		eye.look_at(near.to_global(Vector3.UP))
		controls.advance(0.05)
		check(lens.dof_blur_amount >= low, "returning to the same desk recovers immediately")
		controls.advance(1.0)
		eye.look_at(far_desk.to_global(Vector3.UP))
		var largest_step := 0.0
		var minimum := amount
		for frame in range(rate / 2):
			var depth := lens.dof_blur_far_distance
			controls.advance(1.0 / rate)
			largest_step = maxf(largest_step, absf(lens.dof_blur_far_distance - depth))
			minimum = minf(minimum, lens.dof_blur_amount)
		check(largest_step < 9.0 / rate, "no single-frame jump to the farther back edge")
		check(lens.dof_blur_far_distance > -eye.to_local(far_desk.to_global(Vector3(0, 0.6, -1))).z,
			"the new work area is sharp once acquired")
		if rate == 30:
			reference = lens.dof_blur_amount
		check(absf(lens.dof_blur_amount - reference) < 0.0001, "same transition at %d Hz" % rate)
		controls.advance(1.0)
		check(minimum >= lens.dof_blur_amount, "a handoff never dips below both strengths")
	_unmount()


func test_ultra_desk_focus_follows_sight_not_tab_selection() -> void:
	_mount({"a": {"key": "a", "label": "Atlas", "machineId": "m1", "attention": "working"}})
	session.graphics.preset = "ultra"
	session.reduced_motion = false
	var eye := controls.walk.eye
	var desk := loader.binder.desk_for_agent("a")
	var room := loader.world.get_node("WorldEnvironment") as WorldEnvironment
	var shared := room.camera_attributes as CameraAttributesPractical
	loader.user.global_position = desk.to_global(Vector3(0, 0, 4.2))
	controls._input(_tab())
	controls.advance(1.0)
	check(controls.pointer.current.desk == desk and not eye.attributes, "distant Tab selection stays clear")
	loader.user.global_position = desk.to_global(Vector3(0, 0, 1.5))
	controls.pointer.walls.append(AABB(desk.to_global(Vector3(-1, 0, 0.7)), Vector3(2, 3, 0.1)))
	controls.advance(1.0)
	check(not eye.attributes, "Tab cannot focus through a wall")
	controls.pointer.walls.pop_back()
	controls.advance(0.05)
	check(not eye.attributes, "a passing glance stays clear")
	controls.advance(0.95)
	var lens := eye.attributes as CameraAttributesPractical
	check(lens and lens.dof_blur_far_enabled and not lens.dof_blur_near_enabled, "only distant scenery softens")
	check(not shared.dof_blur_far_enabled, "other cameras keep the clear room")
	if lens:
		var close := lens.dof_blur_amount
		check(close >= 0.05 and close <= 0.07 and lens.dof_blur_far_transition >= 3.0, "gentle far gradient")
		loader.world.get_node("Atmosphere").call("capture", 12.0, &"clear", true)
		loader.user.global_position = desk.to_global(Vector3(0, 0, 3.1))
		controls.advance(1.0)
		check(lens.dof_blur_amount > 0 and lens.dof_blur_amount < close, "strength falls with distance")
		check(is_equal_approx(lens.exposure_multiplier, shared.exposure_multiplier), "follows daylight")
		var far_corner := desk.to_global(Vector3(-1.07, 0.7, -0.42))
		check(lens.dof_blur_far_distance > -eye.to_local(far_corner).z, "even the back edge stays sharp")
		var plane := lens.dof_blur_far_distance
		loader.user.global_position = desk.to_global(Vector3(0, 0, 6))
		controls.advance(0.016)
		check(is_equal_approx(plane, lens.dof_blur_far_distance), "a distant hit cannot snap the plane during fade-out")
		var amount := lens.dof_blur_amount
		controls._look(Vector2(PI, 0))
		controls.advance(0.03)
		check(eye.attributes == lens and lens.dof_blur_amount > 0 and lens.dof_blur_amount < amount, "ease out")
		controls.advance(1.0)
		check(not eye.attributes, "roaming restores the room lens")
		var seat := desk.get_node("focus_camera") as Camera3D
		controls.walk.sit(seat, "a")
		controls.advance(1.0)
		lens = eye.attributes as CameraAttributesPractical
		check(lens and lens.dof_blur_amount > 0 and lens.dof_blur_amount < close, "seated reading gets less blur")
		check(eye.attributes and lens.dof_blur_far_distance > -eye.to_local(desk.to_global(Vector3(0.56, 1, -0.9))).z,
			"the far stool stays sharp while reading")
		card.show()
		check(not eye.attributes, "settings clear the live lens")
		card.hide()
		controls.advance(1.0)
		session.reduced_motion = true
		controls.advance(0.01)
		check(not eye.attributes, "reduced motion clears focus immediately")
		session.reduced_motion = false
		session.graphics.preset = "high"
		controls.advance(1.0)
		check(not eye.attributes, "no blur below Ultra")
		session.graphics.preset = "ultra"
		controls.advance(1.0)
		check(eye.attributes != null, "resume while seated")
		session.reduced_motion = true
		loader.switch_to(&"testbench")
		check(not eye.attributes, "the persistent camera carries no lens into another world")
	_unmount()


func test_focus_builds_at_high_refresh_and_holds_through_standing_up() -> void:
	_mount({"a": {"key": "a", "label": "Atlas", "machineId": "m1", "attention": "working"}})
	session.graphics.preset = "ultra"
	session.reduced_motion = false
	var eye := controls.walk.eye
	var desk := loader.binder.desk_for_agent("a")
	loader.user.global_position = desk.to_global(Vector3(0, 0, 3.25))
	var reference := 0.0
	for rate: int in [60, 240]:
		eye.look_at(desk.to_global(Vector3(0, 1.15, 0)))
		for frame in rate:
			controls.advance(1.0 / rate)
		var lens := eye.attributes as CameraAttributesPractical
		var amount := lens.dof_blur_amount if lens else 0.0
		if rate == 60:
			reference = amount
		check(amount > 0.0 and absf(amount - reference) < 0.0001, "same soft background at %d FPS" % rate)
		eye.rotate_y(PI)
		controls.advance(1.0)
	loader.user.global_position = desk.to_global(Vector3(0, 0, 1.5))
	eye.look_at(desk.to_global(Vector3(0, 1.15, 0)))
	controls.walk.sit(desk.get_node("focus_camera") as Camera3D, "a")
	controls.advance(1.0)
	controls.walk.leave()
	var minimum := INF
	for frame in 45:
		controls.advance(1.0 / 60)
		var lens := eye.attributes as CameraAttributesPractical
		minimum = minf(minimum, lens.dof_blur_amount if lens else 0.0)
	check(minimum > 0.025, "standing up facing the same desk never loses focus")
	_unmount()


func test_translucent_menus_ease_out_and_resume_only_an_unchanged_view() -> void:
	var eye := _focus_office(13)
	var desk := loader.binder.stations[0].desk
	loader.user.global_position = desk.to_global(Vector3(0, 0, 1.5))
	eye.look_at(desk.to_global(Vector3.UP))
	for code: Key in [KEY_F, KEY_A]:
		controls.advance(1.0)
		var chord := _tab(true)
		chord.ctrl_pressed = true
		chord.keycode = code
		root.push_input(chord)
		var lens := eye.attributes as CameraAttributesPractical
		check(lens and lens.dof_blur_amount > 0.064, "opening a menu does not snap focus off")
		controls.advance(0.06)
		check(lens and lens.dof_blur_amount > 0.01 and lens.dof_blur_amount < 0.055, "ease out with shade")
		controls.advance(0.3)
		check(not eye.attributes, "overlay settles on the room lens")
		root.push_input(chord)
		controls.advance(0.05)
		lens = eye.attributes as CameraAttributesPractical
		check(lens and lens.dof_blur_amount > 0.001 and lens.dof_blur_amount < 0.05, "resume without fresh dwell")
	controls.advance(1.0)
	controls._open_floors()
	controls.advance(0.3)
	eye.look_at(desk.to_global(Vector3(0.2, 1.1, 0)))
	controls.picker.close()
	controls.advance(0.05)
	check(not eye.attributes, "changed camera must dwell even on the same desk")
	controls.advance(1.0)
	controls._open_agents()
	controls.advance(0.3)
	var replacement := CameraAttributesPractical.new()
	eye.attributes = replacement
	controls.advance(0.1)
	controls.palette.close()
	check(eye.attributes == replacement, "never overwrite another lens")
	eye.attributes = null
	controls.advance(0.05)
	check(not eye.attributes, "a replacement lens discards paused focus")
	controls.advance(1.0)
	controls._open_floors()
	controls._travel(2)
	check(not eye.attributes, "an actual ride clears immediately")
	_unmount()


func test_quick_travel_changes_lenses_only_under_cover() -> void:
	var eye := _focus_office(13)
	var map := _navigation_map()
	var binder := loader.binder
	var desk := binder.stations[0].desk
	loader.user.global_position = desk.to_global(Vector3(0, 0, 1.5))
	eye.look_at(desk.to_global(Vector3.UP))
	controls.advance(1.0)
	var interact := _tab()
	interact.keycode = KEY_E
	root.push_input(interact)
	var lens := eye.attributes as CameraAttributesPractical
	check(controls._fade.visible and lens and lens.dof_blur_amount > 0.064, "E holds the outgoing view")
	controls.advance(5.0 / 60)
	var escape := _tab()
	escape.keycode = KEY_ESCAPE
	root.push_input(escape)
	check(not controls._fade.visible and eye.attributes == lens and lens.dof_blur_amount > 0.064,
		"Escape before cover preserves the outgoing desk")
	controls.advance(8.0 / 60)
	check(eye.attributes == lens and lens.dof_blur_amount > 0.064, "no fresh dwell after cancelling")
	root.push_input(interact)
	controls.advance(0.16)
	check(eye.attributes and not controls.walk.seated, "still focused before cover")
	controls.advance(0.04)
	lens = eye.attributes as CameraAttributesPractical
	check(controls.walk.seated and lens and is_equal_approx(lens.dof_blur_amount, 0.032),
		"the destination has reading focus before reveal")
	controls.advance(0.30)
	var other := ""
	for key: String in session.mirror.agents:
		if binder.seating.location(key).x == 2:
			other = key
	controls._jump_to(other)
	controls.advance(0.1)
	check(eye.attributes and binder.current_floor == 1, "jump holds the outgoing seat")
	controls.advance(0.1)
	check(binder.current_floor == 2 and controls.walk.standing and session.desk_agent_key.is_empty()
		and not eye.attributes and controls._fade.visible, "jump clears the reading lens under cover")
	controls.advance(0.30)
	_check_jump(other)
	check(not eye.attributes, "reveal waits for roaming dwell")
	controls.advance(1.0)
	lens = eye.attributes as CameraAttributesPractical
	check(lens and lens.dof_blur_amount > 0.064, "standing gaze acquires close focus after reveal")
	controls._fade_to(controls._rows)
	controls.advance(0.20)
	check(not eye.attributes and not controls.walk.seated, "no desk lens on arrival at the board")
	controls.advance(0.30)
	controls._jump_to(other)
	session.mirror.agents[other].terminalId = "replaced"
	controls.advance(0.20)
	check(not eye.attributes and not controls.walk.seated and not controls._fade.visible,
		"retargeting during cover cannot install a lens")
	session.reduced_motion = true
	controls._jump_to(other)
	check(not eye.attributes, "synchronous travel never primes a reduced motion lens")
	_unmount()
	NavigationServer3D.free_rid(map)


func test_retreat_during_a_desk_switch_keeps_depth_continuous() -> void:
	var eye := _focus_office(12)
	var map := _navigation_map()
	var near := loader.binder.stations[4].desk
	var far_desk := loader.binder.stations[6].desk
	loader.user.global_position = near.to_global(Vector3(0, 0, 1.8))
	eye.look_at(near.to_global(Vector3.UP))
	controls.advance(1.0)
	eye.look_at(far_desk.to_global(Vector3.UP))
	controls.advance(10.0 / 60)
	var lens := eye.attributes as CameraAttributesPractical
	var largest_step := 0.0
	Input.action_press("back")
	for frame in 16:
		var depth := lens.dof_blur_far_distance
		controls.advance(1.0 / 60)
		largest_step = maxf(largest_step, absf(lens.dof_blur_far_distance - depth))
	Input.action_release("back")
	check(largest_step < 0.20, "largest retreat step during handoff: %.3f m" % largest_step)
	check(lens.dof_blur_far_distance > -eye.to_local(far_desk.to_global(Vector3(0, 0.6, -1))).z,
		"the fading lens still reaches the new desk's back edge")
	_unmount()
	NavigationServer3D.free_rid(map)


func test_focus_matches_the_seat_ease_unless_already_retreating() -> void:
	var eye := _focus_office()
	var map := _navigation_map()
	var walk := controls.walk
	var desk := loader.binder.desk_for_agent("lead_00")
	walk.body.global_position = desk.to_global(Vector3(0, 0, 1.5))
	eye.look_at(desk.to_global(Vector3.UP))
	controls.advance(1.0)
	var lens := eye.attributes as CameraAttributesPractical
	for retreat: bool in [false, true]:
		walk.sit(desk.get_node("focus_camera") as Camera3D, "lead_00")
		controls.advance(walk.SIT_SECONDS / 2)
		check(absf(lens.dof_blur_amount - 0.0485) < 0.001, "halfway to reading strength at mid-sit")
		controls.advance(walk.SIT_SECONDS / 2)
		walk.leave()
		if retreat:
			Input.action_press("back")
			var previous := lens.dof_blur_amount
			var far_edge := desk.to_global(Vector3(0, 0.6, -1))
			var sharp := true
			for frame in 36:
				controls.advance(1.0 / 60)
				check(lens.dof_blur_amount <= previous, "backing away never strengthens focus")
				if lens.dof_blur_amount > 0 and lens.dof_blur_far_distance < -eye.to_local(far_edge).z:
					sharp = false
				previous = lens.dof_blur_amount
			Input.action_release("back")
			check(sharp, "the far edge stays sharp as the seat lens fades")
			check(not eye.attributes, "clear by the time the camera stands")
		else:
			controls.advance(walk.SIT_SECONDS / 2)
			check(absf(lens.dof_blur_amount - 0.0485) < 0.001, "stationary rise matches the camera")
			controls.advance(walk.SIT_SECONDS / 2)
	_unmount()
	NavigationServer3D.free_rid(map)


func test_fixed_view_walk_by_stays_clear_but_approaching_focuses() -> void:
	_mount({"a": {"key": "a", "label": "Atlas", "machineId": "m1", "attention": "working"}})
	session.graphics.preset = "ultra"
	session.reduced_motion = false
	var walk := controls.walk
	var desk := loader.binder.desk_for_agent("a")
	var map := _navigation_map()
	for action: String in ["right", "back", "forward+right", "forward+left", "forward"]:
		walk.stop()
		walk.eye.global_rotation = Vector3(0, PI, 0)
		controls.advance(1.0)
		var start := Vector3(0, 0, 1.55)
		match action:
			"right": start.x = -1.7
			"forward+right": start = Vector3(-1.7, 0, 4.3)
			"forward+left": start = Vector3(1.7, 0, 4.3)
			"forward": start.z = 3.95
		walk.body.global_position = desk.to_global(start)
		var keys := action.split("+")
		walk.eye.global_rotation_degrees = Vector3(-14 if keys.size() == 2 else -20, 0, 0)
		for key in keys:
			Input.action_press(key)
		var peak := 0.0
		for frame in 210:
			controls.advance(1.0 / 60)
			var lens := walk.eye.attributes as CameraAttributesPractical
			if lens:
				peak = maxf(peak, lens.dof_blur_amount)
		for key in keys:
			Input.action_release(key)
		check(walk.body.global_position.distance_to(desk.to_global(start)) > 2, "walked " + action)
		check(peak > 0.05 if action == "forward" else peak == 0.0, "%s peak blur %.5f" % [action, peak])
	walk.stop()
	var close := (walk.eye.attributes as CameraAttributesPractical).dof_blur_amount
	Input.action_press("back")
	controls.advance(1.0 / 60)
	Input.action_release("back")
	var fading := walk.eye.attributes as CameraAttributesPractical
	check(fading and fading.dof_blur_amount > 0 and fading.dof_blur_amount < close, "retreat eases existing focus out")
	_unmount()
	NavigationServer3D.free_rid(map)


func test_tab_skips_orphan_helper_seated_at_desk() -> void:
	var roster := {
		"orphan": {"key": "orphan", "label": "Subagent", "machineId": "m1", "workspaceId": "w1",
			"workspaceLabel": "Garden", "paneId": "p1", "terminalId": "t1", "agentKind": "pi",
			"helper": true, "parentKey": null, "freshness": "live"},
	}
	_mount(roster)
	check(loader.binder.desk_for_agent("orphan") != null, "orphan helper is seated at a desk")
	root.push_input(_tab())
	check(controls.pointer.current == null, "Tab skips orphan helper agents too")
	_unmount()


func test_roaming_gaze_subtly_highlights_desk_nameplate_without_tab_side_effects() -> void:
	_mount({
		"a": {"key": "a", "label": "Atlas", "machineId": "m1", "workspaceId": "w1",
			"workspaceLabel": "Garden", "paneId": "p1", "terminalId": "t1", "agentKind": "codex",
			"freshness": "live", "attention": "idle"},
	})
	session.comfort.values.reduce_motion = false
	session.comfort.changed.emit()
	var desk := loader.binder.desk_for_agent("a")
	var plate := desk.get_node("nameplate") as Node3D
	var title := plate.get_node("Inscription") as Label3D
	var status := plate.get_node("Status") as Label3D
	var base_title := Color(title.modulate.r, title.modulate.g, title.modulate.b, 1.0)
	var base_status := Color(status.modulate.r, status.modulate.g, status.modulate.b, 1.0)
	var rest_y := plate.position.y
	var plate_meshes: Array[MeshInstance3D] = []
	for node in desk.find_children("SM_Plate*", "MeshInstance3D", true, false):
		plate_meshes.append(node as MeshInstance3D)
	check(plate_meshes.size() == 3, "three SM_Plate LODs on desk")
	var monitor := desk.get_node("monitor_surface") as MeshInstance3D
	var eye := controls.walk.eye
	loader.user.global_position = desk.to_global(Vector3(0, 0, 2.2))
	eye.look_at(desk.to_global(Vector3(0, 1.1, 0)))
	controls.advance(0.07)
	check(controls.pointer.current == null, "gaze never selects pointer target")
	check(is_equal_approx(plate.position.y, rest_y), "gaze never lifts the nameplate")
	check(monitor.material_overlay == null, "gaze never applies rim overlay to non-plate meshes")
	var mid_g := title.modulate.g
	check(mid_g > base_title.g and mid_g < Desktop.PLATE_GAZE_NAME_TINT.g, "gaze eases title tint smoothly")
	for mesh in plate_meshes:
		check(mesh.material_overlay == controls._plate_sheen, "plate LOD gets subtle gaze sheen")
	controls.advance(0.1)
	check(is_equal_approx(title.modulate.g, Desktop.PLATE_GAZE_NAME_TINT.g) and is_equal_approx(title.modulate.a, 1.0),
		"gaze settles at warm ivory tint with full alpha")
	check(is_equal_approx(status.modulate.g, Desktop.PLATE_GAZE_STATUS_TINT.g) and is_equal_approx(status.modulate.a, 1.0),
		"status label gently brightens too")
	# Handoff to Tab swaps cleanly to Tab's highlight without leaving gaze state behind.
	root.push_input(_tab())
	check(controls.pointer.current != null and plate.position.y > rest_y, "Tab applies full selection highlight")
	check(is_equal_approx(title.modulate.g, base_title.g), "Tab clears gaze tint cleanly")
	for mesh in plate_meshes:
		check(mesh.material_overlay != null and mesh.material_overlay != controls._plate_sheen, "Tab owns plate overlay")
	# Looking away and canceling Tab restores clean resting state.
	controls._look(Vector2(0.01, 0.0))
	eye.look_at(desk.to_global(Vector3(0, 0.25, 0)))
	controls.advance(0.05)
	check(is_equal_approx(title.modulate.g, base_title.g) and is_equal_approx(status.modulate.g, base_status.g),
		"looking away restores exact base RGB")
	for mesh in plate_meshes:
		check(mesh.material_overlay == null, "looking away clears plate overlay")
	# Re-gazing in reduced motion applies immediately; menu open and focus loss clear immediately.
	session.comfort.values.reduce_motion = true
	session.comfort.changed.emit()
	eye.look_at(desk.to_global(Vector3(0, 1.1, 0)))
	controls.advance(0.016)
	check(is_equal_approx(title.modulate.g, Desktop.PLATE_GAZE_NAME_TINT.g), "reduced motion highlights immediately")
	controls._open_agents()
	check(is_equal_approx(title.modulate.g, base_title.g) and plate_meshes[0].material_overlay == null,
		"opening menu clears plate gaze highlight")
	controls.palette.close()
	controls.advance(0.016)
	check(is_equal_approx(title.modulate.g, Desktop.PLATE_GAZE_NAME_TINT.g), "closing menu resumes plate gaze")
	controls.notification(MainLoop.NOTIFICATION_APPLICATION_FOCUS_OUT)
	check(is_equal_approx(title.modulate.g, base_title.g) and plate_meshes[0].material_overlay == null,
		"window blur clears plate gaze highlight")
	# Dimmed vacant/away desk preserves 0.5 alpha while tinting RGB.
	var vacant := loader.binder.stations[1].desk
	var vacant_title := vacant.get_node("nameplate/Inscription") as Label3D
	check(is_equal_approx(vacant_title.modulate.a, 0.5), "vacant desk starts dimmed")
	loader.user.global_position = vacant.to_global(Vector3(0, 0, 2.2))
	eye.look_at(vacant.to_global(Vector3(0, 1.1, 0)))
	controls.advance(0.016)
	check(is_equal_approx(vacant_title.modulate.a, 0.5), "vacant gaze preserves dimmed alpha")
	_unmount()
