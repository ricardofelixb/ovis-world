extends "res://tests/case.gd"

const Room := preload("res://worlds/meridian/meridian.tscn")
const Desk := preload("res://worlds/meridian/desk/hero_desk.tscn")
const Floor := preload("res://worlds/meridian/floor.gd")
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
	for index in range(1, 4):
		var sign := room.find_child("room_sign_%d" % index, true, false) as Label3D
		check(sign and not sign.text.is_empty(), "Named entrance %d" % index)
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
	var map := NavigationServer3D.map_create()
	var region := NavigationServer3D.region_create()
	NavigationServer3D.region_set_map(region, map)
	NavigationServer3D.region_set_navigation_mesh(region, Floor.new())
	# This runner is synchronous. Flush only the isolated map, never the live world.
	NavigationServer3D.map_force_update(map)
	for frame in frames:
		for offset: Vector3 in [Vector3.LEFT, Vector3.RIGHT, Vector3(0, 0, 0.65), Vector3(0.56, 0, -0.63)]:
			var p := frame * offset
			check(NavigationServer3D.map_get_closest_point(map, p).distance_to(p) >= 0.3, "Desk and stools excluded at %s" % p)
	for stop in stops:
		_route(map, start, stop)
		_route(map, stop, start)
	NavigationServer3D.free_rid(region)
	NavigationServer3D.free_rid(map)
	room.free()


func _route(map: RID, start: Vector3, stop: Vector3) -> void:
	var path := NavigationServer3D.map_get_path(map, start, stop, true)
	check(not path.is_empty() and path[0].is_equal_approx(start) and path[-1].distance_to(stop) < 0.04,
		"Reachable: %s to %s" % [start, stop])
