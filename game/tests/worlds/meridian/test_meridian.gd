extends "res://tests/case.gd"


func test_desktop_opens_on_the_meridian_with_the_reading_room_in_view() -> void:
	# Don't instantiate Main: it owns the live desktop session.
	var scene := (load("res://main.tscn") as PackedScene).get_state()
	var startup := ""
	for i in scene.get_node_count():
		if scene.get_node_name(i) == &"WorldLoader":
			for j in scene.get_node_property_count(i):
				if scene.get_node_property_name(i, j) == &"initial_world":
					startup = str(scene.get_node_property_value(i, j))
	check(startup == "meridian", "Desktop should open on floor 41")
	var path := "res://worlds/meridian/meridian.tscn"
	check(ResourceLoader.exists(path), "Meridian world is required")
	if not ResourceLoader.exists(path):
		return
	var room := (load(path) as PackedScene).instantiate()
	for zone: String in ["lobby", "board", "reading", "niche"]:
		check(room.has_node("sound_zone_" + str(zone)), "Missing sound zone: %s" % zone)
	var eye := room.get_node("shot_arrival") as Camera3D
	var board := room.get_node("board") as Node3D
	var desk := room.get_node("desk_slot_reading_room") as Node3D
	check(eye.far >= 5000 and is_equal_approx(eye.position.y, 1.65), "Standing view over the river")
	check(is_equal_approx(eye.position.x, board.position.x) and board.position.z < eye.position.z,
		"Arrival looks down the inlay")
	check(desk.position.x > board.position.x and desk.position.z < eye.position.z, "Desk on right")
	room.free()
