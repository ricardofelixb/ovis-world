extends "res://tests/worlds/lightmap_case.gd"

const WorldContract = preload("res://core/world_contract.gd")
const WorldLoader = preload("res://core/world_loader.gd")
const SessionState = preload("res://core/session.gd")
const AudioDirector = preload("res://core/audio/audio_director.gd")
const OfficeOverview = preload("res://core/interaction/office_overview.gd")
const Desktop = preload("res://core/interaction/desktop.gd")
const Pendant = preload("res://worlds/shared/pendant.gd")
const Alpine = preload("res://decor/alpine/alpine.gd")
const Atmosphere = preload("res://worlds/vinter/atmosphere.gd")
const VinterFloor = preload("res://worlds/vinter/floor.gd")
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


func test_vinter_contract_profile_discovery_and_clearance() -> void:
	var discovered := WorldContract.discover_worlds("res://worlds", true)
	var ids: Array[StringName] = []
	for entry: Dictionary in discovered:
		ids.append(entry["id"])
	check(&"meridian" in ids and &"selva" in ids and &"vinter" in ids,
		"WorldContract.discover_worlds finds meridian, selva, and vinter: %s" % [ids])

	var path := "res://worlds/vinter/vinter.tscn"
	check(ResourceLoader.exists(path), "Vinter scene exists")
	if not ResourceLoader.exists(path):
		return
	var tree := Engine.get_main_loop() as SceneTree
	var world := (load(path) as PackedScene).instantiate() as Node3D
	tree.root.add_child(world)

	var missing := WorldContract.validate(world)
	check(missing.is_empty(), "Vinter satisfies WorldContract: %s" % [missing])
	check(WorldContract.is_playable(world), "Vinter reports playable")

	var profile := WorldContract.profile_of(world)
	check(profile.id == &"vinter", "Profile id is vinter")
	check(profile.display_name == "Vinter", "Profile display_name is Vinter")
	check(profile.desk_scene != null, "Profile provides HeroDesk scene")
	check(profile.room_names == PackedStringArray(["Glacier Hall", "Timber Loft", "Hearth Study"]),
		"Profile room names match Vinter zones")
	check(profile.sound_zones.size() >= 4, "Profile declares spatial sound zones")

	var plan := profile.floor_plan as VinterFloor
	check(plan != null, "Profile provides VinterFloor plan")
	if plan:
		check(VinterFloor.STATIONS.size() == 12, "Vinter defines 12 stations")
		check(plan.pr_boards().size() == 3, "Vinter defines 3 PR boards")
		check(plan.surface(Vector3(0.0, 0.0, 2.0)) == "travertine", "Central slate runner maps to stone footsteps")
		check(plan.surface(Vector3(6.0, 0.0, -2.0)) == "oak", "Nordic cedar floor maps to wood footsteps")
		check(plan.surface(Vector3(-15.5, 0.0, -0.15)) == "rug", "Fireside wool rug maps to rug footsteps")
		check(plan.room_at(Vector3(5.2, 0.0, -3.65)) == 0, "Glacier Hall room_at")
		check(plan.room_at(Vector3(-5.4, 0.0, -3.65)) == 1, "Timber Loft room_at")
		check(plan.room_at(Vector3(-21.2, 0.0, -3.65)) == 2, "Hearth Study room_at")
		check(not plan.glass_partitions().is_empty(), "Slatted cedar zone screens registered")
		check(plan.doorway_wall(true).is_empty(), "Freestanding solid bookcase does not invent an inward doorway")
		check(not plan.doorway_wall(false).is_empty(), "Slatted screen doorway wall defined")
		var acoustics := plan.room_acoustics(Vector3(-23.6, 0.0, -1.0))
		var wet: float = acoustics.get("wet_scale", 1.0)
		check(wet < 0.70, "Timber & wool cabin acoustics stay warm and controlled")

	var slots := world.find_children("desk_slot_*", "Node3D", true, false)
	check(slots.size() == 12, "Vinter spawns 12 desk_slot_* anchors")
	for slot: Node in slots:
		var pendant_val: Variant = slot.get_meta(&"pendant", null)
		check(pendant_val is Pendant, "Each desk slot has a Pendant-typed opal light")
		if pendant_val is Pendant:
			var p: Pendant = pendant_val
			check(p.get_child_count(true) > 0 and p.get_child(0, true) is MeshInstance3D,
				"Opal pendant exposes halo core at child index 0")

	var foliage := world.get_node_or_null("PlanterFoliage") as Node3D
	check(foliage != null and foliage.get_child_count() == 12, "All 12 potted olive planters populated")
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
	check(flames != null and flames.get_child_count() == 6, "Hearth and cast-iron stove flames mounted")

	var alpine := world.get_node("Alpine") as Alpine
	check(alpine != null, "Vinter mounts Alpine exterior")
	if alpine:
		check(alpine.get_clearance_violations().is_empty(), "Zero alpine clearance violations inside cabin")
		check(alpine.get_vista_violations().is_empty(), "Zero alpine vista corridor violations")

	var board_anchor := world.get_node("board") as Node3D
	var board_frame := world.get_node("Cabin/BoardFrame") as MeshInstance3D
	var board_light := world.get_node("Lighting/Board") as SpotLight3D
	var board_cam := world.get_node("shot_board") as Camera3D
	check(is_zero_approx(board_anchor.position.x), "Vinter board anchor centered at X=0")
	check(absf((board_frame.global_transform * board_frame.get_aabb()).get_center().x) < 0.05,
		"Vinter BoardFrame monolith mesh centered at X=0")
	check(is_zero_approx(profile.board_approach.x), "Vinter board approach centered at X=0")
	check(is_zero_approx(board_light.position.x), "Vinter Board spotlight centered at X=0")
	check(is_zero_approx(board_cam.position.x), "Vinter shot_board camera centered at X=0")

	world.free()


func test_vinter_world_switcher_round_trip_and_zero_signal_leaks() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var session := tree.root.get_node("Session") as SessionState
	var prior_reduced := session.reduced_motion
	session.reduced_motion = true

	var baseline_conns := session.graphics.applied.get_connections().size()
	var loader := WorldLoader.new()
	tree.root.add_child(loader)

	loader.switch_to(&"meridian")
	check(loader.world != null and loader.world.name == &"Meridian", "Round-trip 1: Meridian active")
	loader.switch_to(&"vinter")
	check(loader.world != null and loader.world.name == &"Vinter", "Round-trip 2: Vinter active")
	loader.switch_to(&"selva")
	check(loader.world != null and loader.world.name == &"Selva", "Round-trip 3: Selva active")
	loader.switch_to(&"vinter")
	check(loader.world != null and loader.world.name == &"Vinter", "Round-trip 4: Vinter active again")
	var active_conns := session.graphics.applied.get_connections().size()
	loader.free()
	var after_conns := session.graphics.applied.get_connections().size()
	check(after_conns == baseline_conns,
		"World switcher round-trip leaves zero graphics.applied signal leaks (before=%d, active=%d, after=%d)" % [baseline_conns, active_conns, after_conns])
	session.reduced_motion = prior_reduced


func test_vinter_real_poly_haven_pbr_bindings() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var world := (load("res://worlds/vinter/vinter.tscn") as PackedScene).instantiate() as Node3D
	tree.root.add_child(world)

	var expected_cabin := {
		"Floor": "res://decor/finishes/nordic_cedar.tres",
		"Hearth": "res://decor/finishes/alpine_stone.tres",
		"RoofSnow": "res://decor/finishes/fresh_snow.tres",
		"Runner": "res://decor/finishes/slate_tile.tres",
		"RoofOuter": "res://decor/finishes/charred_wood.tres",
		"Rugs": "res://decor/finishes/wool_rug.tres",
	}
	for part_name: String in expected_cabin:
		var mi := world.get_node_or_null("Cabin/" + part_name) as MeshInstance3D
		check(mi != null, "Cabin has %s" % part_name)
		if mi and mi.mesh:
			var found := false
			for s in mi.mesh.get_surface_count():
				var mat := mi.get_active_material(s)
				if mat and mat.resource_path == expected_cabin[part_name]:
					found = true
					break
			check(found, "Cabin/%s binds real Poly Haven finish %s" % [part_name, expected_cabin[part_name]])

	var alpine := world.get_node("Alpine") as Alpine
	var snow_tex: bool = alpine._terrain_mat.get_shader_parameter(&"use_snow_textures") == true
	var snow_ao: bool = alpine._terrain_mat.get_shader_parameter(&"use_snow_ao") == true
	var rock_tex: bool = alpine._rock_mat.get_shader_parameter(&"use_rock_textures") == true
	var rock_ao: bool = alpine._rock_mat.get_shader_parameter(&"use_rock_ao") == true
	check(snow_tex, "Alpine snow terrain binds real Poly Haven fresh_snow textures")
	check(snow_ao, "Alpine snow terrain binds real Poly Haven fresh_snow AO")
	check(rock_tex, "Alpine granite rocks bind real Poly Haven alpine_stone textures")
	check(rock_ao, "Alpine granite rocks bind real Poly Haven alpine_stone AO")
	check(alpine._bark_textured, "Alpine conifer bark binds real Poly Haven bark textures")
	check(alpine._bark_mat.albedo_texture != null and alpine._bark_mat.normal_texture != null,
		"Alpine conifer bark has real albedo and normal maps")

	world.free()


func test_vinter_layered_ridges_frame_the_lake_from_both_windows() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var world := (load("res://worlds/vinter/vinter.tscn") as PackedScene).instantiate() as Node3D
	tree.root.add_child(world)
	var massif := world.get_node("Alpine/MountainMassif") as MeshInstance3D
	var mat := massif.get_active_material(0) as ShaderMaterial
	check(massif.gi_mode == GeometryInstance3D.GI_MODE_DISABLED, "Backdrop stays outside cabin GI")
	var mode: int = mat.get_shader_parameter(&"surface_mode")
	check(mode == 1, "Massif uses the mountain surface")
	for finish: String in ["rock", "snow"]:
		var enabled: bool = mat.get_shader_parameter("use_%s_textures" % finish)
		check(enabled, "Massif enables %s" % finish)
		for channel: String in ["albedo", "normal", "ao"]:
			var param := "%s_%s_tex" % [finish, channel]
			check(mat.get_shader_parameter(param) is Texture2D, "Massif binds %s" % param)

	var vertices: PackedVector3Array = massif.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	for shot: String in ["shot_arrival", "shot_lake_vista"]:
		var camera := world.get_node(shot) as Camera3D
		var near := Vector2.ZERO
		var far := Vector2.ZERO
		var saddle := 0.0
		# Compare apparent heights (rise / run) in the central gap and flanking panes.
		for vertex in vertices:
			var ray := massif.to_global(vertex) - camera.global_position
			if ray.z >= 0.0:
				continue
			var x := absf(ray.x / ray.z)
			var rise := ray.y / -ray.z
			if x < 0.06:
				saddle = maxf(saddle, rise)
			elif x > 0.20 and x < 0.55:
				var side := 0 if ray.x < 0.0 else 1
				if -ray.z < 280.0:
					near[side] = maxf(near[side], rise)
				elif -ray.z > 450.0:
					far[side] = maxf(far[side], rise)
		check(saddle < 0.15, "%s leaves the lake and aurora gap open" % shot)
		for side in 2:
			check(near[side] > 0.09 and far[side] > near[side] + 0.06,
				"%s side %d shows distant peaks above foothills: %.2f / %.2f" % [shot, side, far[side], near[side]])
	world.free()


func test_vinter_lightmap_bakes_self_contained_and_valid() -> void:
	check_lightmap_bakes("vinter")


func test_vinter_pr_boards_navmesh_doorway_and_approach_reachability() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var session := tree.root.get_node("Session") as SessionState
	var prior_reduced := session.reduced_motion
	session.reduced_motion = true

	var view := SubViewport.new()
	view.own_world_3d = true
	tree.root.add_child(view)
	var loader := WorldLoader.new()
	view.add_child(loader)
	loader.switch_to(&"vinter")

	var world := loader.world
	var boards := loader.binder.pr_boards.boards
	check(boards.size() == 3, "Vinter mounts all 3 PR boards")

	var walkable := VinterFloor.new()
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

	var hearth_box := AABB(Vector3(-18.38, 0.0, 5.22), Vector3(4.62, 5.5, 1.23))
	var stove_box := AABB(Vector3(15.35, 0.0, -4.85), Vector3(1.15, 5.5, 1.35))
	others["HearthFireplace"] = hearth_box
	others["WoodStove"] = stove_box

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
	var board_bounds := _bounds(world.get_node("Cabin/BoardFrame") as Node3D)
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

	# Every station desk approach must be reachable on the navmesh from the lobby.
	for station in loader.binder.stations:
		var stand_g := station.slot.to_global(Vector3(0.0, 0.0, 1.45))
		var stand := Vector3(stand_g.x, 0.0, stand_g.z)
		var route := NavigationServer3D.map_get_path(map, lobby, stand, true)
		var err := route[-1].distance_to(stand) if not route.is_empty() else INF
		check(not route.is_empty() and err < 0.08,
			"Station %s stand point %s reachable from lobby (err=%.4f)" % [station.slot.name, stand, err])

	# Central doorway between Timber Loft and Fireside Lounge (X = -12.2, Z in [-2.55, +2.55]) stays unobstructed.
	for z: float in [-1.15, 0.0]:
		var start := Vector3(-10.0, 0.0, z)
		var foyer := Vector3(-13.0, 0.0, z)
		var path := NavigationServer3D.map_get_path(map, start, foyer, true)
		check(not path.is_empty() and path[0].is_equal_approx(start) and path[-1].distance_to(foyer) < 0.04,
			"Doorway straight path reachable from %s to %s" % [start, foyer])
		walker.transform.origin = start + Vector3.UP * 0.93
		walker.motion = foyer - start
		check(space.cast_motion(walker)[0] == 1.0,
			"Physics capsule sweeps cleanly through Timber Loft doorway at z=%.2f" % z)

	NavigationServer3D.free_rid(region)
	NavigationServer3D.free_rid(map)
	view.free()
	session.reduced_motion = prior_reduced


func test_vinter_room_signs_double_sided_neons_and_cutaway() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var session := SessionState.new()
	var world := (load("res://worlds/vinter/vinter.tscn") as PackedScene).instantiate() as Node3D
	tree.root.add_child(world)
	var atmo: Node = world.call(&"create_atmosphere")
	atmo.name = "Atmosphere"
	world.add_child(atmo)
	var camera := Camera3D.new()
	world.add_child(camera)
	var binder := Binder.new()
	world.add_child(binder)
	binder.mount(session, world, "")

	check(binder.neon_signs.size() == 3, "Vinter mounts all 3 workspace neon signs")
	var faces: Array[MeshInstance3D] = []
	var washes: Array[OmniLight3D] = []
	var energies: Array[float] = []
	for neon in binder.neon_signs:
		check(neon is Neon, "Vinter neon uses shared WorkspaceNeon")
		check(not neon.visible, "Vacant Vinter neon starts hidden")
		check(absf(neon.position.x) > 4.0, "Vinter neon stays clear of central frozen-lake vista")
		var neon_faces := neon.find_children("*", "MeshInstance3D", true, false)
		var neon_washes := neon.find_children("*", "OmniLight3D", true, false)
		check(neon_faces.size() == 1 and neon_washes.size() == 1, "One face and one wash per Vinter neon")
		if neon_faces.size() == 1 and neon_washes.size() == 1:
			var face := neon_faces[0] as MeshInstance3D
			var wash := neon_washes[0] as OmniLight3D
			check(face.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF, "Vinter neon casts no shadows")
			check(not wash.shadow_enabled and wash.light_bake_mode == Light3D.BAKE_DISABLED, "Vinter neon wash is local and shadowless")
			faces.append(face)
			washes.append(wash)
			energies.append(wash.light_energy)

	var expected_facings: Array[Vector3] = [Vector3.LEFT, Vector3.RIGHT, Vector3.RIGHT]
	var signs: Array[Label3D] = []
	for index in range(1, 4):
		var sign := world.get_node_or_null("room_sign_%d" % index) as Label3D
		check(sign != null, "Vinter has room_sign_%d" % index)
		if not sign:
			continue
		signs.append(sign)
		check(is_equal_approx(sign.position.y, 2.42), "Vinter room_sign_%d at y=2.42" % index)
		check(sign.global_transform.basis.z.is_equal_approx(expected_facings[index - 1]),
			"Vinter room_sign_%d faces approach walkway" % index)
		var back := sign.get_node_or_null("BackInscription") as Label3D
		var light_front := sign.get_node_or_null("Backlight") as MeshInstance3D
		var light_back := sign.get_node_or_null("BacklightBack") as MeshInstance3D
		check(back != null and back.position.is_equal_approx(Vector3(0, 0, -0.092)) and back.basis.z.is_equal_approx(Vector3.FORWARD),
			"Vinter room_sign_%d has mirrored BackInscription" % index)
		check(light_front != null and light_back != null and light_back.position.is_equal_approx(Vector3(0, 0, -0.078)),
			"Vinter room_sign_%d has Backlight and BacklightBack" % index)
		var bounds := _bounds(sign)
		check(bounds.position.x > 2.85 or bounds.end.x < -2.85,
			"Vinter room_sign_%d clears central X in [-2.85, 2.85] lake vista" % index)

	var agents := {
		"a": {"key": "a", "machineId": "pc", "workspaceId": "w1", "workspaceLabel": "Ovis World"},
		"b": {"key": "b", "machineId": "pc", "workspaceId": "w2", "workspaceLabel": "Vinter"},
	}
	session.mirror.apply({"type": "world.snapshot", "rev": 1, "agents": agents, "machines": {"pc": {"name": "Studio"}}})

	var cutaway: RefCounted = world.call(&"create_cutaway", binder)
	var roof := world.get_node("Cabin/RoofSoffit") as GeometryInstance3D
	var snow_roof := world.get_node("Cabin/RoofSnow") as GeometryInstance3D
	var trusses := world.get_node("Cabin/RoofTrusses") as GeometryInstance3D
	var lanterns := world.get_node("Cabin/Lanterns") as GeometryInstance3D
	var flame1 := world.get_node("HearthFlames/HearthFlame_1") as GeometryInstance3D

	cutaway.call(&"reveal", camera, 1.0)
	check(not roof.visible and not snow_roof.visible and not trusses.visible and not lanterns.visible and not flame1.visible,
		"Vinter cutaway hides roof soffit, roof snow, trusses, lanterns, and hearth flames")
	for sign in signs:
		check(not sign.is_visible_in_tree(), "Vinter cutaway hides %s" % sign.name)
	for i in 3:
		check(not faces[i].is_visible_in_tree() and is_zero_approx(washes[i].light_energy),
			"Vinter cutaway hides neon %d and extinguishes wash" % (i + 1))

	world.call(&"paint_room_decorations", 0, "")
	world.call(&"paint_room_decorations", 2, "Glacier")
	for i in 3:
		check(not faces[i].is_visible_in_tree() and not washes[i].is_visible_in_tree(),
			"Mid-cutaway neon paint stays hidden on neon %d" % (i + 1))

	cutaway.call(&"restore", camera)
	check(roof.visible and snow_roof.visible and trusses.visible and lanterns.visible and flame1.visible,
		"Restoring Vinter cutaway restores roof, snow, trusses, lanterns, and hearth flames")
	check(is_zero_approx(roof.transparency) and is_zero_approx(lanterns.transparency),
		"Restoring Vinter cutaway restores exact transparency")
	for sign in signs:
		check(sign.is_visible_in_tree() and is_zero_approx(sign.transparency), "Restoring cutaway shows %s" % sign.name)
	var expected_after: Array[String] = ["", "Vinter", "Glacier"]
	for i in 3:
		var title: String = expected_after[i]
		var occupied := not title.is_empty()
		check(faces[i].is_visible_in_tree() == occupied and is_zero_approx(faces[i].transparency),
			"Restored neon %d face visibility & opacity" % (i + 1))
		check(washes[i].is_visible_in_tree() == occupied and is_equal_approx(washes[i].light_energy, energies[i]),
			"Restored neon %d wash visibility & energy" % (i + 1))

	world.free()
	session.free()


func test_vinter_atmosphere_lake_reflections_audio_and_transitions() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var session := tree.root.get_node("Session") as SessionState
	var prior_reduced := session.reduced_motion
	var prior_preset := session.graphics.preset
	var prior_overrides := session.graphics.overrides.duplicate()
	var prior_scale := session.graphics.render_scale
	session.reduced_motion = true

	var loader := WorldLoader.new()
	tree.root.add_child(loader)
	loader.switch_to(&"vinter")

	var world := loader.world
	var atmo := world.get_node("Atmosphere") as Atmosphere
	check(atmo != null, "WorldLoader mounts Vinter Atmosphere")

	# Lake reflections follow live SSR toggle.
	var lake := world.get_node("Alpine/FrozenLake") as MeshInstance3D
	var lake_mat := lake.get_active_material(0) as ShaderMaterial
	var view := SubViewport.new()
	tree.root.add_child(view)
	session.graphics.select("ultra")
	for enabled: bool in [false, true]:
		session.graphics.overrides["ssr"] = enabled
		session.graphics.apply(view, null)
		check(is_same(lake_mat.get_shader_parameter(&"reflections"), enabled),
			"Frozen lake follows live Reflections setting when %s" % enabled)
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

	# Mount Desktop + AudioDirector and verify all 6 Vinter stems.
	var settings := CanvasLayer.new()
	settings.visible = false
	world.add_child(settings)
	var desktop := Desktop.new()
	world.add_child(desktop)
	desktop.setup(world, loader.user, settings, loader.binder)
	var audio := desktop.audio as AudioDirector
	check(audio != null, "Desktop mounts AudioDirector on Vinter")
	check(audio.zone_send_at(Vector3(0.0, 1.65, 3.5)) > 0.0, "Lobby sound zone active")

	var hearth_s := audio.get_node_or_null("vinter_hearth") as AudioStreamPlayer3D
	var stove_s := audio.get_node_or_null("vinter_stove") as AudioStreamPlayer3D
	var night_s := audio.get_node_or_null("vinter_night") as AudioStreamPlayer3D
	var timber_s := audio.get_node_or_null("vinter_timber") as AudioStreamPlayer3D
	var chime_s := audio.get_node_or_null("vinter_chime") as AudioStreamPlayer3D
	check(hearth_s != null and hearth_s.position.distance_to(Vector3(-15.50, 0.72, 5.72)) < 0.05,
		"vinter_hearth anchored inside stacked stone fireplace")
	check(stove_s != null and stove_s.position.distance_to(Vector3(16.05, 0.56, -4.15)) < 0.05,
		"vinter_stove anchored inside east cast-iron wood stove")
	check(audio.find_child("vinter_wind_calm*", true, false) != null, "vinter_wind_calm bed mounted")
	check(audio.find_child("vinter_blizzard*", true, false) != null, "vinter_blizzard bed mounted")
	check(night_s != null and timber_s != null, "vinter_night and vinter_timber mounted")
	check(chime_s != null and chime_s.stream is AudioStreamOggVorbis and not (chime_s.stream as AudioStreamOggVorbis).loop,
		"vinter_chime loaded as non-looping OggVorbis without touching core AudioDirector")

	var roof := world.get_node("Cabin/PorchRoof") as MeshInstance3D
	var fire := world.get_node_or_null("Lighting/PorchFire") as OmniLight3D
	var crackle := audio.get_node_or_null("vinter_brazier") as AudioStreamPlayer3D
	check(fire and fire.position.distance_to(VinterFloor.FIRE) < 0.35 and not fire.shadow_enabled
		and fire.distance_fade_enabled and fire.omni_range < 5.0, "One short-range shadowless porch fire")
	check(crackle and crackle.stream == hearth_s.stream and crackle.position == VinterFloor.FIRE
		and crackle.pitch_scale != hearth_s.pitch_scale, "Decorrelated positional crackle in bowl")
	var flames := world.find_children("BrazierFlame*", "MeshInstance3D", true, false)
	check(not flames.is_empty(), "Visible fire")
	for flame: MeshInstance3D in flames:
		check(flame.global_position.distance_to(VinterFloor.FIRE) < 0.32, "Fire rises out of split logs")
	atmo.capture(22.0, &"clear", false)
	atmo.weather.reduce_flashes = true
	atmo._apply(false)
	var energy := fire.light_energy if fire else 0.0
	atmo._flicker_time += 0.3
	atmo._apply(false)
	check(fire and energy > 0 and is_equal_approx(energy, fire.light_energy), "No flicker with reduced flashes")
	for mat in atmo._fire_mats:
		check(is_same(mat.get_shader_parameter(&"still"), true), "No shader flicker with reduced flashes")
	var eye := desktop.walk.eye
	var original := eye.global_position
	for state: StringName in [&"clear", &"rain"]:
		atmo.capture(14.0, state, false)
		var wind := audio.get_node_or_null("porch_calm" if state == &"clear" else "porch_storm") as AudioStreamPlayer3D
		check(wind and wind.bus == &"Ambience", "Local unfiltered outdoor air")
		if not wind:
			continue
		var gains := PackedFloat32Array()
		for point: Vector3 in [Vector3(4, 1.65, -5.7), Vector3(1, 1.65, -6.3), Vector3(3, 1.23, -7.45), Vector3(1, 1.65, -4)]:
			eye.global_position = point
			audio._process(1.0)
			gains.append(wind.volume_linear)
		check(gains[0] < 0.001 and gains[0] < gains[1] and gains[1] < gains[2] and gains[3] < 0.001,
			"Wind rises only through the door then recedes: %s" % [gains])
	eye.global_position = original
	desktop.overview.open(loader.binder, eye)
	desktop.overview.advance(1.0)
	check(not roof.visible and fire and not fire.visible, "Overview reveals deck and dims fire")
	for point: Vector3 in [Vector3(0, 0, -10.25), Vector3(6, 0, -10.25), Vector3(-28, 0, 6), Vector3(16, 0, 6)]:
		check(desktop.overview.camera.is_position_in_frustum(point), "Overview frames cabin and porch at %s" % point)
	desktop.overview.close()
	check(roof.visible and fire and fire.visible and fire.distance_fade_enabled, "Restore shelter and light fade")

	# Exercise day / golden / night-aurora / snowfall / cutaway / low-detail / reduced-motion transitions.
	var curtain := world.get_node("SnowCurtain") as MeshInstance3D
	var gi := world.get_node("NightGI") as LightmapGI
	var moon := world.get_node("Lighting/Moon") as SpotLight3D
	var hearth_light := world.get_node("Lighting/HearthFire") as OmniLight3D
	var stove_light := world.get_node("Lighting/WoodStoveFire") as OmniLight3D
	var salon := world.get_node("Lighting/Salon") as SpotLight3D
	var alpine := world.get_node("Alpine") as Alpine

	atmo.capture(10.5, &"clear", false)
	check(not curtain.visible, "Snow curtain hidden on clear winter morning")
	check(gi.light_data == Atmosphere.DAY, "Daytime swaps to day.lmbake")
	check(hearth_light.visible and hearth_light.light_energy > 2.0, "Stone hearth glows warmly in winter daylight")
	check(stove_light.visible and stove_light.light_energy > 1.0, "Wood stove glows warmly in winter daylight")
	var salon_clear := salon.light_energy
	atmo.weather.set_state(&"overcast", 0.0)
	atmo._apply(false)
	check(salon.light_energy > salon_clear, "Daytime accent fill lifts under overcast winter sky")
	audio._process(0.05)

	atmo.capture(17.5, &"clear", false)
	check(atmo.clock.daylight > 0.0 and not curtain.visible, "Golden alpenglow transition succeeds")

	atmo.capture(22.5, &"clear", false)
	check(atmo.clock.night and gi.light_data != Atmosphere.DAY, "Nighttime swaps to night.lmbake")
	var moon_clear := moon.light_energy
	check(moon.visible and moon_clear > 1.0, "Arctic moonlight shines on clear night")
	atmo.weather.set_state(&"rain", 0.0)
	atmo._apply(false)
	check(moon.light_energy < moon_clear * 0.3, "Moon dims under blizzard clouds at night")
	atmo.weather.set_state(&"clear", 0.0)
	atmo._apply(false)
	check(is_equal_approx(moon.light_energy, moon_clear), "Moon recovers when night clears")
	atmo.cutaway(1.0)
	check(not moon.visible and not hearth_light.visible and not stove_light.visible,
		"Moon and hearth/stove fires extinguish in cutaway")
	atmo.cutaway(0.0)
	check(moon.visible and hearth_light.visible and stove_light.visible,
		"Moon and hearth/stove fires restore on leaving cutaway")
	audio._process(0.05)
	check(night_s.volume_linear > 0.0, "Arctic night stem fades in at night")

	# SnowCurtain visibility owned by Atmosphere across mid-cutaway snowstorm shifts.
	atmo.capture(14.0, &"clear", false)
	atmo.cutaway(1.0)
	atmo.weather.set_state(&"rain", 0.0)
	atmo._apply(false)
	check(not curtain.visible, "Snow curtain stays hidden mid-cutaway even when snowstorm starts")
	atmo.cutaway(0.0)
	check(curtain.visible, "Snow curtain appears cleanly when leaving cutaway into snowstorm")
	atmo.weather.set_state(&"clear", 0.0)
	atmo._apply(false)
	check(not curtain.visible, "Snow curtain hides when snowstorm clears")

	# Reduced motion freezes fire flicker and propagates to Alpine.
	atmo.capture(22.5, &"rain", true)
	check(alpine._reduced_motion, "Reduced motion propagates to Alpine snow/aurora")
	for flame: MeshInstance3D in flames:
		check(is_same((flame.material_override as ShaderMaterial).get_shader_parameter(&"still"), true), "Still brazier")
	var e1 := hearth_light.light_energy
	atmo._apply(true)
	check(is_equal_approx(hearth_light.light_energy, e1), "Reduced motion freezes hearth light flicker")

	session.graphics.select("low")
	session.graphics.applied.emit("low")
	check(alpine._low_detail, "Low preset propagates to Alpine")
	check(sun.directional_shadow_mode == DirectionalLight3D.SHADOW_ORTHOGONAL
		and not sun.directional_shadow_blend_splits
		and is_zero_approx(sun.light_angular_distance),
		"Low preset restores orthogonal non-blended sun shadows without PCSS")

	session.graphics.select("high")
	session.graphics.applied.emit("high")
	check(not alpine._low_detail, "High preset restores Alpine detail")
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
