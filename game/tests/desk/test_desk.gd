extends "res://tests/case.gd"

const DeskScript = preload("res://worlds/meridian/desk/hero_desk.gd")


func test_meridian_bakes_belong_to_their_own_meshes() -> void:
	var room := preload("res://worlds/meridian/meridian.tscn").instantiate() as Node3D
	var desk := preload("res://worlds/meridian/desk/hero_desk.gd").mount(room)
	var hall := room.get_node("NightGI") as LightmapGI
	var joinery := desk.get_node("JoineryGI") as LightmapGI
	var ids: Dictionary[int, String] = {}
	for gi: LightmapGI in [hall, joinery]:
		var bake := gi.light_data
		check(bake.get_user_count() > 0, bake.resource_path)
		for index in bake.get_user_count():
			var path := bake.get_user_path(index)
			check(gi.get_node_or_null(path) is MeshInstance3D, "%s: missing %s" % [gi.name, path])
	# The runtime has no UID cache until the first editor import. A duplicate
	# drops one path on import and can silently substitute the room in exports.
	if FileAccess.file_exists("res://.godot/uid_cache.bin") or not OS.has_feature("editor"):
		for name: String in ["night", "day", "desk/joinery"]:
			var uid := ResourceLoader.get_resource_uid("res://worlds/meridian/%s.lmbake" % name)
			check(uid != ResourceUID.INVALID_ID and not ids.has(uid), "Missing or duplicate lightmap UID: " + name)
			ids[uid] = name
	room.free()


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
	var expected_scale := Vector3.ONE * DeskScript.NAMEPLATE_SCALE
	var nameplate := desk.get_node("nameplate") as Node3D
	check(nameplate.scale.is_equal_approx(expected_scale), "Nameplate labels match scaled plate")
	for suffix: String in ["", "_LOD1", "_LOD2"]:
		var plate := desk.get_node("Folio/SM_Plate" + suffix) as MeshInstance3D
		check(plate.scale.is_equal_approx(expected_scale), "SM_Plate%s scaled uniformly" % suffix)
		var world_aabb := plate.transform * plate.get_aabb()
		check(is_equal_approx(world_aabb.position.y, 0.74), "SM_Plate%s flush on tabletop" % suffix)
		check(world_aabb.end.z <= 0.42, "SM_Plate%s stays inside front tabletop edge" % suffix)
		check(world_aabb.position.z > 0.0, "SM_Plate%s stays clear of monitor plane" % suffix)
	desk.free()


func test_closeup_uses_movable_production_hardware() -> void:
	var view := SubViewport.new()
	(Engine.get_main_loop() as SceneTree).root.add_child(view)
	var session := preload("res://core/session.gd").new()
	var shot := {"world": "studio", "camera": "shot_guest_stool", "time": 23,
		"weather": "clear", "preset": "high", "fixture": "desk", "seed": 41}
	var camera := preload("res://core/shots/shot_runner.gd").prepare(view, session, shot)
	check(camera != null, "Desk studio should render the actual focus camera")
	if camera:
		var desk := camera.get_parent()
		for pivot: String in ["lamp", "flag", "mug"]:
			var parts := desk.get_node(pivot).find_children("*", "MeshInstance3D", false, false)
			check(parts.size() == 3, pivot + " must drive all three LODs")
			for part in parts:
				check((part as MeshInstance3D).gi_mode == GeometryInstance3D.GI_MODE_DYNAMIC, pivot)
	view.free()
	session.free()
