extends "res://tests/case.gd"

const Room := preload("res://worlds/meridian/meridian.tscn")
const Desk := preload("res://worlds/meridian/desk/hero_desk.tscn")
const Floor := preload("res://worlds/meridian/floor.gd")
const Bench := preload("res://tests/acceptance/bench.gd")
const Contract := preload("res://core/world_contract.gd")


func test_twelve_full_size_stations_from_the_landing() -> void:
	var room := Room.instantiate() as Node3D
	var slots := room.find_children("desk_slot_*", "Marker3D", true, false)
	check(slots.size() == 12, "Three groups of four")
	check(not room.find_child("HeroDesk", true, false), "Mounting belongs to the loader")
	check(Contract.find_anchor(room, "desk_slot_*").name == &"desk_slot_reading_room", "Legacy first desk")
	var panel := room.get_node_or_null("lift_panel") as Marker3D
	check(panel != null, "Floor selector beside lift")
	if not panel or slots.size() != 12:
		room.free()
		return
	check(panel.position.y > 1.4 and panel.position.y < 1.7 and panel.basis.z.z < -0.99, "Faces the lobby at eye height")
	check(panel.find_children("*", "MeshInstance3D").size() > 0, "Visible control")
	var start := (room.get_node("arrival") as Node3D).position
	check(panel.position.distance_to(start) < 3, "Within reach of arrival")
	var stops: Array[Vector3] = [Vector3(0, 0, -1.55), Vector3(-0.86, 0, 4.25),
		Vector3(5.6, 0, 4.6), Vector3(panel.position.x, 0, panel.position.z - 1.5)]
	var floor_mesh := (room.get_node("Studio/Parquet") as MeshInstance3D).get_aabb()
	var frames: Array[Transform3D] = []
	var headers: Array[Vector2] = [Vector2(3.246, -0.5), Vector2(-7.5, 3.5), Vector2(-18.5, 3.5)]
	var facings: Array[Basis] = [Basis(Vector3.UP, -PI / 2), Basis.IDENTITY, Basis(Vector3.UP, PI / 2)]
	for index in range(1, 4):
		var sign := room.get_node("room_sign_%d" % index) as Label3D
		check(sign and sign.text == "Vacant", "Vacant entrance %d before mounting" % index)
		check(is_equal_approx(sign.position.y, 2.42), "Comfortable reading height on entrance %d" % index)
		var child_labels := sign.find_children("*", "Label3D", true, false)
		check(child_labels.size() == 1 and child_labels[0].name == &"BackInscription",
			"Only BackInscription mirror on entrance %d, no second line" % index)
		var back := sign.get_node_or_null("BackInscription") as Label3D
		check(back != null and back.text == sign.text and is_equal_approx(back.pixel_size, sign.pixel_size) and
			back.basis.z.is_equal_approx(Vector3.FORWARD) and
			back.horizontal_alignment == HORIZONTAL_ALIGNMENT_CENTER and
			back.vertical_alignment == VERTICAL_ALIGNMENT_CENTER,
			"Double-sided back inscription mirrors front on entrance %d" % index)
		check(sign.get_node_or_null("BacklightBack") is MeshInstance3D, "BacklightBack diffuser on entrance %d" % index)
		var plaque := sign.get_node("Plaque") as MeshInstance3D
		check(sign.basis.is_equal_approx(facings[index - 1]), "Square to portal %d" % index)
		var center := sign.transform * plaque.position
		check(Vector2(center.x, center.z).is_equal_approx(headers[index - 1]), "Under header %d" % index)
		check(is_zero_approx(plaque.position.x) and is_zero_approx(plaque.position.y) and
			sign.horizontal_alignment == HORIZONTAL_ALIGNMENT_CENTER and sign.vertical_alignment == VERTICAL_ALIGNMENT_CENTER,
			"Center the inscription on the plaque")
	for i in slots.size():
		var slot := slots[i] as Marker3D
		check(i == 0 or slot.name == "desk_slot_%02d" % (i + 1), "Stable order at %s" % slot.name)
		var desk := Desk.instantiate() as Node3D
		slot.add_child(desk)
		var frame := slot.transform * desk.transform
		check(frame.basis.get_scale().is_equal_approx(Vector3.ONE) and is_zero_approx(frame.origin.y), "Full scale")
		for other in frames:
			check(frame.origin.distance_to(other.origin) >= 4, "Generous aisle at %s" % slot.name)
		frames.append(frame)
		for side: int in [-1, 1]:
			check(floor_mesh.grow(0.01).has_point(frame * Vector3(side * 2, 0, 0)), "On the parquet")
		stops.append(frame * Vector3(0, 0, 1.5))
	var view := SubViewport.new()
	view.own_world_3d = true
	(Engine.get_main_loop() as SceneTree).root.add_child(view)
	view.add_child(room)
	for sign: Label3D in room.find_children("room_sign_*", "Label3D", false, false):
		check(sign.text == "Vacant", "Loading must not invent room names")
	var space := room.get_world_3d().direct_space_state
	var walker := PhysicsShapeQueryParameters3D.new()
	var capsule := CapsuleShape3D.new()
	capsule.radius = 0.29
	capsule.height = 1.75
	walker.shape = capsule
	walker.transform.origin = frames.front().origin + Vector3.UP * 0.93
	check(not space.intersect_shape(walker).is_empty(), "Physics sees the desk body")
	var map := NavigationServer3D.map_create()
	var region := NavigationServer3D.region_create()
	NavigationServer3D.map_set_use_async_iterations(map, false)
	NavigationServer3D.region_set_use_async_iterations(region, false)
	NavigationServer3D.region_set_map(region, map)
	NavigationServer3D.region_set_navigation_mesh(region, Floor.new())
	# This runner is synchronous. Flush only the isolated map, never the live world.
	NavigationServer3D.map_force_update(map)
	for frame in frames:
		for offset: Vector3 in [Vector3.LEFT, Vector3.RIGHT, Vector3(0, 0, 0.65), Vector3(0.56, 0, -0.63)]:
			var p := frame * offset
			check(NavigationServer3D.map_get_closest_point(map, p).distance_to(p) >= 0.3, "Desk and stools excluded at %s" % p)
	# Check every ordered pair, including the brass-line turn used by Walk.go.
	stops.append(start)
	stops.append(Vector3(0, 0, 0.5))
	for source in stops:
		for stop in stops:
			if source != stop:
				_route(map, source, stop, space, walker)
	# The benchmark walks the floor without collision. Keep its route on open floor.
	for i in range(1, Bench.TOUR.size()):
		var from := Vector3(Bench.TOUR[i - 1].x, 0, Bench.TOUR[i - 1].y)
		var to := Vector3(Bench.TOUR[i].x, 0, Bench.TOUR[i].y)
		_route(map, from, to, space, walker)
		var walked := 0.0
		var route := NavigationServer3D.map_get_path(map, from, to, true)
		for j in range(1, route.size()):
			walked += route[j - 1].distance_to(route[j])
		check(is_equal_approx(walked, from.distance_to(to)), "Nothing in the way from %s" % from)
	var last := Bench.tour_pose(0)
	for frame in range(1, 2000):
		var pose := Bench.tour_pose(frame / 1999.0)
		check(pose.origin.distance_to(last.origin) < 0.05 and pose.basis.z.angle_to(last.basis.z) < 0.1,
			"Walk and turn smoothly at frame %d" % frame)
		last = pose
	NavigationServer3D.free_rid(region)
	NavigationServer3D.free_rid(map)
	view.free()


func _route(map: RID, start: Vector3, stop: Vector3, space: PhysicsDirectSpaceState3D,
		walker: PhysicsShapeQueryParameters3D) -> void:
	var path := NavigationServer3D.map_get_path(map, start, stop, true)
	check(not path.is_empty() and path[0].is_equal_approx(start) and path[-1].distance_to(stop) < 0.04,
		"Reachable: %s to %s" % [start, stop])
	for i in path.size():
		walker.transform.origin = path[i] + Vector3.UP * 0.93
		walker.motion = Vector3.ZERO
		check(space.intersect_shape(walker).is_empty(), "Clear waypoint at %s" % path[i])
		if i + 1 < path.size():
			walker.motion = path[i + 1] - path[i]
			check(space.cast_motion(walker)[0] == 1.0, "Clear aisle: %s to %s" % [path[i], path[i + 1]])
