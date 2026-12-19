extends "res://tests/case.gd"

const Pointer = preload("res://core/interaction/pointer.gd")
const Interactable = preload("res://core/interaction/interactable.gd")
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
