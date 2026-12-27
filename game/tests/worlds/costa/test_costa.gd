extends "res://tests/worlds/lightmap_case.gd"

const WorldContract = preload("res://core/world_contract.gd")
const WorldLoader = preload("res://core/world_loader.gd")
const Walk = preload("res://core/interaction/walk.gd")
const SessionState = preload("res://core/session.gd")
const AudioDirector = preload("res://core/audio/audio_director.gd")
const Desktop = preload("res://core/interaction/desktop.gd")
const Pendant = preload("res://worlds/shared/pendant.gd")
const Coastal = preload("res://decor/coastal/coastal.gd")
const Atmosphere = preload("res://worlds/costa/atmosphere.gd")
const CostaFloor = preload("res://worlds/costa/floor.gd")
const Binder = preload("res://core/presentation/desk_binder.gd")
const Neon = preload("res://worlds/shared/workspace_neon.gd")


func _bounds(node: Node3D) -> AABB:
	var result := AABB()
	if node is MeshInstance3D:
		result = node.global_transform * (node as MeshInstance3D).get_aabb()
	for part: MeshInstance3D in node.find_children("*", "MeshInstance3D", true, false):
		var box := part.global_transform * part.get_aabb()
		result = result.merge(box) if result.has_volume() else box
	return result


func test_costa_contract_profile_discovery_and_clearance() -> void:
	var discovered := WorldContract.discover_worlds("res://worlds", true)
	var ids: Array[StringName] = []
	for entry: Dictionary in discovered:
		ids.append(entry["id"])
	check(&"meridian" in ids and &"selva" in ids and &"vinter" in ids and &"costa" in ids,
		"WorldContract.discover_worlds finds meridian, selva, vinter, and costa: %s" % [ids])

	var path := "res://worlds/costa/costa.tscn"
	check(ResourceLoader.exists(path), "Costa scene exists")
	if not ResourceLoader.exists(path):
		return
	var tree := Engine.get_main_loop() as SceneTree
	var world := (load(path) as PackedScene).instantiate() as Node3D
	tree.root.add_child(world)

	var missing := WorldContract.validate(world)
	check(missing.is_empty(), "Costa satisfies WorldContract: %s" % [missing])
	check(WorldContract.is_playable(world), "Costa reports playable")

	var profile := WorldContract.profile_of(world)
	check(profile.id == &"costa", "Profile id is costa")
	check(profile.display_name == "Costa", "Profile display_name is Costa")
	check(profile.desk_scene != null, "Profile provides HeroDesk scene")
	check(profile.room_names == PackedStringArray(["Sea Terrace", "Arch Gallery", "Cliff Study"]),
		"Profile room names match Costa zones")
	check(profile.sound_zones.size() >= 4, "Profile declares spatial sound zones")

	var plan := profile.floor_plan as CostaFloor
	check(plan != null, "Profile provides CostaFloor plan")
	if plan:
		check(CostaFloor.STATIONS.size() == 12, "Costa defines 12 stations")
		check(plan.pr_boards().size() == 3, "Costa defines 3 PR boards")
		check(plan.surface(Vector3(0.0, 0.0, 2.0)) == "travertine", "Terracotta runner maps to stone footsteps")
		check(plan.surface(Vector3(6.0, 0.0, -2.0)) == "travertine", "Honed limestone floor maps to stone footsteps")
		check(plan.surface(Vector3(-15.5, 0.0, -0.15)) == "rug", "Fireside woven coastal rug maps to rug footsteps")
		check(plan.room_at(Vector3(5.2, 0.0, -3.65)) == 0, "Sea Terrace room_at")
		check(plan.room_at(Vector3(-5.4, 0.0, -3.65)) == 1, "Arch Gallery room_at")
		check(plan.room_at(Vector3(-21.2, 0.0, -3.65)) == 2, "Cliff Study room_at")
		check(not plan.glass_partitions().is_empty(), "Honey-cedar zone screens registered")
		check(plan.doorway_wall(true).is_empty(), "Freestanding solid bookcase does not invent an inward doorway")
		check(not plan.doorway_wall(false).is_empty(), "Slatted screen doorway wall defined")
		var acoustics := plan.room_acoustics(Vector3(-23.6, 0.0, -1.0))
		var wet: float = acoustics.get("wet_scale", 1.0)
		check(wet < 0.72, "Cliff Study walnut bookcases and coastal rugs keep acoustics controlled")

	var slots := world.find_children("desk_slot_*", "Node3D", true, false)
	check(slots.size() == 12, "Costa spawns 12 desk_slot_* anchors")
	for slot: Node in slots:
		var pendant_val: Variant = slot.get_meta(&"pendant", null)
		check(pendant_val is Pendant, "Each desk slot has a Pendant-typed alabaster light")
		if pendant_val is Pendant:
			var p: Pendant = pendant_val
			check(p.get_child_count(true) > 0 and p.get_child(0, true) is MeshInstance3D,
				"Alabaster pendant exposes halo core at child index 0")

	var foliage := world.get_node_or_null("PlanterFoliage") as Node3D
	check(foliage != null and foliage.get_child_count() == 12, "All 12 terracotta & stoneware olive planters populated")
	if foliage:
		var botany_shader := preload("res://decor/botany/botany.gdshader")
		var olive_mesh := preload("res://decor/botany/olive.res")
		for plant: Node in foliage.get_children():
			var mi := plant as MeshInstance3D
			check(mi != null and mi.mesh == olive_mesh, "Planter child %s mounts sculpted olive.res" % plant.name)
			if mi:
				var sm := mi.get_active_material(0) as ShaderMaterial
				check(sm != null and sm.shader == botany_shader,
					"%s uses non-TIME static botany shader" % mi.name)

	var flames := world.get_node_or_null("HearthFlames") as Node3D
	check(flames != null and flames.get_child_count() == 4, "Cycladic hearth flames mounted")

	var coastal := world.get_node("Coastal") as Coastal
	check(coastal != null, "Costa mounts Coastal exterior")
	if coastal:
		check(coastal.get_clearance_violations().is_empty(), "Zero coastal clearance violations inside villa")
		check(coastal.get_vista_violations().is_empty(), "Zero coastal vista corridor violations")

	var board_anchor := world.get_node("board") as Node3D
	var board_frame := world.get_node("Villa/BoardFrame") as MeshInstance3D
	var board_light := world.get_node("Lighting/Board") as SpotLight3D
	var board_cam := world.get_node("shot_board") as Camera3D
	check(is_zero_approx(board_anchor.position.x), "Costa board anchor centered at X=0")
	check(absf((board_frame.global_transform * board_frame.get_aabb()).get_center().x) < 0.05,
		"Costa BoardFrame monolith mesh centered at X=0")
	check(is_zero_approx(profile.board_approach.x), "Costa board approach centered at X=0")
	check(is_zero_approx(board_light.position.x), "Costa Board spotlight centered at X=0")
	check(is_zero_approx(board_cam.position.x), "Costa shot_board camera centered at X=0")

	world.free()


func test_costa_world_switcher_round_trip_and_zero_signal_leaks() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var session := tree.root.get_node("Session") as SessionState
	var prior_reduced := session.reduced_motion
	session.reduced_motion = true

	var baseline_conns := session.graphics.applied.get_connections().size()
	var loader := WorldLoader.new()
	tree.root.add_child(loader)

	loader.switch_to(&"meridian")
	check(loader.world != null and loader.world.name == &"Meridian", "Round-trip 1: Meridian active")
	loader.switch_to(&"costa")
	check(loader.world != null and loader.world.name == &"Costa", "Round-trip 2: Costa active")
	loader.switch_to(&"vinter")
	check(loader.world != null and loader.world.name == &"Vinter", "Round-trip 3: Vinter active")
	loader.switch_to(&"selva")
	check(loader.world != null and loader.world.name == &"Selva", "Round-trip 4: Selva active")
	loader.switch_to(&"costa")
	check(loader.world != null and loader.world.name == &"Costa", "Round-trip 5: Costa active again")
	var active_conns := session.graphics.applied.get_connections().size()
	loader.free()
	var after_conns := session.graphics.applied.get_connections().size()
	check(after_conns == baseline_conns,
		"World switcher round-trip leaves zero graphics.applied signal leaks (before=%d, active=%d, after=%d)" % [baseline_conns, active_conns, after_conns])
	session.reduced_motion = prior_reduced


func test_costa_real_poly_haven_pbr_bindings() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var world := (load("res://worlds/costa/costa.tscn") as PackedScene).instantiate() as Node3D
	tree.root.add_child(world)

	var expected_villa := {
		"Floor": "res://decor/finishes/limestone_tile.tres",
		"Runner": "res://decor/finishes/terracotta_tile.tres",
		"Walls": "res://decor/finishes/lime_plaster.tres",
		"RoofTrusses": "res://decor/finishes/coastal_cedar.tres",
		"Rugs": "res://decor/finishes/coastal_rug.tres",
		"Foundation": "res://decor/finishes/cliff_limestone.tres",
	}
	for part_name: String in expected_villa:
		var mi := world.get_node_or_null("Villa/" + part_name) as MeshInstance3D
		check(mi != null, "Villa has %s" % part_name)
		if mi and mi.mesh:
			var found := false
			for s in mi.mesh.get_surface_count():
				var mat := mi.get_active_material(s)
				if mat and mat.resource_path == expected_villa[part_name]:
					found = true
					break
			check(found, "Villa/%s binds real Poly Haven finish %s" % [part_name, expected_villa[part_name]])

	var coastal := world.get_node("Coastal") as Coastal
	var rock_tex: bool = coastal._cliff_mat.get_shader_parameter(&"use_rock_textures") == true
	var rock_ao: bool = coastal._cliff_mat.get_shader_parameter(&"use_rock_ao") == true
	var terrain_tex: bool = coastal._terrain_mat.get_shader_parameter(&"use_rock_textures") == true
	var terrain_ao: bool = coastal._terrain_mat.get_shader_parameter(&"use_rock_ao") == true
	check(rock_tex and terrain_tex, "Coastal cliffs and terrain bind real Poly Haven cliff_limestone textures")
	check(rock_ao and terrain_ao, "Coastal cliffs and terrain bind real Poly Haven cliff_limestone AO")
	check(coastal._bark_textured and coastal._pine_bark_textured,
		"Coastal cypress and stone pine bark bind real Poly Haven bark textures")
	check(coastal._bark_mat.albedo_texture != null and coastal._bark_mat.normal_texture != null,
		"Coastal bark has real albedo and normal maps")

	world.free()


func test_costa_lightmap_bakes_self_contained_and_valid() -> void:
	check_lightmap_bakes("costa")


func test_costa_pr_boards_navmesh_doorway_and_approach_reachability() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var session := tree.root.get_node("Session") as SessionState
	var prior_reduced := session.reduced_motion
	session.reduced_motion = true

	var view := SubViewport.new()
	view.own_world_3d = true
	tree.root.add_child(view)
	var loader := WorldLoader.new()
	view.add_child(loader)
	loader.switch_to(&"costa")

	var world := loader.world
	var boards := loader.binder.pr_boards.boards
	check(boards.size() == 3, "Costa mounts all 3 PR boards")

	var walkable := CostaFloor.new()
	var others: Dictionary[String, AABB] = {}
	for station in loader.binder.stations:
		others[station.slot.name] = _bounds(station.desk)
	for neon in loader.binder.neon_signs:
		others[neon.name] = _bounds(neon)
	for index in range(1, 4):
		var sign_name := "room_sign_%d" % index
		others[sign_name] = _bounds(world.get_node(sign_name) as Node3D)
	var foliage := world.get_node_or_null("PlanterFoliage")
	if foliage:
		for pot in foliage.get_children():
			if pot is Node3D:
				others[pot.name] = _bounds(pot as Node3D)

	var hearth_box := AABB(Vector3(-18.22, 0.0, 5.20), Vector3(4.32, 5.5, 1.04))
	others["HearthFireplace"] = hearth_box

	for i in boards.size():
		var board := boards[i]
		var bounds := _bounds(board)
		check(is_zero_approx(snappedf(bounds.position.y, 0.001)) and bounds.end.y < 1.8,
			"%s stands on the floor below eye level" % board.name)
		for id in others:
			check(not bounds.grow(-0.05).intersects(others[id]),
				"%s clear of %s" % [board.name, id])
		var footprint := Rect2(bounds.position.x, bounds.position.z, bounds.size.x, bounds.size.z)
		for polygon in walkable.get_polygon_count():
			var corners := walkable.get_polygon(polygon)
			var cell := Rect2(walkable.vertices[corners[0]].x, walkable.vertices[corners[0]].z, 0, 0)
			for corner in corners:
				cell = cell.expand(Vector2(walkable.vertices[corner].x, walkable.vertices[corner].z))
			check(not cell.intersects(footprint), "Nobody walks into %s" % board.name)
		check(board.find_children("*", "CollisionShape3D", true, false).size() == 1,
			"%s has a solid collision shape" % board.name)

	var map := NavigationServer3D.map_create()
	var region := NavigationServer3D.region_create()
	NavigationServer3D.map_set_use_async_iterations(map, false)
	NavigationServer3D.region_set_use_async_iterations(region, false)
	NavigationServer3D.region_set_map(region, map)
	NavigationServer3D.region_set_navigation_mesh(region, walkable)
	NavigationServer3D.map_force_update(map)

	var space := world.get_world_3d().direct_space_state
	var walker := PhysicsShapeQueryParameters3D.new()
	var capsule := CapsuleShape3D.new()
	capsule.radius = 0.29
	capsule.height = 1.75
	walker.shape = capsule

	var lobby := Vector3(0.0, 0.0, 1.5)
	var board_approach := WorldContract.profile_of(world).board_approach
	var board_route := NavigationServer3D.map_get_path(map, lobby, board_approach, true)
	var board_err := board_route[-1].distance_to(board_approach) if not board_route.is_empty() else INF
	check(not board_route.is_empty() and board_err < 0.04,
		"Directory board approach %s reachable from lobby (err=%.4f)" % [board_approach, board_err])
	walker.transform.origin = board_approach + Vector3.UP * 0.93
	walker.motion = Vector3.ZERO
	check(space.intersect_shape(walker).is_empty(),
		"Directory board approach %s clear of physics obstacles" % board_approach)
	var board_bounds := _bounds(world.get_node("Villa/BoardFrame") as Node3D)
	var board_foot := Rect2(board_bounds.position.x, board_bounds.position.z, board_bounds.size.x, board_bounds.size.z)
	for polygon in walkable.get_polygon_count():
		var corners := walkable.get_polygon(polygon)
		var cell := Rect2(walkable.vertices[corners[0]].x, walkable.vertices[corners[0]].z, 0, 0)
		for corner in corners:
			cell = cell.expand(Vector2(walkable.vertices[corner].x, walkable.vertices[corner].z))
		check(not cell.intersects(board_foot), "Nobody walks into centered BoardFrame")
	for i in boards.size():
		var board := boards[i]
		var p := board.to_global(Vector3(0.0, 0.0, 1.65))
		var approach := Vector3(p.x, 0.0, p.z)
		var route := NavigationServer3D.map_get_path(map, lobby, approach, true)
		var err := route[-1].distance_to(approach) if not route.is_empty() else INF
		check(not route.is_empty() and err < 0.04,
			"PR board %d approach %s reachable from lobby (err=%.4f)" % [i, approach, err])
		walker.transform.origin = approach + Vector3.UP * 0.93
		walker.motion = Vector3.ZERO
		check(space.intersect_shape(walker).is_empty(),
			"PR board %d approach %s clear of physics obstacles" % [i, approach])

	for station in loader.binder.stations:
		var stand_g := station.slot.to_global(Vector3(0.0, 0.0, 1.45))
		var stand := Vector3(stand_g.x, 0.0, stand_g.z)
		var route := NavigationServer3D.map_get_path(map, lobby, stand, true)
		var err := route[-1].distance_to(stand) if not route.is_empty() else INF
		check(not route.is_empty() and err < 0.08,
			"Station %s stand point %s reachable from lobby (err=%.4f)" % [station.slot.name, stand, err])

	# Central doorway between Arch Gallery and Fireside Lounge (X = -12.2, Z in [-2.55, +2.55]) stays unobstructed.
	for z: float in [-1.15, 0.0]:
		var start := Vector3(-10.0, 0.0, z)
		var foyer := Vector3(-13.0, 0.0, z)
		var path := NavigationServer3D.map_get_path(map, start, foyer, true)
		check(not path.is_empty() and path[0].is_equal_approx(start) and path[-1].distance_to(foyer) < 0.04,
			"Doorway straight path reachable from %s to %s" % [start, foyer])
		walker.transform.origin = start + Vector3.UP * 0.93
		walker.motion = foyer - start
		check(space.cast_motion(walker)[0] == 1.0,
			"Physics capsule sweeps cleanly through Arch Gallery doorway at z=%.2f" % z)

	NavigationServer3D.free_rid(region)
	NavigationServer3D.free_rid(map)
	view.free()
	session.reduced_motion = prior_reduced


func test_pool_terrace_round_trip() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var view := SubViewport.new()
	view.own_world_3d = true
	tree.root.add_child(view)
	var loader := WorldLoader.new()
	view.add_child(loader)
	loader.switch_to(&"costa")
	var world := loader.world
	var walk := Walk.new()
	world.add_child(walk)
	var plan := CostaFloor.new()
	walk.setup(loader.user, view.get_camera_3d(), plan)
	NavigationServer3D.map_set_use_async_iterations(walk.get_navigation_map(), false)
	NavigationServer3D.region_set_use_async_iterations(walk.get_rid(), false)
	NavigationServer3D.map_force_update(walk.get_navigation_map())
	var space := world.get_world_3d().direct_space_state
	var capsule := CapsuleShape3D.new()
	capsule.radius = 0.29
	capsule.height = 1.75
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = capsule
	var arrival := walk.body.global_transform
	# Simulated walk steps run without the normal physics frame flush.
	var sliders := world.find_children("Slider*", "StaticBody3D", true, false)
	var update_glass := func() -> void:
		world.notification(Node.NOTIFICATION_PROCESS)
		for panel: StaticBody3D in sliders:
			panel.force_update_transform()
	_check_glazing(walk, space, query, update_glass)
	_check_overview_clearance(walk, world, space, query, update_glass)
	_check_pool_perimeter(plan, walk.get_navigation_map(), space, query)
	walk.arrive(arrival)
	var seats := world.find_children("outdoor_seat_*", "Node3D", true, false)
	check(seats.size() == 4, "Four teak loungers")
	for seat: Node3D in seats:
		_check_lounger(seat, plan, space)
		var approach := (seat.get_node("Approach") as Marker3D).global_position
		_walk_clear(walk, approach, space, query, update_glass)
		_walk_clear(walk, arrival.origin, space, query, update_glass)
	_check_manual_crossings(walk, update_glass)
	view.free()


func _check_glazing(walk: Walk, space: PhysicsDirectSpaceState3D, query: PhysicsShapeQueryParameters3D,
		update_glass: Callable) -> void:
	var arrival := walk.body.global_transform
	for side: float in [-1.0, 1.0]:
		var ray := PhysicsRayQueryParameters3D.create(Vector3(side * 0.42, 1.4, -5.6), Vector3(side * 0.42, 1.4, -7))
		check(not space.intersect_ray(ray).is_empty(), "Closed sliding glass stops a ray on both leaves")
		walk.arrive(Transform3D(Basis.IDENTITY, Vector3(0, 0, -6.2 + side * 1.1)))
		update_glass.call()
		query.transform.origin = Vector3(0.5 * side, 0.93, -6.2 + side * 0.7)
		query.motion = Vector3(0, 0, -side * 1.4)
		check(space.cast_motion(query)[0] == 1.0, "Approaching from either side clears glass and bronze")
		ray.from.x = 1.6 * side
		ray.to.x = ray.from.x
		check(not space.intersect_ray(ray).is_empty(), "Fixed sidelights still block passage")
		walk.arrive(arrival)
		update_glass.call()


func _check_overview_clearance(walk: Walk, world: Node3D, space: PhysicsDirectSpaceState3D,
		query: PhysicsShapeQueryParameters3D, update_glass: Callable) -> void:
	walk.arrive(Transform3D(Basis.IDENTITY, Vector3(0, 0, -6.2)))
	update_glass.call()
	var overview := Camera3D.new()
	world.add_child(overview)
	overview.position.y = 15
	overview.make_current()
	update_glass.call()
	query.motion = Vector3.ZERO
	query.transform.origin = Vector3(0, 0.93, -6.2)
	check(space.intersect_shape(query).is_empty(), "Overview leaves a player in the doorway clear")
	overview.free()
	walk.eye.make_current()
	update_glass.call()


func _check_pool_perimeter(plan: CostaFloor, map: RID, space: PhysicsDirectSpaceState3D,
		query: PhysicsShapeQueryParameters3D) -> void:
	# The grid includes remote pot and console edges beyond its nominal bounds.
	var perimeter_ok := true
	var vertices := plan.vertices
	for polygon in plan.get_polygon_count():
		var corners := plan.get_polygon(polygon)
		var center := (vertices[corners[0]] + vertices[corners[2]]) * 0.5
		if plan.is_outdoors(center):
			var path := NavigationServer3D.map_get_path(map, Vector3(0, 0, -5), center, true)
			check(not path.is_empty() and path[-1].distance_to(center) < 0.04, "Connected deck at %s" % center)
		for vertex in corners:
			var point := vertices[vertex]
			if point.z <= -5.75:
				query.transform.origin = point + Vector3.UP * 0.93
				check(space.intersect_shape(query).is_empty(), "Clear at perimeter point %s" % point)
			if point.z < -5.75:
				perimeter_ok = perimeter_ok and (absf(point.x) <= 0.5 or plan.is_outdoors(point))
			perimeter_ok = perimeter_ok and point.z <= 6.0 and point.z >= -9.25
	check(perimeter_ok, "Every grid face stays on stone, including the far west windows")


func _check_lounger(seat: Node3D, plan: CostaFloor, space: PhysicsDirectSpaceState3D) -> void:
	var approach := (seat.get_node("Approach") as Marker3D).global_position
	var eye := (seat.get_node("View") as Marker3D).global_transform
	var center := seat.global_position
	var cushion := space.intersect_ray(PhysicsRayQueryParameters3D.create(center + Vector3.UP, center - Vector3.UP))
	var hit: Vector3 = cushion.get("position", Vector3.INF)
	check(center.distance_to(hit) < 0.06, "Hit marker on linen")
	check(seat.scale.is_equal_approx(Vector3.ONE) and eye.origin.y > 1.05 and eye.origin.y < 1.35
		and eye.basis.z.z > 0.9 and eye.basis.y.y > 0.98, "Seated at cushion height facing the cove")
	check(space.intersect_ray(PhysicsRayQueryParameters3D.create(eye.origin, eye.origin - eye.basis.z * 8)).is_empty(),
		"Clear sightline over the parapet")
	check(plan.is_outdoors(eye.origin) and plan.is_outdoors(approach)
		and not plan.is_outdoors(Vector3(center.x, 1, -5)), "Seat and approach outside glass")


func _walk_clear(walk: Walk, destination: Vector3, space: PhysicsDirectSpaceState3D,
		query: PhysicsShapeQueryParameters3D, update_glass: Callable) -> void:
	check(walk.go(destination), "Click route to %s" % destination)
	for i in 600:
		var before := walk.body.global_position
		walk.step(0.05, Vector2.ZERO)
		update_glass.call()
		query.transform.origin = before + Vector3.UP * 0.93
		query.motion = walk.body.global_position - before
		if space.cast_motion(query)[0] < 1.0 or not space.intersect_shape(query).is_empty():
			check(false, "Obstruction at %s on route to %s" % [before, destination])
			break
		if not walk.moving:
			break
	check(walk.body.global_position.distance_to(destination) < 0.04, "Walk reaches %s" % destination)


func _check_manual_crossings(walk: Walk, update_glass: Callable) -> void:
	for blocked: Vector3 in [Vector3(0, 0, -10), Vector3(0, 0, -12), Vector3(3.3, 0, -8.2),
			Vector3(8.55, 0, -7.42), Vector3(-5.45, 0, -7.02), Vector3(-7.25, 0, -7.62), Vector3(13, 0, -8)]:
		check(not walk.go(blocked), "No walk onto %s" % blocked)
	for x: float in [0.0, 1.6, -4.25, 11.5]:
		walk.arrive(Transform3D(Basis.IDENTITY, Vector3(x, 0, -5.55)))
		for i in 90:
			walk.step(0.05, Vector2.UP, true)
			update_glass.call()
		var end := walk.body.global_position
		if x == 0.0:
			check(end.z < -7 and end.z > -9.72, "Sprint stops on limestone before pool")
			for i in 90:
				walk.step(0.05, Vector2.DOWN, true)
				update_glass.call()
			check(walk.body.global_position.z > -5, "Manual return through door")
		else:
			check(end.z > -6, "Manual input cannot cross the fixed glass at %s" % x)


func test_costa_room_signs_double_sided_neons_and_cutaway() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var session := SessionState.new()
	var world := (load("res://worlds/costa/costa.tscn") as PackedScene).instantiate() as Node3D
	tree.root.add_child(world)
	var atmo: Node = world.call(&"create_atmosphere")
	atmo.name = "Atmosphere"
	world.add_child(atmo)
	var camera := Camera3D.new()
	world.add_child(camera)
	var binder := Binder.new()
	world.add_child(binder)
	binder.mount(session, world, "")

	check(binder.neon_signs.size() == 3, "Costa mounts all 3 workspace neon signs")
	var faces: Array[MeshInstance3D] = []
	var washes: Array[OmniLight3D] = []
	var energies: Array[float] = []
	for neon in binder.neon_signs:
		check(neon is Neon, "Costa neon uses shared WorkspaceNeon")
		check(not neon.visible, "Vacant Costa neon starts hidden")
		check(absf(neon.position.x) > 4.0, "Costa neon stays clear of central turquoise cove & yacht vista")
		var neon_faces := neon.find_children("*", "MeshInstance3D", true, false)
		var neon_washes := neon.find_children("*", "OmniLight3D", true, false)
		check(neon_faces.size() == 1 and neon_washes.size() == 1, "One face and one wash per Costa neon")
		if neon_faces.size() == 1 and neon_washes.size() == 1:
			var face := neon_faces[0] as MeshInstance3D
			var wash := neon_washes[0] as OmniLight3D
			check(face.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF, "Costa neon casts no shadows")
			check(not wash.shadow_enabled and wash.light_bake_mode == Light3D.BAKE_DISABLED, "Costa neon wash is local and shadowless")
			faces.append(face)
			washes.append(wash)
			energies.append(wash.light_energy)

	var expected_facings: Array[Vector3] = [Vector3.LEFT, Vector3.RIGHT, Vector3.RIGHT]
	var signs: Array[Label3D] = []
	for index in range(1, 4):
		var sign := world.get_node_or_null("room_sign_%d" % index) as Label3D
		check(sign != null, "Costa has room_sign_%d" % index)
		if not sign:
			continue
		signs.append(sign)
		check(is_equal_approx(sign.position.y, 2.42), "Costa room_sign_%d at y=2.42" % index)
		check(sign.global_transform.basis.z.is_equal_approx(expected_facings[index - 1]),
			"Costa room_sign_%d faces approach walkway" % index)
		var back := sign.get_node_or_null("BackInscription") as Label3D
		var light_front := sign.get_node_or_null("Backlight") as MeshInstance3D
		var light_back := sign.get_node_or_null("BacklightBack") as MeshInstance3D
		check(back != null and back.position.is_equal_approx(Vector3(0, 0, -0.092)) and back.basis.z.is_equal_approx(Vector3.FORWARD),
			"Costa room_sign_%d has mirrored BackInscription" % index)
		check(light_front != null and light_back != null and light_back.position.is_equal_approx(Vector3(0, 0, -0.078)),
			"Costa room_sign_%d has Backlight and BacklightBack" % index)
		var bounds := _bounds(sign)
		check(bounds.position.x > 2.85 or bounds.end.x < -2.85,
			"Costa room_sign_%d clears central X in [-2.85, 2.85] sea vista" % index)

	var agents := {
		"a": {"key": "a", "machineId": "pc", "workspaceId": "w1", "workspaceLabel": "Ovis World"},
		"b": {"key": "b", "machineId": "pc", "workspaceId": "w2", "workspaceLabel": "Costa"},
	}
	session.mirror.apply({"type": "world.snapshot", "rev": 1, "agents": agents, "machines": {"pc": {"name": "Studio"}}})

	var cutaway: RefCounted = world.call(&"create_cutaway", binder)
	var roof := world.get_node("Villa/RoofSoffit") as GeometryInstance3D
	var roof_outer := world.get_node("Villa/RoofOuter") as GeometryInstance3D
	var trusses := world.get_node("Villa/RoofTrusses") as GeometryInstance3D
	var lanterns := world.get_node("Villa/Lanterns") as GeometryInstance3D
	var flame1 := world.get_node("HearthFlames/HearthFlame_1") as GeometryInstance3D

	cutaway.call(&"reveal", camera, 1.0)
	check(not roof.visible and not roof_outer.visible and not trusses.visible and not lanterns.visible and not flame1.visible,
		"Costa cutaway hides roof soffit, roof outer, trusses, lanterns, and hearth flames")
	for sign in signs:
		check(not sign.is_visible_in_tree(), "Costa cutaway hides %s" % sign.name)
	for i in 3:
		check(not faces[i].is_visible_in_tree() and is_zero_approx(washes[i].light_energy),
			"Costa cutaway hides neon %d and extinguishes wash" % (i + 1))

	world.call(&"paint_room_decorations", 0, "")
	world.call(&"paint_room_decorations", 2, "Aegean")
	for i in 3:
		check(not faces[i].is_visible_in_tree() and not washes[i].is_visible_in_tree(),
			"Mid-cutaway neon paint stays hidden on neon %d" % (i + 1))

	cutaway.call(&"restore", camera)
	check(roof.visible and roof_outer.visible and trusses.visible and lanterns.visible and flame1.visible,
		"Restoring Costa cutaway restores roof soffit, roof outer, trusses, lanterns, and hearth flames")
	check(is_zero_approx(roof.transparency) and is_zero_approx(lanterns.transparency),
		"Restoring Costa cutaway restores exact transparency")
	for sign in signs:
		check(sign.is_visible_in_tree() and is_zero_approx(sign.transparency), "Restoring cutaway shows %s" % sign.name)
	var expected_after: Array[String] = ["", "Costa", "Aegean"]
	for i in 3:
		var title: String = expected_after[i]
		var occupied := not title.is_empty()
		check(faces[i].is_visible_in_tree() == occupied and is_zero_approx(faces[i].transparency),
			"Restored neon %d face visibility & opacity" % (i + 1))
		check(washes[i].is_visible_in_tree() == occupied and is_equal_approx(washes[i].light_energy, energies[i]),
			"Restored neon %d wash visibility & energy" % (i + 1))

	# Calling restore twice must remain safe (is_connected guard on binder.changed).
	cutaway.call(&"restore", camera)

	world.free()
	session.free()


func test_costa_atmosphere_sea_reflections_audio_and_transitions() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var session := tree.root.get_node("Session") as SessionState
	var prior_reduced := session.reduced_motion
	var prior_preset := session.graphics.preset
	var prior_overrides := session.graphics.overrides.duplicate()
	var prior_scale := session.graphics.render_scale
	session.reduced_motion = true

	var loader := WorldLoader.new()
	tree.root.add_child(loader)
	loader.switch_to(&"costa")

	var world := loader.world
	var atmo := world.get_node("Atmosphere") as Atmosphere
	check(atmo != null, "WorldLoader mounts Costa Atmosphere")

	# Mediterranean sea reflections follow live SSR toggle.
	var sea := world.get_node("Coastal/OceanSurface") as MeshInstance3D
	var sea_mat := sea.get_active_material(0) as ShaderMaterial
	var view := SubViewport.new()
	tree.root.add_child(view)
	session.graphics.select("ultra")
	for enabled: bool in [false, true]:
		session.graphics.overrides["ssr"] = enabled
		session.graphics.apply(view, null)
		check(is_same(sea_mat.get_shader_parameter(&"reflections"), enabled),
			"Mediterranean sea follows live Reflections setting when %s" % enabled)
	var sun := atmo._sun
	check(sun.directional_shadow_mode == DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS,
		"Ultra sun uses 4-split directional shadows")
	check(0.0 < sun.directional_shadow_split_1
		and sun.directional_shadow_split_1 < sun.directional_shadow_split_2
		and sun.directional_shadow_split_2 < sun.directional_shadow_split_3
		and sun.directional_shadow_split_3 < 1.0,
		"Ultra sun shadow cascades are strictly increasing (%.2f < %.2f < %.2f)" % [
			sun.directional_shadow_split_1, sun.directional_shadow_split_2, sun.directional_shadow_split_3])
	check(sun.directional_shadow_blend_splits,
		"Ultra sun blends directional shadow cascade splits")
	check(is_zero_approx(sun.light_angular_distance),
		"Ultra sun keeps light_angular_distance at 0 to avoid PCSS stipple")
	view.free()

	# Mount Desktop + AudioDirector and verify all 6 Costa stems.
	var settings := CanvasLayer.new()
	settings.visible = false
	world.add_child(settings)
	var desktop := Desktop.new()
	world.add_child(desktop)
	desktop.setup(world, loader.user, settings, loader.binder)
	var audio := desktop.audio as AudioDirector
	check(audio != null, "Desktop mounts AudioDirector on Costa")
	check(audio.zone_send_at(Vector3(0.0, 1.65, 3.5)) > 0.0, "Lobby sound zone active")

	var hearth_s := audio.get_node_or_null("costa_hearth") as AudioStreamPlayer3D
	var night_s := audio.get_node_or_null("costa_night") as AudioStreamPlayer3D
	var chime_s := audio.get_node_or_null("costa_chime") as AudioStreamPlayer3D
	check(hearth_s != null and hearth_s.position.distance_to(Vector3(-15.50, 0.74, 5.74)) < 0.05,
		"costa_hearth anchored inside Cycladic fireplace")
	check(audio.find_child("costa_surf*", true, false) != null, "costa_surf bed mounted")
	check(audio.find_child("costa_breeze*", true, false) != null, "costa_breeze bed mounted")
	check(audio.find_child("costa_squall*", true, false) != null, "costa_squall bed mounted")
	check(night_s != null, "costa_night mounted")
	check(chime_s != null and chime_s.stream is AudioStreamOggVorbis and not (chime_s.stream as AudioStreamOggVorbis).loop,
		"costa_chime loaded as non-looping OggVorbis without touching core AudioDirector")

	# Exercise day / golden sunset / moonlit night / coastal squall / cutaway / low-detail / reduced-motion transitions.
	var curtain := world.get_node("RainCurtain") as MeshInstance3D
	var gi := world.get_node("NightGI") as LightmapGI
	var moon := world.get_node("Lighting/Moon") as SpotLight3D
	var hearth_light := world.get_node("Lighting/HearthFire") as OmniLight3D
	var salon := world.get_node("Lighting/Salon") as SpotLight3D
	var coastal := world.get_node("Coastal") as Coastal

	atmo.capture(10.5, &"clear", false)
	check(not curtain.visible, "Rain curtain hidden on clear Mediterranean morning")
	check(curtain.get_aabb().position.z < -10.7, "Squall falls beyond the pool rail, not through walkers or linen")
	var surf := audio.find_child("costa_surf*", true, false) as AudioStreamPlayer3D
	var start := loader.user.global_position
	audio._process(1.0)
	var inside := surf.volume_linear
	loader.user.global_position = Vector3(0, 0, -6.2)
	audio._process(0.05)
	var crossing := surf.volume_linear
	loader.user.global_position = Vector3(8.5, 0, -8.15)
	audio._process(1.0)
	check(inside < crossing and crossing < surf.volume_linear and surf.volume_linear > inside * 1.3,
		"Surf comes forward across the open arch and stays present by the loungers")
	loader.user.global_position = start
	audio._process(2.0)
	check(absf(surf.volume_linear - inside) < 0.001, "Returning restores the indoor surf mix")
	check(gi.light_data == Atmosphere.DAY, "Daytime swaps to day.lmbake")
	check(hearth_light.visible and hearth_light.light_energy > 1.5, "Cycladic hearth glows warmly")
	var salon_clear := salon.light_energy
	atmo.weather.set_state(&"overcast", 0.0)
	atmo._apply(false)
	check(salon.light_energy > salon_clear, "Daytime accent fill lifts under overcast coastal sky")
	audio._process(0.05)

	atmo.capture(17.5, &"clear", false)
	check(atmo.clock.daylight > 0.0 and not curtain.visible, "Golden Mediterranean sunset transition succeeds")

	atmo.capture(22.5, &"clear", false)
	check(atmo.clock.night and gi.light_data != Atmosphere.DAY, "Nighttime swaps to night.lmbake")
	var moon_clear := moon.light_energy
	check(moon.visible and moon_clear > 1.0, "Mediterranean moonlight shines on clear night")
	atmo.weather.set_state(&"rain", 0.0)
	atmo._apply(false)
	check(moon.light_energy < moon_clear * 0.3, "Moon dims under coastal squall clouds at night")
	atmo.weather.set_state(&"clear", 0.0)
	atmo._apply(false)
	check(is_equal_approx(moon.light_energy, moon_clear), "Moon recovers when night clears")
	atmo.cutaway(1.0)
	check(not moon.visible and not hearth_light.visible, "Moon and hearth fire extinguish in cutaway")
	atmo.cutaway(0.0)
	check(moon.visible and hearth_light.visible, "Moon and hearth fire restore on leaving cutaway")
	audio._process(0.05)
	check(night_s.volume_linear > 0.0, "Mediterranean night stem fades in at night")

	# RainCurtain visibility owned by Atmosphere across mid-cutaway squall shifts.
	atmo.capture(14.0, &"clear", false)
	atmo.cutaway(1.0)
	atmo.weather.set_state(&"rain", 0.0)
	atmo._apply(false)
	check(not curtain.visible, "Rain curtain stays hidden mid-cutaway even when squall starts")
	atmo.cutaway(0.0)
	check(curtain.visible, "Rain curtain appears cleanly when leaving cutaway into squall")
	atmo.weather.set_state(&"clear", 0.0)
	atmo._apply(false)
	check(not curtain.visible, "Rain curtain hides when squall clears")

	# Reduced motion freezes fire flicker and propagates to Coastal.
	atmo.capture(22.5, &"rain", true)
	check(coastal._reduced_motion, "Reduced motion propagates to Coastal ocean & vessels")
	var e1 := hearth_light.light_energy
	atmo._apply(true)
	check(is_equal_approx(hearth_light.light_energy, e1), "Reduced motion freezes hearth light flicker")

	session.graphics.select("low")
	session.graphics.applied.emit("low")
	check(coastal._low_detail, "Low preset propagates to Coastal")
	check(sun.directional_shadow_mode == DirectionalLight3D.SHADOW_ORTHOGONAL
		and not sun.directional_shadow_blend_splits
		and is_zero_approx(sun.light_angular_distance),
		"Low preset restores orthogonal non-blended sun shadows without PCSS")

	session.graphics.select("high")
	session.graphics.applied.emit("high")
	check(not coastal._low_detail, "High preset restores Coastal detail")
	check(sun.directional_shadow_mode == DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
		and sun.directional_shadow_blend_splits
		and is_zero_approx(sun.light_angular_distance),
		"High preset restores 2-split blended sun shadows without PCSS")

	session.graphics.select(prior_preset)
	session.graphics.set_render_scale(prior_scale)
	session.graphics.overrides.assign(prior_overrides)
	session.graphics.applied.emit(prior_preset)
	session.reduced_motion = prior_reduced
	desktop.free()
	loader.free()


func test_costa_infinity_pool_sconces_uplights_and_bounce() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var session := tree.root.get_node("Session") as SessionState
	var prior_reduced := session.reduced_motion
	var prior_preset := session.graphics.preset
	var prior_overrides := session.graphics.overrides.duplicate()
	var prior_scale := session.graphics.render_scale
	session.reduced_motion = true

	var loader := WorldLoader.new()
	tree.root.add_child(loader)
	loader.switch_to(&"costa")
	var world := loader.world
	var atmo := world.get_node("Atmosphere") as Atmosphere

	# 1) Infinity pool water shader binding, shadow hygiene, SSR & reduced-motion sync.
	var pool := world.get_node_or_null("Villa/InfinityWater") as MeshInstance3D
	check(pool != null, "Villa/InfinityWater node exists")
	if pool:
		check(pool.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF,
			"InfinityWater disables shadow casting")
		check(pool.gi_mode == GeometryInstance3D.GI_MODE_DISABLED,
			"InfinityWater disables static lightmap GI")
		var pool_mat := pool.material_override as ShaderMaterial
		var expected_shader := preload("res://worlds/costa/infinity_pool.gdshader")
		check(pool_mat != null and pool_mat.shader == expected_shader,
			"InfinityWater binds infinity_pool.gdshader")
		if pool_mat:
			var view := SubViewport.new()
			tree.root.add_child(view)
			session.graphics.select("ultra")
			for enabled: bool in [false, true]:
				session.graphics.overrides["ssr"] = enabled
				session.graphics.apply(view, null)
				check(is_same(pool_mat.get_shader_parameter(&"reflections"), enabled),
					"Infinity pool follows live SSR setting when %s" % enabled)
			view.free()
			atmo.capture(10.5, &"clear", true)
			check(is_same(pool_mat.get_shader_parameter(&"still"), true),
				"Reduced motion propagates to infinity pool shader")
			var day_dl: float = pool_mat.get_shader_parameter(&"daylight")
			var day_lg: float = pool_mat.get_shader_parameter(&"lantern_glow")
			check(day_dl > 0.9,
				"Daytime propagates to infinity pool shader")
			check(day_lg < 0.05,
				"Clear daytime keeps pool lantern reflections off")
			atmo.capture(22.5, &"clear", false)
			check(is_same(pool_mat.get_shader_parameter(&"still"), false),
				"Motion resumes on infinity pool when reduced_motion is false")
			var night_lg: float = pool_mat.get_shader_parameter(&"lantern_glow")
			check(night_lg > 0.9,
				"Nighttime enables warm bronze terrace lantern reflections on infinity pool")

	# 2) Sculpted pier sconces, carved arch uplights, and resort floor lanterns.
	var lighting := world.get_node("Lighting") as Node3D
	var sconces := lighting.find_children("Sconce*", "OmniLight3D", false, false)
	var uplights := lighting.find_children("ArchUplight*", "SpotLight3D", false, false)
	var resort_lanterns := lighting.find_children("ResortLantern*", "OmniLight3D", false, false)
	check(sconces.size() == 15, "All 15 sculpted pier sconces mounted in Lighting (got %d)" % sconces.size())
	check(uplights.size() == 6, "All 6 carved arch uplights mounted in Lighting (got %d)" % uplights.size())
	check(resort_lanterns.size() == 5, "All 5 resort floor lantern pools mounted in Lighting (got %d)" % resort_lanterns.size())
	for group: Array in [sconces, uplights, resort_lanterns]:
		for item: Node in group:
			var l := item as Light3D
			check(not l.shadow_enabled and l.light_cull_mask == 1,
				"%s is unshadowed and restricted to interior/villa layer 1" % l.name)

	# Clear Mediterranean daytime turns night sconces & arch uplights off, while sunlit floor bounce lifts arches.
	atmo.capture(10.5, &"clear", true)
	var sconce_nw := lighting.get_node("SconceNaveNW") as OmniLight3D
	var arch_nw := lighting.get_node("ArchUplightNaveNW") as SpotLight3D
	var lantern_e := lighting.get_node("ResortLanternEastA") as OmniLight3D
	check(not sconce_nw.visible and not arch_nw.visible and not lantern_e.visible,
		"Clear daytime keeps pier sconces, arch uplights, and terrace floor lanterns off")
	check(atmo._floor_bounce.size() == 7, "Seven upward sunlit limestone bounce cones mounted")
	for fill: SpotLight3D in atmo._floor_bounce:
		check(fill.visible and fill.light_energy > 0.35 and fill.light_cull_mask == 1 and is_zero_approx(fill.light_specular),
			"Sunlit limestone bounce cone lifts arches diffusely without specular or exterior leak")

	# Nighttime activates warm 2700K sconces, arch uplights, and terrace lanterns and extinguishes day floor bounce.
	atmo.capture(22.5, &"clear", true)
	check(sconce_nw.visible and sconce_nw.light_energy > 0.4, "Nighttime illuminates pier sconces")
	check(arch_nw.visible and arch_nw.light_energy > 0.5, "Nighttime illuminates carved arch uplights")
	check(lantern_e.visible and lantern_e.light_energy > 0.8, "Nighttime illuminates terrace resort floor lanterns")
	for fill: SpotLight3D in atmo._floor_bounce:
		check(not fill.visible and is_zero_approx(fill.light_energy),
			"Nighttime turns off sunlit limestone floor bounce")

	session.graphics.select(prior_preset)
	session.graphics.set_render_scale(prior_scale)
	session.graphics.overrides.assign(prior_overrides)
	session.graphics.applied.emit(prior_preset)
	session.reduced_motion = prior_reduced
	loader.free()
