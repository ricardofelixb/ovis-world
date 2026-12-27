extends "res://tests/case.gd"

const Selva = preload("res://worlds/selva/selva.tscn")
const Walk = preload("res://core/interaction/walk.gd")
const Floor = preload("res://worlds/selva/floor.gd")
const Pavilion = preload("res://worlds/selva/selva.gd")


func test_walk_around_board_to_swing_and_back() -> void:
	var view := SubViewport.new()
	view.own_world_3d = true
	(Engine.get_main_loop() as SceneTree).root.add_child(view)
	var world := Selva.instantiate() as Pavilion
	view.add_child(world)
	var walk := Walk.new()
	var user := Node3D.new()
	var eye := Camera3D.new()
	world.add_child(walk)
	world.add_child(user)
	user.add_child(eye)
	var plan := world.world_profile().floor_plan as Floor
	walk.setup(user, eye, plan)
	var map := walk.get_navigation_map()
	NavigationServer3D.map_set_use_async_iterations(map, false)
	NavigationServer3D.region_set_use_async_iterations(walk.get_rid(), false)
	NavigationServer3D.map_force_update(map)
	var lobby := Vector3(0, 0, 1.5)
	user.position = lobby
	var seats := world.find_children("outdoor_seat_*", "Node3D", true, false)
	check(seats.size() == 1, "One player swing, independent of desk and lounge stations")
	if seats.size() == 1:
		var seat := seats[0] as Node3D
		var approach := (seat.get_node("Approach") as Marker3D).global_position
		var gaze := (seat.get_node("View") as Marker3D).global_transform
		check(seat.global_basis.is_equal_approx(Basis.IDENTITY) and is_zero_approx(approach.y), "Unit seat and floor-level approach")
		check(approach.distance_to(seat.global_position) < 1.5 and gaze.origin.distance_to(seat.global_position) < 1.0,
			"Approach and eyes belong to the cushion")
		check(gaze.origin.y > 1.0 and gaze.origin.y < 1.4 and gaze.basis.y.dot(Vector3.UP) > 0.98,
			"Relaxed seated height and upright view")
		var falls := Vector3(0.75, 3, -26.8)
		check(-gaze.basis.z.dot(gaze.origin.direction_to(falls)) > 0.99, "Swing faces the waterfall")
		var space := world.get_world_3d().direct_space_state
		for target: Vector3 in [falls, Vector3(0.75, -2.2, -26.8), Vector3(0.85, 11.4, -30.2)]:
			check(space.intersect_ray(PhysicsRayQueryParameters3D.create(gaze.origin, target)).is_empty(), "Clear view of %s" % target)
		for point: Vector3 in [approach, gaze.origin, seat.global_position]:
			check(plan.is_outdoors(point) and plan.surface(point) == "oak", "Deck at %s" % point)
		for point: Vector3 in [lobby, Vector3(0, 2, -7.4), Vector3(3, 1, -9), Vector3(0, 0, -13)]:
			check(not plan.is_outdoors(point), "Outside the timber footprint at %s" % point)
		var walker := PhysicsShapeQueryParameters3D.new()
		var capsule := CapsuleShape3D.new()
		capsule.radius = 0.29
		capsule.height = 1.75
		walker.shape = capsule
		for goal: Vector3 in [approach, lobby]:
			check(walk.go(goal), "Click route to %s" % goal)
			for i in 400:
				if not walk.moving:
					break
				walk.step(0.05, Vector2.ZERO)
				var p := user.position
				if p.z < -6.0:
					walker.transform.origin = p + Vector3.UP * 0.93
					check(space.intersect_shape(walker).is_empty(), "Clear of rails and furniture at %s" % p)
					var ray := PhysicsRayQueryParameters3D.create(p + Vector3.UP * 0.2, p + Vector3.DOWN * 0.1)
					check(not space.intersect_ray(ray).is_empty(), "Solid timber or stone underfoot at %s" % p)
			check(user.position.distance_to(goal) < 0.04, "Arrived at %s" % goal)
		for invalid: Vector3 in [seat.position * Vector3(1, 0, 1), Vector3(0, 0, -3.5), Vector3(2.6, 0, -8), Vector3(1, 0, -12.6)]:
			check(not walk.go(invalid), "No click destination on furniture or rail at %s" % invalid)

	# All polygon edges matter: the shared builder also considers obstacle edges outside its bounds.
	var vertices := walk.navigation_mesh.vertices
	for index in walk.navigation_mesh.get_polygon_count():
		for vertex in walk.navigation_mesh.get_polygon(index):
			var p := vertices[vertex]
			if p.z < -6:
				check(absf(p.x) <= 2 and p.z >= -12, "Deck supports every north vertex %s" % p)
	for x: float in [0, 1.5, -5, 5]:
		walk.arrive(Transform3D(Basis.IDENTITY, Vector3(x, 0, -6)))
		for i in 40:
			walk.step(0.1, Vector2.UP, true)
		var stop := -9.25 if x == 0 else (-12.0 if x == 1.5 else -6.0)
		check(is_equal_approx(user.position.z, stop), "Manual stop at swing or rail, x=%s: %s" % [x, user.position])
		if x == 1.5:
			for i in 12:
				walk.step(0.1, Vector2.RIGHT, true)
			check(is_equal_approx(user.position.x, 2.0), "Side rail contains a sprint")
			for i in 30:
				walk.step(0.1, Vector2.DOWN, true)
			check(user.position.z > -6.0, "Return through the opening")
	view.free()


func test_shelter_covers_the_path_not_the_river() -> void:
	var world := Selva.instantiate() as Pavilion
	(Engine.get_main_loop() as SceneTree).root.add_child(world)
	# Include render-only rafters, fronds and ropes that a physics ray can't see.
	var shot := world.get_node("shot_waterfall") as Camera3D
	var seated := world.get_node("outdoor_seat_cascade/View") as Marker3D
	var landing := world.get_node("RiverDeck")
	var path := AABB(Vector3(-2.28, 0, -12.29), Vector3(4.56, 1.8, 4.75))
	for part: MeshInstance3D in landing.find_children("*", "MeshInstance3D", true, false):
		# Joinery batches are in metres; only the kit plants are scaled instances.
		if part.scale != Vector3.ONE:
			var bounds := part.global_transform * part.get_aabb()
			check(not bounds.intersects(path), "Foliage clear of the aisle: %s" % bounds)
		var faces := part.mesh.generate_triangle_mesh()
		for lip: Vector3 in [Vector3(-0.4, 11.4, -30.2), Vector3(2.1, 11.4, -30.2)]:
			for viewer: Node3D in [shot, seated]:
				check(faces.intersect_segment(part.to_local(viewer.global_position), part.to_local(lip)).is_empty(),
					"%s sees the fall crest past %s" % [viewer.name, part.get_path()])
		var water := Vector3(0.75, -2.2, -25)
		check(faces.intersect_segment(part.to_local(seated.global_position), part.to_local(water)).is_empty(),
			"Seated view clears the rail to the pool")
	var dry := AABB(Vector3(-2.7, -1, -12.65), Vector3(5.4, 6, 5.1))
	for entry in world.jungle.get_placed_aabbs():
		var bounds: AABB = entry.aabb
		check(not bounds.intersects(dry), "%s clear of the landing" % entry.kind)
	for x in range(-3, 4):
		for z in range(-13, -7):
			check(world.jungle.terrain_height(x, z) < -1, "Riverbank stays below footings at %s, %s" % [x, z])
	var rain := (world.get_node("RainCurtain") as MeshInstance3D).mesh
	var vertices: PackedVector3Array = rain.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	var river_edge := false
	for i in range(0, vertices.size(), 3):
		var triangle := AABB(vertices[i], Vector3.ZERO).expand(vertices[i + 1]).expand(vertices[i + 2])
		check(not triangle.intersects(dry), "No rain through the opening or over the swing")
		if triangle.end.z < dry.position.z and triangle.size.x > dry.size.x:
			river_edge = true
	check(river_edge, "Rain falls off the river end of the canopy")
	world.free()
