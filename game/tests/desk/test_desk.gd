extends "res://tests/case.gd"


func test_guest_sightline_and_seated_contacts() -> void:
	var path := "res://worlds/meridian/desk/hero_desk.tscn"
	check(ResourceLoader.exists(path), "Reading Room desk scene required")
	if not ResourceLoader.exists(path):
		return
	var desk := (load(path) as PackedScene).instantiate()
	(Engine.get_main_loop() as SceneTree).root.add_child(desk)
	for socket: String in ["monitor_surface", "lamp", "flag", "nameplate", "keyboard", "mug",
			"seat_mascot", "seat_guest", "focus_camera", "mug/handle", "keyboard/home"]:
		check(desk.has_node(socket), "Missing contact: " + socket)
	var screen := desk.get_node("monitor_surface") as MeshInstance3D
	check(is_same(desk.get("monitor_surface"), screen), "Terminal surface binding")
	var area := screen.global_basis * screen.get_aabb().size
	check(area.is_equal_approx(Vector3(0.597, 0.336, 0)), "27 inch active area facing +Z")
	var eye := desk.get_node("focus_camera") as Camera3D
	check(eye.position.is_equal_approx(Vector3(0, 1.2, 0.65)), "Seated reading distance")
	check(eye.position.is_equal_approx((desk.get_node("seat_guest") as Node3D).position + Vector3.UP * 0.55), "Guest seat")
	check((-eye.basis.z).dot(eye.position.direction_to(screen.position)) > 0.99999, "Centre sightline")
	var seat := desk.get_node("seat_mascot") as Node3D
	var keys := desk.get_node("keyboard/home") as Node3D
	check(seat.to_local(keys.global_position).is_equal_approx(Vector3(0, 0.12, 0.30)), "Cast hoof reach")
	desk.free()
