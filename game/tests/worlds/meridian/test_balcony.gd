extends "res://tests/case.gd"

const SessionState := preload("res://core/session.gd")
const Room := preload("res://worlds/meridian/meridian.tscn")
const Floor := preload("res://worlds/meridian/floor.gd")
const AudioDirector := preload("res://core/audio/audio_director.gd")
const Walk := preload("res://core/interaction/walk.gd")
const INSIDE := Vector3(3, 0, -5.5)
const OUTSIDE := Vector3(3, 0, -10)


func test_balcony_preserves_pet_paths_from_the_reading_room_to_the_salons() -> void:
	const Lounge := preload("res://core/presentation/lounge.gd")
	var indoor := preload("res://worlds/shared/floor_plan.gd").new()
	var blocks: Array[Rect2] = []
	for block: Rect2 in Floor.BLOCKS:
		if block.position.y >= -6.5:
			blocks.append(block)
	var partitions: Array[Rect2] = []
	partitions.assign(Floor.PARTITIONS)
	indoor.build_navmesh(Vector2(-29, 16), Vector2(-6.5, 6.5), blocks, partitions, Floor.STATIONS, Floor.PR_BOARDS)
	var map := NavigationServer3D.map_create()
	var region := NavigationServer3D.region_create()
	NavigationServer3D.map_set_use_async_iterations(map, false)
	NavigationServer3D.region_set_use_async_iterations(region, false)
	NavigationServer3D.region_set_map(region, map)
	var routes: Array[PackedVector3Array] = []
	for mesh: NavigationMesh in [indoor, Floor.new()]:
		NavigationServer3D.region_set_navigation_mesh(region, mesh)
		NavigationServer3D.map_force_update(map)
		for points: Array in Lounge.MERIDIAN_ROUTES:
			var first: Vector2 = points[0]
			var salon := Vector3(first.x, 0, first.y)
			var path := NavigationServer3D.map_get_path(map, Vector3(5.76, 0, -5), salon, true)
			if mesh == indoor:
				routes.append(path)
			else:
				var expected: PackedVector3Array = routes.pop_front()
				check(not path.is_empty() and path == expected, "Unchanged pet stride into %s" % salon)
	NavigationServer3D.free_rid(region)
	NavigationServer3D.free_rid(map)


func test_only_exposed_glass_gets_wet_and_sliders_share_the_north_reflection() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var viewport := SubViewport.new()
	viewport.own_world_3d = true
	tree.root.add_child(viewport)
	var graphics := (tree.root.get_node("Session") as SessionState).graphics
	var previous := graphics.preset
	var overrides := graphics.overrides.duplicate()
	graphics.select("ultra")
	var room := Room.instantiate() as Node3D
	viewport.add_child(room)
	var sky := preload("res://worlds/meridian/atmosphere.gd").new()
	room.add_child(sky)
	var windows := room.get_node("Studio/Panorama") as MeshInstance3D
	var deck := room.get_node("Studio/Balcony")
	var guard := deck.get_node_or_null("Balustrade") as MeshInstance3D
	for ssr: bool in [true, false, true]:
		graphics.overrides["ssr"] = ssr
		graphics.apply(viewport, null)
		sky.capture(22, &"rain", true)
		check(guard and guard.material_overlay == windows.material_overlay and guard.material_overlay != null,
			"Beads catch the city light on the exposed guard")
		check(windows.find_children("*", "SubViewport", true, false).size() == (3 if ssr else 0), "No additional mirrors")
		for path: String in ["West/Pane", "East/Pane"]:
			var pane := deck.get_node(path) as MeshInstance3D
			check(pane.material_overlay == null and pane.get_active_material(0) == windows.get_active_material(0),
				"Sheltered doors stay dry and use the current north glass")
		sky.capture(12, &"clear", true)
		check(windows.material_overlay == null and (not guard or guard.material_overlay == null), "Remove dry overlays")
	viewport.free()
	graphics.select(previous)
	graphics.overrides.assign(overrides)


func test_city_train_and_rain_come_forward_only_at_the_open_door() -> void:
	var room := Room.instantiate() as Node3D
	(Engine.get_main_loop() as SceneTree).root.add_child(room)
	var sound := AudioDirector.new()
	room.add_child(sound)
	var weather := AudioDirector.Weather.new(41)
	weather.set_state(&"rain", 0)
	sound.mount(room, weather, AudioDirector.TimeOfDay.new())
	var eye := room.get_node("shot_arrival") as Camera3D
	eye.make_current()
	for stem: String in ["distant_city", "passing_train", "rain_glass"]:
		var voice := sound.get_node(stem) as AudioStreamPlayer3D
		var levels: Array[float] = []
		for point: Vector3 in [INSIDE, Vector3(3, 0, -7), OUTSIDE, Vector3(-7, 0, -6.5), INSIDE]:
			eye.position = point + Walk.STAND
			sound._process(1)
			levels.append(voice.volume_db)
		check(levels[0] < levels[1] and levels[1] < levels[2] and levels[2] - levels[0] <= 5,
			stem + " rises gently through the opening")
		check(is_equal_approx(levels[0], levels[3]) and is_equal_approx(levels[0], levels[4]),
			stem + " restores the indoor mix")
	weather.set_state(&"clear", 0)
	eye.position = OUTSIDE + Walk.STAND
	sound._process(1)
	check(is_zero_approx((sound.get_node("rain_glass") as AudioStreamPlayer3D).volume_linear), "Dry weather stays quiet")
	room.free()


func test_only_the_open_bay_connects_the_office_and_sky_garden() -> void:
	var viewport := SubViewport.new()
	viewport.own_world_3d = true
	(Engine.get_main_loop() as SceneTree).root.add_child(viewport)
	var room := Room.instantiate() as Node3D
	viewport.add_child(room)
	var walk := Walk.new()
	var body := Node3D.new()
	var camera := Camera3D.new()
	viewport.add_child(body)
	body.add_child(camera)
	camera.make_current()
	viewport.add_child(walk)
	var plan := Floor.new()
	walk.setup(body, camera, plan)
	var map := walk.get_navigation_map()
	NavigationServer3D.map_set_use_async_iterations(map, false)
	NavigationServer3D.region_set_use_async_iterations(walk.get_rid(), false)
	NavigationServer3D.map_force_update(map)
	var space := room.get_world_3d().direct_space_state
	var walker := PhysicsShapeQueryParameters3D.new()
	var capsule := CapsuleShape3D.new()
	capsule.radius = 0.29
	capsule.height = 1.75
	walker.shape = capsule
	body.position = INSIDE
	for goal: Vector3 in [OUTSIDE, INSIDE]:
		check(walk.go(goal), "Click to walk through the bay toward %s" % goal)
		for tick in 120:
			if not walk.moving:
				break
			walk.step(0.05, Vector2.ZERO)
			await viewport.get_tree().process_frame
			walker.transform.origin = body.position + Vector3.UP * 0.93
			check(space.intersect_shape(walker).is_empty(), "No glass or sill at %s" % body.position)
		check(body.position.distance_to(goal) < 0.04, "Arrive at %s" % goal)
	for stick: Vector2 in [Vector2.UP, Vector2.DOWN]:
		walk.stop()
		for tick in 35:
			walk.step(0.1, stick, true)
		if stick == Vector2.UP:
			check(is_equal_approx(body.position.z, -11), "Sprint stops inside the guard rail")
		else:
			check(body.position.z > -6, "Walk back inside")
	for x: float in [-28, -5, 0, 1.5, 4.5, 5, 10, 15]:
		walk.stop()
		body.position = Vector3(x, 0, -6.5)
		for tick in 25:
			walk.step(0.1, Vector2.UP, true)
		check(body.position.z >= -6.501, "Cannot sprint through adjacent glazing at %s" % x)
		var eye := Vector3(x, 1.65, -6.65)
		check(not space.intersect_ray(PhysicsRayQueryParameters3D.create(eye, eye + Vector3.FORWARD)).is_empty(),
			"Packed glass remains at %s" % x)
	body.position = OUTSIDE
	for point: Vector3 in [Vector3(-4, 0, -8), Vector3(6, 0, -8), Vector3(0, 0, -12),
			Vector3(0, 0, -7), Vector3(-0.4, 0, -9.3), Vector3(5.5, 0, -9)]:
		check(not walk.go(point), "Reject click on furniture, wall or beyond slab: %s" % point)
	viewport.free()


func test_both_cafe_chairs_have_a_walkable_approach_and_open_skyline() -> void:
	var viewport := SubViewport.new()
	viewport.own_world_3d = true
	(Engine.get_main_loop() as SceneTree).root.add_child(viewport)
	var room := Room.instantiate() as Node3D
	viewport.add_child(room)
	var region := NavigationRegion3D.new()
	var plan := Floor.new()
	region.navigation_mesh = plan
	viewport.add_child(region)
	var map := region.get_navigation_map()
	NavigationServer3D.map_set_use_async_iterations(map, false)
	NavigationServer3D.region_set_use_async_iterations(region.get_rid(), false)
	NavigationServer3D.map_force_update(map)
	var space := room.get_world_3d().direct_space_state
	var seats := room.find_children("outdoor_seat_*", "Node3D", true, false)
	check(seats.size() == 2, "Pair of skyline chairs")
	check(not plan.is_outdoors(INSIDE) and not plan.is_outdoors(Vector3(-10, 0, -8)), "Only the slab is outdoors")
	for seat: Node3D in seats:
		var approach := (seat.get_node("Approach") as Marker3D).global_position
		var view := (seat.get_node("View") as Marker3D).global_transform
		check(plan.is_outdoors(approach) and plan.is_outdoors(view.origin), "Both transforms over the balcony")
		check(is_zero_approx(approach.y) and view.origin.y > 1.1 and view.origin.y < 1.35, "Floor and eye height")
		check(view.basis.get_scale().is_equal_approx(Vector3.ONE) and view.basis.z.z > 0.9, "Look out to the river")
		check(space.intersect_ray(PhysicsRayQueryParameters3D.create(view.origin, view.origin - view.basis.z * 10)).is_empty(),
			"View clears the rail and furniture")
		check(space.intersect_ray(PhysicsRayQueryParameters3D.create(approach + Walk.STAND, view.origin)).is_empty(),
			"Sit and stand without crossing furniture")
		check(not space.intersect_ray(PhysicsRayQueryParameters3D.create(view.origin, seat.global_position)).is_empty(),
			"Hit target on a solid cushion")
		check(NavigationServer3D.map_get_closest_point(map, seat.global_position).distance_to(seat.global_position) > 0.8,
			"Cannot stand on the chair")
		for source: Vector3 in [OUTSIDE, approach]:
			var goal := approach if source == OUTSIDE else OUTSIDE
			var path := NavigationServer3D.map_get_path(map, source, goal, true)
			check(not path.is_empty() and path[-1].distance_to(goal) < 0.04, "Reach %s" % goal)
			for i in range(1, path.size()):
				var walker := PhysicsShapeQueryParameters3D.new()
				var capsule := CapsuleShape3D.new()
				capsule.radius = 0.29
				capsule.height = 1.75
				walker.shape = capsule
				walker.transform.origin = path[i - 1] + Vector3.UP * 0.93
				walker.motion = path[i] - path[i - 1]
				check(space.cast_motion(walker)[0] == 1, "Clear of rails, table and chairs")
	viewport.free()
