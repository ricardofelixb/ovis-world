extends "res://tests/case.gd"

const Office = preload("res://tests/interaction/test_office_overview.gd")


func test_laptop_gaze_keeps_one_live_label_inside_normal_desk_range() -> void:
	var office := Office.new()
	office._office()
	var map := office._navigation_map()
	var controls := office.controls
	var prompt := controls.feedback._reticle
	controls.breaks.toggle("c")
	controls._jump_to("c")
	var target := controls._people["c"]
	check(not target.desk.has_node("nameplate"), "no placard on the laptop")
	for i in 100:
		controls.advance(1.0 / 60)
	check(controls._action_target() == target and prompt._action.is_visible_in_tree()
		and prompt._docked and prompt._title.text == "Cobalt · Working", "identify the pet up close")
	var agents := office.session.mirror.agents.duplicate(true)
	agents.c.attention = "done"
	office._roster(agents)
	controls.advance(0.02)
	check(prompt._title.text == "Cobalt · Done", "refresh status without looking away")
	controls.walk.eye.rotate_y(PI)
	controls.advance(0.02)
	check(not prompt._action.visible, "no lingering ID")
	controls.walk.body.global_position = target.desk.to_global(Vector3.BACK * 3.1)
	controls.walk.eye.look_at(target.bounds.get_center())
	controls.advance(0.02)
	check(not prompt._action.visible, "far gaze waits for dwell")
	for i in 100:
		controls.advance(1.0 / 60)
	check(prompt._action.visible and prompt._title.text.contains("Cobalt · Done")
		and prompt._title.text.contains("Alt+D"), "far gaze includes the recall hint")
	controls._jump_to("c")
	office.root.push_input(office._key(KEY_E))
	check(controls.walk.seated and not prompt._action.is_visible_in_tree(), "terminal owns the screen")
	controls._cancel()
	office._teardown()
	NavigationServer3D.free_rid(map)


func test_lid_opens_once_the_pet_sits_and_shuts_before_it_gets_up() -> void:
	const STEP := 1.0 / 30
	var office := Office.new()
	office._office(&"meridian")
	var binder := office.loader.binder
	var map := office._navigation_map()
	var home := binder.seating.location("a").y
	binder.prepare_lounge()
	office.session.reduced_motion = false
	binder.move_lead("a", 14, map)
	var station := binder.stations[13]
	var laptop: Node3D = station.desk.get_node("Laptop")
	var mug: Node3D = station.desk.get_node("mug")
	var lamp: Node3D = station.desk.get_node("lamp")
	var screen: Node3D = station.desk.get_node("monitor_surface")
	var early := false
	for i in 1800:
		if not station.trip:
			break
		early = early or laptop.visible or mug.visible or lamp.visible
		binder._process(STEP)
	check(not early, "nothing on the cushion, and no light, while the pet is on its way")
	for i in 30:
		binder._process(STEP)
	var open: float = laptop.get("open")
	check(open == 1.0 and laptop.visible and mug.visible and lamp.visible, "open once seated")
	var seat := station.cues.actor.global_position
	binder.move_lead("a", home, map)
	var desk := binder.stations[home - 1]
	var moved := false
	var lit := false
	for i in 120:
		binder._process(STEP)
		open = laptop.get("open")
		lit = lit or open == 0.0 and (lamp.visible or screen.visible)
		if open > 0.0:
			moved = moved or desk.cues.actor.global_position.distance_to(seat) > 0.02
		elif not laptop.visible:
			break
	check(not moved, "the pet waits for its lid")
	check(not lit, "a shut lid lights nothing")
	check(not laptop.visible and not mug.visible and desk.trip != null, "cleared as it gets up")
	office._teardown()
	NavigationServer3D.free_rid(map)


func test_the_throw_pillow_gives_way_to_a_sitter_and_plumps_back() -> void:
	var office := Office.new()
	office._office(&"meridian")
	var binder := office.loader.binder
	var map := office._navigation_map()
	var home := binder.seating.location("a").y
	var pillows := office.loader.world.find_child("Pillows", true, false) as MeshInstance3D
	binder.prepare_lounge()
	check(pillows.mesh == null and pillows.get_child_count() == 7, "one pillow each")
	var couch := binder.stations[13].desk
	var behind: MeshInstance3D = null
	for pillow: MeshInstance3D in pillows.get_children():
		var at := couch.to_local(pillow.to_global(pillow.mesh.get_aabb().get_center()))
		if absf(at.x) < 0.5 and absf(at.z) < 0.5:
			behind = pillow
	var front := func() -> float:
		var into := couch.global_transform.affine_inverse() * behind.global_transform
		var edge := -INF
		for vertex: Vector3 in behind.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]:
			edge = maxf(edge, (into * vertex).z)
		return edge
	var plump := behind.global_transform
	binder.move_lead("a", 14, map)
	binder._process(0)
	var edge: float = front.call()
	check(edge < -0.13, "flattened behind the sitter, front at %.2f" % edge)
	binder.move_lead("a", home, map)
	binder._process(0)
	check(behind.global_transform.is_equal_approx(plump), "plumps back once the seat is free")
	office._teardown()
	NavigationServer3D.free_rid(map)
