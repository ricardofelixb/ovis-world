extends "res://tests/case.gd"

const Pointer = preload("res://core/interaction/pointer.gd")
const Interactable = preload("res://core/interaction/interactable.gd")
const Desktop = preload("res://core/interaction/desktop.gd")
const Team = preload("res://core/presentation/desk_team.gd")
const DESK = preload("res://worlds/meridian/desk/hero_desk.tscn")
const Floor = preload("res://worlds/meridian/floor.gd")


func test_devices_share_activation_and_reading_order() -> void:
	var pointer := Pointer.new()
	var a := Interactable.new(Vector3(0, 0, -5), Vector3.ONE)
	var b := Interactable.new(Vector3(0, 0, -2), Vector3.ONE)
	pointer.targets.assign([a, b])
	var events: Array[String] = []
	a.hovered.connect(func() -> void: events.append("over"))
	a.unhovered.connect(func() -> void: events.append("out"))
	b.activated.connect(func() -> void: events.append("activate"))
	b.focused.connect(func() -> void: events.append("focus"))
	b.unfocused.connect(func() -> void: events.append("leave"))
	pointer.cycle(1)
	check(pointer.current == a, "first Tab selects the desk")
	pointer.cycle(-1)
	pointer.activate()
	pointer.focus(b)
	pointer.focus(b)
	pointer.focus(null)
	check(events == ["over", "out", "activate", "focus", "leave"], "one signal per transition")
	check(pointer.hit(Vector3.ZERO, Vector3.FORWARD) == b, "nearest target occludes the far one")
	check(pointer.hit(Vector3.ZERO, Vector3.UP) == null, "empty space")


func test_cycle_skips_non_tabbable_targets_while_gaze_still_hits_them() -> void:
	var pointer := Pointer.new()
	var agent_a := Interactable.new(Vector3(-3, 0, -5), Vector3.ONE)
	var vacant := Interactable.new(Vector3(0, 0, -2), Vector3.ONE)
	vacant.tabbable = false
	var agent_b := Interactable.new(Vector3(3, 0, -5), Vector3.ONE)
	pointer.targets.assign([agent_a, vacant, agent_b])
	pointer.cycle(1)
	check(pointer.current == agent_a, "first Tab selects first agent")
	pointer.cycle(1)
	check(pointer.current == agent_b, "Tab skips vacant desk")
	pointer.cycle(1)
	check(pointer.current == agent_a, "Tab wraps across agents only")
	pointer.cycle(-1)
	check(pointer.current == agent_b, "Shift+Tab reverses across agents only")
	check(pointer.hit(Vector3.ZERO, Vector3.FORWARD) == vacant, "gaze still hits non-tabbable targets")
	agent_a.tabbable = false
	agent_b.tabbable = false
	pointer.cycle(1)
	check(pointer.current == null, "Tab clears selection when no tabbable agents exist")


## Rooms 0 and 2 share a workspace; room 1 between them belongs to another.
func _rooms() -> Pointer:
	var pointer := Pointer.new()
	for spec: String in ["a0", "b0", "c0", "d1", "e1", "f2", "g2"]:
		var target := Interactable.new(Vector3.ZERO, Vector3.ONE)
		target.key = spec[0]
		target.room = int(spec[1])
		target.workspace = ["m", "other" if target.room == 1 else "garden"]
		pointer.targets.append(target)
	return pointer


func _walk(pointer: Pointer, direction: int, count: int) -> String:
	var seen := ""
	for _i in count:
		pointer.cycle(direction)
		seen += pointer.current.key
	return seen


func test_tab_finishes_its_room_then_the_workspace_then_the_floor() -> void:
	var pointer := _rooms()
	pointer.room = 1
	check(_walk(pointer, 1, 8) == "defgabcd", "a tour starts in the player's room and wraps")
	pointer.select(null)
	pointer.room = 0
	check(_walk(pointer, 1, 8) == "abcfgdea", "rooms of the same workspace come before a nearer one")
	pointer.select(null)
	check(_walk(pointer, -1, 8) == "cbagfedc", "Shift+Tab mirrors the tour")
	pointer.select(pointer.targets[1])
	check(_walk(pointer, 1, 3) == "caf", "starting mid-room still covers the whole room")
	pointer.select(pointer.targets[1])
	check(_walk(pointer, -1, 3) == "acg", "backward from mid-room does too")
	pointer.select(null)
	pointer.cycle(1)
	check(_walk(pointer, -1, 1) == "c", "turning back at the start stays in the room")
	for empty: int in [-1, 5]:
		pointer.select(null)
		pointer.room = empty
		check(_walk(pointer, 1, 1) == "a", "without leads in the room, any lead can start")


func test_first_tab_prefers_a_direct_distant_hit_over_a_more_centered_desk() -> void:
	var eye := Camera3D.new()
	(Engine.get_main_loop() as SceneTree).root.add_child(eye)
	var pointer := Pointer.new()
	var centered := Interactable.new(Vector3(-0.65, 0, -24), Vector3.ONE)
	var direct := Interactable.new(Vector3(0.45, 0, -14), Vector3.ONE)
	for target: Interactable in [centered, direct]:
		target.max_distance = Desktop.DESK_MAX_DISTANCE
	pointer.targets.assign([centered, direct])
	pointer.cycle(1, eye)
	check(pointer.current == direct, "the reticle clips the edge of the nearer desk beyond 12 m")
	check(not pointer.hit(Vector3.ZERO, Vector3.FORWARD), "gaze respects an explicit target range")
	eye.free()


func test_first_tab_ranks_only_visible_leads_by_screen_distance() -> void:
	var eye := Camera3D.new()
	(Engine.get_main_loop() as SceneTree).root.add_child(eye)
	var pointer := Pointer.new()
	var behind := Interactable.new(Vector3(0, 0, 3), Vector3.ONE)
	var side := Interactable.new(Vector3(1, 0, -3), Vector3.ONE)
	var far_desk := Interactable.new(Vector3(-1.5, 0, -10), Vector3.ONE)
	far_desk.max_distance = Desktop.DESK_MAX_DISTANCE
	pointer.targets.assign([behind, side, far_desk])
	pointer.cycle(1, eye)
	check(pointer.current == far_desk, "the farther desk is closer to the reticle on screen")
	pointer.select(null)
	pointer.walls.append(AABB(Vector3(-2, -1, -5), Vector3(2.1, 2, 0.1)))
	pointer.cycle(1, eye)
	check(pointer.current == side, "a partition hides the preferred desk")
	pointer.select(null)
	pointer.walls.clear()
	var nearer := Interactable.new(Vector3(-1, 0, -4), Vector3.ONE)
	pointer.targets.append(nearer)
	pointer.cycle(1, eye)
	check(pointer.current == nearer, "the nearer desk obscures the farther desk's center")
	pointer.select(null)
	var offscreen := Interactable.new(Vector3(0, 10, -3), Vector3.ONE)
	pointer.targets.assign([behind, offscreen])
	pointer.cycle(1, eye)
	check(pointer.current == behind, "an empty view falls back to list order")
	eye.free()


func test_opaque_partitions_block_gaze_while_glass_studio_panels_stay_clear() -> void:
	check(Floor.OPAQUE_PARTITIONS.size() == 2, "library partition and jamb stay opaque")
	check(Floor.GLASS_PARTITIONS.size() == 4, "studio returns and entrance sidelights are glass")
	check(Floor.PARTITIONS == Floor.OPAQUE_PARTITIONS + Floor.GLASS_PARTITIONS, "navmesh uses every partition")
	var pointer := Pointer.new()
	for wall: Rect2 in Floor.OPAQUE_PARTITIONS:
		var face := wall.grow(-0.38)
		pointer.walls.append(AABB(Vector3(face.position.x, 0, face.position.y), Vector3(face.size.x, 3, face.size.y)))
	var carrel := Interactable.new(Vector3(-21.2, 1.0, -3.65), Vector3(2.2, 1.6, 1.6))
	var east_studio := Interactable.new(Vector3(-5.4, 1.0, -3.65), Vector3(2.2, 1.6, 1.6))
	var west_studio := Interactable.new(Vector3(-9.6, 1.0, -3.65), Vector3(2.2, 1.6, 1.6))
	var south_studio := Interactable.new(Vector3(-5.4, 1.0, 1.25), Vector3(2.2, 1.6, 1.6))
	pointer.targets.assign([carrel, east_studio, west_studio, south_studio])
	# Library partition still blocks gaze from the salon into the carrels.
	var from_salon := Vector3(-15.0, 1.65, -3.65)
	check(pointer.hit(from_salon, from_salon.direction_to(carrel.bounds.get_center())) == null,
		"opaque library partition blocks gaze")
	# Glass returns allow gaze from both the lobby and the salon.
	var from_lobby := Vector3(-1.5, 1.65, -1.0)
	check(pointer.hit(from_lobby, from_lobby.direction_to(east_studio.bounds.get_center())) == east_studio,
		"east glass return allows gaze")
	check(pointer.hit(from_salon, from_salon.direction_to(west_studio.bounds.get_center())) == west_studio,
		"west glass return allows gaze")
	# Studio entrance sidelight allows gaze from the gallery.
	var from_gallery := Vector3(-5.4, 1.65, 4.8)
	check(pointer.hit(from_gallery, from_gallery.direction_to(south_studio.bounds.get_center())) == south_studio,
		"studio entrance glass allows gaze")
	# Navigation mesh still blocks walking through glass partitions.
	var nav := Floor.new()
	var verts := nav.get_vertices()
	for idx in nav.get_polygon_count():
		var poly := nav.get_polygon(idx)
		var center := Vector3.ZERO
		for v in poly:
			center += verts[v]
		center /= poly.size()
		var point := Vector2(center.x, center.z)
		for glass: Rect2 in Floor.GLASS_PARTITIONS:
			check(not glass.has_point(point), "navmesh still excludes glass partition " + str(glass))


func test_max_distance_caps_gaze_hits() -> void:
	var pointer := Pointer.new()
	var at_limit := Interactable.new(Vector3(0, 0, -6.0), Vector3.ONE)
	at_limit.max_distance = 5.5
	var beyond := Interactable.new(Vector3(0, 0, -6.1), Vector3.ONE)
	beyond.max_distance = 5.5
	var unlimited := Interactable.new(Vector3(0, 0, -12.0), Vector3.ONE)
	var negative := Interactable.new(Vector3(0, 0, -2.0), Vector3.ONE)
	negative.max_distance = -1.0
	pointer.targets.assign([at_limit])
	check(pointer.hit(Vector3.ZERO, Vector3.FORWARD) == at_limit, "target right on max_distance still hits")
	pointer.targets.assign([beyond])
	check(pointer.hit(Vector3.ZERO, Vector3.FORWARD) == null, "target beyond max_distance does not hit")
	pointer.targets.assign([beyond, unlimited])
	check(pointer.hit(Vector3.ZERO, Vector3.FORWARD) == unlimited, "unlimited target stays hittable")
	pointer.targets.assign([negative])
	check(pointer.hit(Vector3.ZERO, Vector3.FORWARD) == null, "negative max_distance never hits")
	# Use an exact center distance here, independent of station transform rounding.
	var mini := Interactable.new(Vector3(0, 0, -8), Vector3(0.18, 0.19, 0.16))
	mini.miniature = true
	mini.max_distance = Desktop.DESK_MAX_DISTANCE
	pointer.targets.assign([mini])
	check(pointer.hit(Vector3.ZERO, Vector3.FORWARD) == null, "helper center at exactly 8 m misses")


func test_miniatures_hit_outside_shrunken_desk_and_respect_occlusion() -> void:
	var pointer := Pointer.new()
	var desk_a := Node3D.new()
	var desk_b := Node3D.new()
	var lead_a := Interactable.new(Vector3(0.22, 1.08, -3.30), Vector3(1.16, 0.84, 1.06))
	lead_a.desk = desk_a
	lead_a.max_distance = 5.5
	var side_mini := Interactable.new(Vector3(-0.93, 0.86, -2.71), Vector3(0.18, 0.19, 0.16))
	side_mini.desk = desk_a
	side_mini.miniature = true
	side_mini.max_distance = 5.5
	var enclosed_mini := Interactable.new(Vector3(0.22, 1.08, -3.30), Vector3(0.18, 0.19, 0.16))
	enclosed_mini.desk = desk_a
	enclosed_mini.miniature = true
	enclosed_mini.max_distance = 5.5
	var eye := Vector3(0, 1.65, 0)
	pointer.targets.assign([lead_a, side_mini, enclosed_mini])
	check(pointer.hit(eye, eye.direction_to(side_mini.bounds.get_center())) == side_mini,
		"miniature outside shrunken desk bounds still hits")
	check(pointer.hit(eye, eye.direction_to(enclosed_mini.bounds.get_center())) == enclosed_mini,
		"miniature inside its own desk bounds beats its parent desk")
	var lead_b := Interactable.new(Vector3(-0.46, 1.25, -1.35), Vector3(1.16, 0.84, 1.06))
	lead_b.desk = desk_b
	lead_b.max_distance = 5.5
	pointer.targets.assign([lead_a, side_mini, lead_b])
	check(pointer.hit(eye, eye.direction_to(side_mini.bounds.get_center())) == lead_b,
		"closer other desk occludes miniature behind it")
	var camera := Camera3D.new()
	(Engine.get_main_loop() as SceneTree).root.add_child(camera)
	camera.position = eye
	camera.look_at(side_mini.bounds.get_center())
	lead_b.bounds.position += Vector3(-1, 0, -2)
	side_mini.tabbable = false
	pointer.targets.assign([lead_b, side_mini, lead_a])
	pointer.cycle(1, camera)
	check(pointer.current == lead_a, "Tab over a helper selects its lead rather than the closer center")
	camera.free()
	pointer.targets.assign([lead_a, side_mini])
	pointer.walls.append(AABB(Vector3(-2.0, 0.0, -2.0), Vector3(4.0, 3.0, 0.2)))
	check(pointer.hit(eye, eye.direction_to(side_mini.bounds.get_center())) == null,
		"opaque wall blocks miniature outside desk bounds")
	pointer.walls.clear()
	var far_mini := Interactable.new(Vector3(-0.93, 0.86, -6.5), Vector3(0.18, 0.19, 0.16))
	far_mini.desk = desk_a
	far_mini.miniature = true
	far_mini.max_distance = 5.5
	pointer.targets.assign([far_mini])
	check(pointer.hit(eye, eye.direction_to(far_mini.bounds.get_center())) == null,
		"miniature beyond max_distance does not hit")
	desk_a.free()
	desk_b.free()


func test_meridian_desk_bounds_wrap_agent_monitor_and_helpers_across_rotations() -> void:
	var root := (Engine.get_main_loop() as SceneTree).root
	var floor_pointer := Pointer.new()
	floor_pointer.walls = Floor.partition_bounds(Floor.OPAQUE_PARTITIONS)
	var leads: Array[Interactable] = []
	var members: Array[Dictionary] = []
	for i in 4:
		members.append({"key":"h%d" % i, "species":"bot"})
	for station: Vector3 in Floor.STATIONS:
		var desk := DESK.instantiate() as Node3D
		var team := Team.new()
		desk.add_child(team)
		root.add_child(desk)
		team.apply(1, 1, {"key":"lead", "label":"Atlas", "attention":"working"}, members, "", false, true)
		var yaw := station.y
		desk.global_position = Vector3(station.x, 0, station.z)
		desk.rotation_degrees = Vector3(0.0, yaw, 0.0)
		var pointer := Pointer.new()
		var occupied := Interactable.new(
			desk.to_global(Desktop.AGENT_BOUNDS_CENTER),
			(desk.global_basis * Desktop.AGENT_BOUNDS_SIZE).abs())
		occupied.desk = desk
		for other in leads:
			check(not occupied.bounds.intersects(other.bounds),
				"desk bounds must not overlap: %s and %s" % [station, other.desk.global_position])
		leads.append(occupied)
		pointer.targets.append(occupied)
		var helper_targets: Dictionary[String, Interactable] = {}
		for key: String in team.targets():
			var node := team.targets()[key]
			var size := Vector3(0.15, 0.12, 0.07) if key == "+N" else Vector3(0.18, 0.19, 0.16)
			var mini := Interactable.new(node.global_position, size)
			mini.desk = desk
			mini.key = key
			mini.miniature = true
			mini.max_distance = Desktop.DESK_MAX_DISTANCE
			pointer.targets.append(mini)
			helper_targets[key] = mini
		floor_pointer.targets.append_array(pointer.targets)
		var near_eye := desk.to_global(Vector3(0.0, 1.65, 2.5))
		var mid_eye := desk.to_global(Vector3(0.0, 1.65, 11.9))
		var far_eye := desk.to_global(Vector3(0.0, 1.65, 13.9))
		check(pointer.hit(near_eye, near_eye.direction_to(desk.to_global(Vector3(0.0, 1.15, 0.0)))) == occupied,
			"yaw %s monitor hits occupied desk" % yaw)
		check(pointer.hit(near_eye, near_eye.direction_to(desk.to_global(Vector3(0.56, 1.15, -0.63)))) == occupied,
			"yaw %s mascot hits occupied desk" % yaw)
		for edge: Vector3 in [Vector3(-0.52, 1.54, 0), Vector3(0.86, 0.76, 0.25), Vector3(0.94, 1.2, -0.10),
				Vector3(1.06, 1.2, 0.35), Vector3(0, 1.66, 0)]:
			check(pointer.hit(near_eye, near_eye.direction_to(desk.to_global(edge))) == occupied,
				"yaw %s gaze near monitor, tabletop or mascot edge %s hits" % [yaw, edge])
		check(pointer.hit(near_eye, near_eye.direction_to(desk.to_global(Vector3(0.0, 0.45, 0.65)))) == null,
			"yaw %s empty guest stool misses occupied desk" % yaw)
		check(pointer.hit(near_eye, near_eye.direction_to(desk.to_global(Vector3(0.0, 0.25, 0.0)))) == null,
			"yaw %s under-desk space misses occupied desk" % yaw)
		check(pointer.hit(near_eye, near_eye.direction_to(desk.to_global(Vector3(-0.75, 1.15, 0.0)))) == null,
			"yaw %s empty left air misses occupied desk" % yaw)
		var approach := desk.to_global(Vector3(0, 1.65, 1.5))
		check(pointer.hit(approach, approach.direction_to(desk.to_global(Vector3(-0.75, 1.0, 0)))) == null,
			"yaw %s left blotter stays clear at the approach point" % yaw)
		var side_eye := desk.to_global(Vector3(2.2, 1.65, -0.63))
		check(pointer.hit(side_eye, side_eye.direction_to(desk.to_global(Vector3(1.05, 1.15, -1.0)))) == occupied,
			"yaw %s rear corner hits from the side" % yaw)
		check(pointer.hit(side_eye, side_eye.direction_to(desk.to_global(Vector3(0.56, 1.15, -0.89)))) == occupied,
			"yaw %s back of mascot hits from the side" % yaw)
		check(pointer.hit(side_eye, side_eye.direction_to(desk.to_global(Vector3(0.56, 1.15, -0.63)))) == occupied,
			"yaw %s mascot hits occupied desk from the side" % yaw)
		check(pointer.hit(mid_eye, mid_eye.direction_to(desk.to_global(Vector3(0.0, 1.15, 0.0)))) == occupied,
			"yaw %s occupied desk hits at ~11.5 m contact distance" % yaw)
		var far_ray := far_eye.direction_to(desk.to_global(Vector3(0.0, 1.15, 0.0)))
		check(pointer.hit(far_eye, far_ray) == occupied,
			"yaw %s occupied desk hits at ~13.5 m contact distance" % yaw)
		pointer.walls.append(AABB(far_eye + far_ray * 6.0 - Vector3.ONE, Vector3.ONE * 2.0))
		check(pointer.hit(far_eye, far_ray) == null, "yaw %s wall blocks the distant lead" % yaw)
		pointer.walls.clear()
		# At 8 m only the underlying desk can still hit, not the helper or +N.
		var front := desk.global_basis.z.normalized()
		for key: String in helper_targets:
			var mini: Interactable = helper_targets[key]
			var center := mini.bounds.get_center()
			var behind := occupied if occupied.bounds.has_point(center) else null
			for reach: float in [7.5, 8.5]:
				var eye := center + front * reach
				var expected := mini if reach < 8.0 else behind
				check(pointer.hit(eye, eye.direction_to(center)) == expected,
					"yaw %s helper %s at %s m" % [yaw, key, reach])
		# Vacant desk wraps monitor and nameplate without the empty guest or mascot stools.
		var vacant := Interactable.new(
			desk.to_global(Desktop.VACANT_BOUNDS_CENTER),
			(desk.global_basis * Desktop.VACANT_BOUNDS_SIZE).abs())
		vacant.desk = desk
		vacant.max_distance = Desktop.DESK_MAX_DISTANCE
		pointer.targets.assign([vacant])
		check(pointer.hit(near_eye, near_eye.direction_to(desk.to_global(Vector3(0.0, 1.15, 0.0)))) == vacant,
			"yaw %s vacant monitor hits" % yaw)
		check(pointer.hit(near_eye, near_eye.direction_to(desk.to_global(Vector3(0.0, 0.80, 0.0)))) == vacant,
			"yaw %s vacant tabletop center hits" % yaw)
		check(pointer.hit(near_eye, near_eye.direction_to(desk.to_global(Vector3(0.0, 0.45, 0.65)))) == null,
			"yaw %s vacant guest stool misses" % yaw)
		check(not vacant.bounds.has_point(desk.to_global(Vector3(0.56, 1.15, -0.63))),
			"yaw %s vacant bounds exclude empty mascot seat" % yaw)
		check(pointer.hit(side_eye, side_eye.direction_to(desk.to_global(Vector3(0.56, 1.15, -0.63)))) == null,
			"yaw %s vacant empty mascot seat misses from the side" % yaw)
		check(pointer.hit(mid_eye, mid_eye.direction_to(desk.to_global(Vector3(0.0, 1.15, 0.0)))) == vacant,
			"yaw %s vacant desk hits at ~11.5 m contact distance" % yaw)
		check(pointer.hit(far_eye, far_eye.direction_to(desk.to_global(Vector3(0.0, 1.15, 0.0)))) == null,
			"yaw %s vacant desk misses at ~13.5 m contact distance" % yaw)
	# Test helper and badge priority with every neighboring desk present.
	for mini in floor_pointer.targets:
		if not mini.miniature:
			continue
		for view: Vector3 in [Vector3(0, 1.65, 2.5), Vector3(1.2, 1.65, 2), Vector3(-1.5, 1.65, 0.85)]:
			var eye := mini.desk.to_global(view)
			check(floor_pointer.hit(eye, eye.direction_to(mini.bounds.get_center())) == mini,
				"desk %s helper %s reachable from %s" % [mini.desk.global_position, mini.key, view])
	for lead in leads:
		lead.desk.free()
