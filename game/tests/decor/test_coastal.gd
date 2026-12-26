extends "res://tests/case.gd"

const CoastalScene := preload("res://decor/coastal/coastal.tscn")
const CoastalKit := preload("res://decor/coastal/coastal_kit.scn")
const CoastalScript := preload("res://decor/coastal/coastal.gd")
const CoastalStaticShader := preload("res://decor/coastal/coastal_static.gdshader")

const EXPECTED_MESHES := [
	"BougainvilleaCascade",
	"CoastalOliveShrub",
	"DryStoneWall",
	"IndoorOliveTree",
	"ItalianCypressSlim",
	"ItalianCypressTall",
	"KarstCliffOutcrop",
	"LimestoneBoulderA",
	"LimestoneSeaStack",
	"LuxuryYacht",
	"MaquisScrub",
	"Sailboat",
	"StonePineUmbrella",
	"TerraceWallRock",
]


func _mount_coastal() -> Node3D:
	var tree := Engine.get_main_loop() as SceneTree
	var inst := CoastalScene.instantiate() as Node3D
	tree.root.add_child(inst)
	return inst


func _unmount(node: Node) -> void:
	if node == null:
		return
	var parent := node.get_parent()
	if parent != null:
		parent.remove_child(node)
	node.free()


func test_kit_mesh_integrity() -> void:
	var kit := CoastalKit.instantiate() as Node3D
	check(kit != null, "coastal_kit.scn should instantiate cleanly")
	var found: Dictionary[String, MeshInstance3D] = {}
	for child: Node in kit.find_children("*", "MeshInstance3D", true, false):
		var mi := child as MeshInstance3D
		found[str(mi.name)] = mi
		check(mi.mesh != null, "%s has mesh" % mi.name)
		check(mi.mesh.get_surface_count() >= 1, "%s has at least 1 surface" % mi.name)
		check(mi.mesh.get_aabb().has_volume(), "%s has non-zero AABB volume" % mi.name)
		check(mi.layers == CoastalScript.COASTAL_LAYER, "%s assigned COASTAL_LAYER" % mi.name)
		for s: int in mi.mesh.get_surface_count():
			var mat := mi.mesh.surface_get_material(s)
			check(mat != null and not mat.resource_name.is_empty(), "%s surface %d has named material" % [mi.name, s])
	for expected: String in EXPECTED_MESHES:
		check(found.has(expected), "coastal_kit.scn contains %s" % expected)
	kit.free()


func test_determinism_vessels_octant_chunks_and_layers() -> void:
	var first := _mount_coastal()
	var second := _mount_coastal()
	var bounds_a: Array[Dictionary] = first.call(&"get_placed_aabbs")
	var bounds_b: Array[Dictionary] = second.call(&"get_placed_aabbs")
	check(bounds_a.size() > 140, "Coastal places rich Mediterranean cypresses, stone pines, olive scrub, outcrops, sea-stacks & boulders (found %d)" % bounds_a.size())
	check(bounds_a.size() == bounds_b.size(), "Deterministic placement count across runs")
	var count := mini(bounds_a.size(), bounds_b.size())
	var exact := true
	for i: int in count:
		var a_box: AABB = bounds_a[i]["aabb"]
		var b_box: AABB = bounds_b[i]["aabb"]
		if bounds_a[i]["kind"] != bounds_b[i]["kind"] or not a_box.is_equal_approx(b_box):
			exact = false
			break
	check(exact, "Deterministic transforms and AABBs across independent instantiations")

	# Verify required hero nodes (including LuxuryYacht, Sailboat, stone walls, bougainvillea & maquis!) exist and use COASTAL_LAYER (1 << 5).
	for node_name: String in [
		"CoastalTerrain",
		"OceanSurface",
		"DistantIslands",
		"LuxuryYacht",
		"Sailboat",
		"KarstCliffOutcrops",
		"LimestoneSeaStacks",
		"DryStoneWalls",
		"BougainvilleaCascades",
		"SubmergedSeabedBoulders",
		"ItalianCypressTallBatch",
		"ItalianCypressSlimBatch",
		"StonePineUmbrellaBatch",
		"MaquisScrubBatch",
		"CoastalOliveShrubBatch",
	]:
		var child := first.get_node_or_null(node_name) as VisualInstance3D
		check(child != null, "Coastal has child %s" % node_name)
		if child != null:
			check(child.layers == CoastalScript.COASTAL_LAYER, "%s uses COASTAL_LAYER" % node_name)

	var yacht := first.get_node_or_null("LuxuryYacht") as MeshInstance3D
	var sloop := first.get_node_or_null("Sailboat") as MeshInstance3D
	check(is_equal_approx(CoastalScript.OCEAN_LEVEL, -20.0), "OCEAN_LEVEL raised to -20.0m for arrival cove vista")
	check(yacht != null and is_equal_approx(yacht.position.y, CoastalScript.OCEAN_LEVEL),
		"LuxuryYacht floats at OCEAN_LEVEL (%.1f)" % CoastalScript.OCEAN_LEVEL)
	check(yacht != null and yacht.position.x >= -12.0 and yacht.position.x <= 24.0 and yacht.position.z >= -265.0 and yacht.position.z <= -100.0,
		"LuxuryYacht anchored in arrival cove sightline (pos=%s)" % str(yacht.position))
	check(sloop != null and is_equal_approx(sloop.position.y, CoastalScript.OCEAN_LEVEL),
		"Sailboat floats at OCEAN_LEVEL (%.1f)" % CoastalScript.OCEAN_LEVEL)
	check(sloop != null and sloop.position.x >= 10.0 and sloop.position.x <= 48.0 and sloop.position.z >= -295.0 and sloop.position.z <= -118.0,
		"Sailboat anchored in cove right flank (pos=%s)" % str(sloop.position))

	var tree_chunks := 0
	for child: Node in first.get_children():
		if child is VisualInstance3D:
			var vi := child as VisualInstance3D
			check(vi.layers == CoastalScript.COASTAL_LAYER, "Every Coastal visual child %s uses COASTAL_LAYER" % vi.name)
		if child is MultiMeshInstance3D and str(child.name).begins_with("ItalianCypressTallBatch"):
			tree_chunks += 1
	check(tree_chunks >= 3, "Coastal cypresses split into spatial octant chunks for frustum culling (chunks=%d)" % tree_chunks)

	_unmount(first)
	_unmount(second)


func test_clearance_box_and_open_north_vista_corridor() -> void:
	var coastal := _mount_coastal()
	var violations: Array[Dictionary] = coastal.call(&"get_clearance_violations")
	check(violations.is_empty(), "Zero cliffs/rocks/trees/scrub encroach on villa clearance box (found %d)" % violations.size())

	var vista_hits: Array[Dictionary] = coastal.call(&"get_vista_violations")
	check(vista_hits.is_empty(), "Central north sea vista corridor X in [-16..+16], Z in [-160..-10.2] is 100%% unobstructed (hits=%d)" % vista_hits.size())

	# Dense terrain height sweep across villa clearance footprint [-30.5..18.2] x [-10.2..7.0] must sit strictly below Y = -5.5m.
	var max_terrain_y := -1e9
	for ix: int in 50:
		var x := lerpf(-30.5, 18.2, float(ix) / 49.0)
		for iz: int in 19:
			var z := lerpf(-10.2, 7.0, float(iz) / 18.0)
			var y: float = coastal.call(&"terrain_height", x, z)
			if y > max_terrain_y:
				max_terrain_y = y
	check(max_terrain_y < -5.5, "Terrain inside villa clearance box sits strictly below Y=-5.5m (max=%.3f)" % max_terrain_y)

	# Verify cove seabed sits below OCEAN_LEVEL (-20.0m) in the central vista & headlands soar high above sea level!
	var cove_center_y: float = coastal.call(&"terrain_height", 0.0, -95.0)
	var west_cliff_y: float = coastal.call(&"terrain_height", -58.0, -82.0)
	var east_cliff_y: float = coastal.call(&"terrain_height", 78.0, -52.0)
	check(cove_center_y < CoastalScript.OCEAN_LEVEL - 1.5, "Turquoise cove seabed sits cleanly below OCEAN_LEVEL (cove_y=%.2f)" % cove_center_y)
	check(west_cliff_y > 8.0, "West karst headland towers dramatically 28m+ above sea level (west_y=%.2f)" % west_cliff_y)
	check(east_cliff_y > 0.0, "East coastal headland rises 20m+ above sea level (east_y=%.2f)" % east_cliff_y)

	# Verify every MultiMesh instance is accounted for in CPU-tracked AABBs and clears both boxes.
	var clearance := CoastalScript.CLEARANCE_BOX
	var vista := CoastalScript.VISTA_CORRIDOR
	var bounds: Array[Dictionary] = coastal.call(&"get_placed_aabbs")
	var solid_instances := 0
	for child: Node in coastal.get_children():
		if child is MultiMeshInstance3D:
			var mmi := child as MultiMeshInstance3D
			if mmi.multimesh != null:
				solid_instances += mmi.multimesh.instance_count
	check(bounds.size() == solid_instances, "Every MultiMesh instance (%d) has a CPU-tracked AABB (%d)" % [solid_instances, bounds.size()])

	var direct_clearance_hits := 0
	var direct_vista_hits := 0
	for entry: Dictionary in bounds:
		var wb: AABB = entry["aabb"]
		if wb.intersects(clearance):
			direct_clearance_hits += 1
		if wb.intersects(vista):
			direct_vista_hits += 1
	check(direct_clearance_hits == 0, "Zero CPU-tracked AABBs intersect villa clearance box (hits=%d)" % direct_clearance_hits)
	check(direct_vista_hits == 0, "Zero CPU-tracked AABBs intersect north vista corridor (hits=%d)" % direct_vista_hits)
	_unmount(coastal)


func test_api_ssr_night_cabin_lights_motion_and_static_shader() -> void:
	var coastal := _mount_coastal()
	check(CoastalScript.COASTAL_LAYER == (1 << 5), "COASTAL_LAYER matches render layer 6 (1 << 5)")

	var sea_mat: ShaderMaterial = coastal.get(&"_sea_mat")
	var glass_mat: ShaderMaterial = coastal.get(&"_yacht_glass_mat")
	var yacht := coastal.get_node_or_null("LuxuryYacht") as MeshInstance3D
	var yacht_light := yacht.get_node_or_null("YachtNightGlow") as OmniLight3D
	var yacht_uw_light := yacht.get_node_or_null("YachtUnderwaterGlow") as SpotLight3D

	# Live SSR toggle
	coastal.call(&"set_reflections", false)
	var refl_off: bool = sea_mat.get_shader_parameter(&"reflections")
	check(not refl_off, "set_reflections(false) disables ocean SSR live")
	coastal.call(&"set_reflections", true)
	var refl_on: bool = sea_mat.get_shader_parameter(&"reflections")
	check(refl_on, "set_reflections(true) enables ocean SSR live")

	# Daytime vs Night cabin & cyan underwater lights via set_atmosphere()
	coastal.call(
		&"set_atmosphere",
		1.0,
		Vector3(0.35, 0.62, -0.70).normalized(),
		Color(1.0, 0.96, 0.88),
		Color(0.76, 0.85, 0.94),
		Color(0.40, 0.68, 0.92),
	)
	var day_glow: float = glass_mat.get_shader_parameter(&"cabin_glow")
	check(day_glow < 0.05, "Yacht cabin lights stay off in bright daylight (day_glow=%.3f)" % day_glow)
	check(yacht_light != null and not yacht_light.visible, "YachtNightGlow hidden in bright daylight")
	check(yacht_uw_light != null and not yacht_uw_light.visible, "YachtUnderwaterGlow hidden in bright daylight")

	coastal.call(
		&"set_atmosphere",
		0.04,
		Vector3(0.22, 0.32, -0.92).normalized(),
		Color(0.55, 0.72, 0.94),
		Color(0.045, 0.085, 0.165),
		Color(0.020, 0.050, 0.115),
	)
	var night_glow: float = glass_mat.get_shader_parameter(&"cabin_glow")
	var sea_night_glow: float = sea_mat.get_shader_parameter(&"cabin_glow")
	check(night_glow > 0.90, "Yacht & sailboat cabin windows automatically glow warm at night (night_glow=%.3f)" % night_glow)
	check(sea_night_glow > 0.90, "Ocean shader receives cabin_glow for cyan underwater hull LED pool (%.3f)" % sea_night_glow)
	check(yacht_light != null and yacht_light.visible and yacht_light.light_energy > 8.0, "YachtNightGlow illuminates hull deck softly at night")
	check(yacht_uw_light != null and yacht_uw_light.visible and yacht_uw_light.light_energy > 5.0, "YachtUnderwaterGlow casts cyan hull glow at night")

	# Reduced motion freezes wave & vessel bobbing and resets vessel to calm level!
	coastal.call(&"set_reduced_motion", false)
	coastal.call(&"_process", 1.25)
	var bobbed_y := yacht.position.y
	check(not is_equal_approx(bobbed_y, CoastalScript.OCEAN_LEVEL), "LuxuryYacht gently bobs on cove swells when motion enabled")
	coastal.call(&"set_reduced_motion", true)
	check(is_equal_approx(yacht.position.y, CoastalScript.OCEAN_LEVEL), "set_reduced_motion(true) calms vessel back to OCEAN_LEVEL")
	var still_on: bool = sea_mat.get_shader_parameter(&"still")
	check(still_on, "set_reduced_motion(true) freezes sea shader motion")
	coastal.call(&"_process", 1.25)
	check(is_equal_approx(yacht.position.y, CoastalScript.OCEAN_LEVEL), "Vessel stays completely still while reduced_motion is active")
	coastal.call(&"set_reduced_motion", false)

	# Low detail toggle hides secondary scrub & boulders and yacht night fill light
	coastal.call(&"set_low_detail", true)
	var olive_batch := coastal.get_node_or_null("CoastalOliveShrubBatch") as Node3D
	check(olive_batch != null and not olive_batch.visible, "set_low_detail(true) hides secondary coastal olive scrub")
	check(yacht_light != null and not yacht_light.visible, "set_low_detail(true) disables yacht night fill light")
	coastal.call(&"set_low_detail", false)
	check(olive_batch != null and olive_batch.visible, "set_low_detail(false) restores coastal olive scrub")

	# set_hour & set_rain smoke tests
	coastal.call(&"set_hour", 19.2)
	coastal.call(&"set_rain", 0.75)
	coastal.call(&"set_rain", 0.0)

	# PBR texture binding for cliff_limestone, bark & pine_bark
	var img := Image.create_empty(4, 4, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.84, 0.80, 0.72, 0.78))
	var dummy_tex := ImageTexture.create_from_image(img)
	coastal.call(&"bind_pbr_textures", "cliff_limestone", dummy_tex, dummy_tex, dummy_tex, 0.25)
	coastal.call(&"bind_pbr_textures", "bark", dummy_tex, dummy_tex, dummy_tex, 1.0)
	coastal.call(&"bind_pbr_textures", "pine_bark", dummy_tex, dummy_tex, dummy_tex, 1.0)

	var cliff_mat: ShaderMaterial = coastal.get(&"_cliff_mat")
	var terrain_mat: ShaderMaterial = coastal.get(&"_terrain_mat")
	var bark_mat: StandardMaterial3D = coastal.get(&"_bark_mat")
	var cliff_tex_on: bool = cliff_mat.get_shader_parameter(&"use_rock_textures")
	var terrain_tex_on: bool = terrain_mat.get_shader_parameter(&"use_rock_textures")
	check(cliff_tex_on, "bind_pbr_textures('cliff_limestone') activates rock textures on cliffs")
	check(terrain_tex_on, "bind_pbr_textures('cliff_limestone') activates rock textures on terrain")
	check(bark_mat.albedo_color.is_equal_approx(Color.WHITE), "Textured bark modulates from Color.WHITE when rain=0")
	check(bark_mat.roughness_texture == dummy_tex and bark_mat.roughness_texture_channel == BaseMaterial3D.TEXTURE_CHANNEL_ALPHA,
		"Textured bark reads roughness from albedo alpha channel")

	# Non-TIME coastal_static.gdshader contract for sheltered villa potted olive trees!
	var indoor_mat: Material = coastal.call(&"static_material_for_key", "indoor_olive_foliage")
	var indoor_shader_mat := indoor_mat as ShaderMaterial
	check(indoor_shader_mat != null and indoor_shader_mat.shader == CoastalStaticShader,
		"static_material_for_key('indoor_olive_foliage') returns coastal_static.gdshader")
	var static_has_time := false
	for line: String in CoastalStaticShader.code.split("\n"):
		var code_part := line.split("//")[0]
		if code_part.contains("TIME"):
			static_has_time = true
			break
	check(not static_has_time, "coastal_static.gdshader contains zero TIME references to protect interior shadow caches")

	_unmount(coastal)
	check(not is_instance_valid(coastal), "Clean teardown frees Coastal instance")


func test_cove_has_a_deeper_channel_between_rocky_shallows() -> void:
	var coast := CoastalScript.new()
	for z: int in range(-75, -161, -5):
		var channel_depth := CoastalScript.OCEAN_LEVEL - coast.terrain_height(0.0, z)
		var shelf_depth := CoastalScript.OCEAN_LEVEL - coast.terrain_height(-24.0, z)
		check(channel_depth > 5.0 and channel_depth > shelf_depth + 2.0,
			"Open water is deeper than the west shelf at z=%d, got %.1f and %.1f m" % [z, channel_depth, shelf_depth])
	coast.free()
