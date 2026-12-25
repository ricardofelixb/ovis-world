extends "res://tests/case.gd"

const AlpineScene := preload("res://decor/alpine/alpine.tscn")
const AlpineKit := preload("res://decor/alpine/alpine_kit.scn")
const AlpineScript := preload("res://decor/alpine/alpine.gd")
const PineStaticShader := preload("res://decor/alpine/pine_static.gdshader")

const EXPECTED_MESHES := [
	"AlpineCliffOutcrop",
	"FrostBirch",
	"GraniteBoulderA",
	"GraniteBoulderB",
	"IndoorSpruce",
	"SnowPineTwisted",
	"SnowSpruceMid",
	"SnowSpruceTall",
	"WinterJuniper",
]


func _mount_alpine() -> Node3D:
	var tree := Engine.get_main_loop() as SceneTree
	var inst := AlpineScene.instantiate() as Node3D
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
	var kit := AlpineKit.instantiate() as Node3D
	check(kit != null, "alpine_kit.scn should instantiate cleanly")
	var found: Dictionary[String, MeshInstance3D] = {}
	for child: Node in kit.find_children("*", "MeshInstance3D", true, false):
		var mi := child as MeshInstance3D
		found[str(mi.name)] = mi
		check(mi.mesh != null, "%s has mesh" % mi.name)
		check(mi.mesh.get_surface_count() >= 1, "%s has at least 1 surface" % mi.name)
		check(mi.mesh.get_aabb().has_volume(), "%s has non-zero AABB volume" % mi.name)
		check(mi.layers == AlpineScript.ALPINE_LAYER, "%s assigned ALPINE_LAYER" % mi.name)
		for s: int in mi.mesh.get_surface_count():
			var mat := mi.mesh.surface_get_material(s)
			check(mat != null and not mat.resource_name.is_empty(), "%s surface %d has named material" % [mi.name, s])
	for expected: String in EXPECTED_MESHES:
		check(found.has(expected), "alpine_kit.scn contains %s" % expected)
	kit.free()


func test_determinism_octant_chunks_and_layers() -> void:
	var first := _mount_alpine()
	var second := _mount_alpine()
	var bounds_a: Array[Dictionary] = first.call(&"get_placed_aabbs")
	var bounds_b: Array[Dictionary] = second.call(&"get_placed_aabbs")
	check(bounds_a.size() > 350, "Alpine places rich 360-degree spruce forest, pines, boulders, outcrops, junipers, and birches (found %d)" % bounds_a.size())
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

	# Verify required hero nodes exist and every VisualInstance3D uses ALPINE_LAYER (1 << 5).
	for node_name: String in [
		"ValleyTerrain",
		"FrozenLake",
		"MountainMassif",
		"AuroraPrimary",
		"AuroraSecondary",
		"SnowfallNear",
		"SnowfallFar",
		"SnowSpruceTallBatch",
		"SnowSpruceMidBatch",
		"SnowPineTwistedBatch",
		"AlpineCliffOutcrops",
		"GraniteBouldersA",
		"FrostBirchBatch",
		"WinterJuniperBatch",
	]:
		var child := first.get_node_or_null(node_name) as VisualInstance3D
		check(child != null, "Alpine has child %s" % node_name)
		if child != null:
			check(child.layers == AlpineScript.ALPINE_LAYER, "%s uses ALPINE_LAYER" % node_name)

	var spruce_chunks := 0
	for child: Node in first.get_children():
		if child is VisualInstance3D:
			var vi := child as VisualInstance3D
			check(vi.layers == AlpineScript.ALPINE_LAYER, "Every Alpine visual child %s uses ALPINE_LAYER" % vi.name)
		if child is MultiMeshInstance3D and str(child.name).begins_with("SnowSpruceTallBatch"):
			spruce_chunks += 1
	check(spruce_chunks >= 4, "Wide spruce forest splits into spatial octant chunks for frustum culling (chunks=%d)" % spruce_chunks)

	_unmount(first)
	_unmount(second)


func test_clearance_box_and_north_vista_corridor() -> void:
	var alpine := _mount_alpine()
	var violations: Array[Dictionary] = alpine.call(&"get_clearance_violations")
	check(violations.is_empty(), "Zero cliffs/rocks/trees/shrubs encroach on cabin clearance box (found %d)" % violations.size())

	var vista_hits: Array[Dictionary] = alpine.call(&"get_vista_violations")
	check(vista_hits.is_empty(), "Central north lake & peak vista corridor X in [-13..13], Z in [-185..-9] is 100%% unobstructed (hits=%d)" % vista_hits.size())

	# Dense terrain height sweep across cabin clearance footprint [-31..19] x [-9..9] must sit strictly below Y = -1.0m.
	var max_terrain_y := -1e9
	for ix: int in 51:
		var x := lerpf(-31.0, 19.0, float(ix) / 50.0)
		for iz: int in 19:
			var z := lerpf(-9.0, 9.0, float(iz) / 18.0)
			var y: float = alpine.call(&"terrain_height", x, z)
			if y > max_terrain_y:
				max_terrain_y = y
	check(max_terrain_y < -1.0, "Terrain inside cabin clearance box sits strictly below Y=-1.0m (max=%.3f)" % max_terrain_y)

	# Verify expanded frozen glacial lake basin sits below LAKE_LEVEL (-2.2m) across the central north vista.
	var lake_center_y: float = alpine.call(&"terrain_height", 0.0, -65.0)
	var lake_far_y: float = alpine.call(&"terrain_height", 0.0, -145.0)
	check(lake_center_y < AlpineScript.LAKE_LEVEL - 1.5, "Glacial lake basin carves cleanly below LAKE_LEVEL (center_y=%.3f)" % lake_center_y)
	check(lake_far_y < AlpineScript.LAKE_LEVEL - 1.2, "Expanded frozen lake basin extends smoothly to Z=-145m (far_y=%.3f)" % lake_far_y)

	# Verify every non-snowfall MultiMesh instance is accounted for in CPU-tracked AABBs and clears both boxes.
	var clearance := AlpineScript.CLEARANCE_BOX
	var vista := AlpineScript.VISTA_CORRIDOR
	var bounds: Array[Dictionary] = alpine.call(&"get_placed_aabbs")
	var solid_instances := 0
	for child: Node in alpine.get_children():
		if child is MultiMeshInstance3D and not str(child.name).begins_with("Snowfall"):
			var mmi := child as MultiMeshInstance3D
			if mmi.multimesh != null:
				solid_instances += mmi.multimesh.instance_count
	check(bounds.size() == solid_instances, "Every solid MultiMesh instance (%d) has a CPU-tracked AABB (%d)" % [solid_instances, bounds.size()])

	var direct_clearance_hits := 0
	var direct_vista_hits := 0
	for entry: Dictionary in bounds:
		var wb: AABB = entry["aabb"]
		if wb.intersects(clearance):
			direct_clearance_hits += 1
		if wb.intersects(vista):
			direct_vista_hits += 1
	check(direct_clearance_hits == 0, "Zero CPU-tracked AABBs intersect cabin clearance box (hits=%d)" % direct_clearance_hits)
	check(direct_vista_hits == 0, "Zero CPU-tracked AABBs intersect central north vista corridor (hits=%d)" % direct_vista_hits)
	_unmount(alpine)


func test_api_pbr_binding_and_static_indoor_shader() -> void:
	var alpine := _mount_alpine()
	check(AlpineScript.ALPINE_LAYER == (1 << 5), "ALPINE_LAYER matches render layer 6 (1 << 5)")

	alpine.call(&"set_hour", 7.2)
	alpine.call(&"set_hour", 13.0)
	alpine.call(&"set_hour", 23.0)
	alpine.call(&"set_snow", 0.0)
	alpine.call(&"set_snow", 0.90)
	alpine.call(
		&"set_atmosphere",
		0.10,
		Vector3(-0.2, 0.18, -0.96).normalized(),
		Color(0.55, 0.70, 0.92),
		Color(0.06, 0.10, 0.17),
		Color(0.04, 0.08, 0.16),
	)
	alpine.call(&"set_reflections", false)
	alpine.call(&"set_reflections", true)
	alpine.call(&"set_reduced_motion", true)
	alpine.call(&"set_reduced_motion", false)

	alpine.call(&"set_low_detail", true)
	var far_snow := alpine.get_node_or_null("SnowfallFar") as Node3D
	var sec_aurora := alpine.get_node_or_null("AuroraSecondary") as Node3D
	check(far_snow != null and not far_snow.visible, "set_low_detail(true) hides secondary snowfall curtain")
	check(sec_aurora != null and not sec_aurora.visible, "set_low_detail(true) hides secondary aurora curtain")
	alpine.call(&"set_low_detail", false)
	check(far_snow != null and far_snow.visible, "set_low_detail(false) restores secondary snowfall curtain")
	check(sec_aurora != null and sec_aurora.visible, "set_low_detail(false) restores secondary aurora curtain")

	# Verify PBR texture binding wires snow, alpine_stone, bark, and birch_bark cleanly.
	var img := Image.create_empty(4, 4, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.85, 0.88, 0.92, 0.62))
	var dummy_tex := ImageTexture.create_from_image(img)
	alpine.call(&"bind_pbr_textures", "fresh_snow", dummy_tex, dummy_tex, dummy_tex, 0.5)
	alpine.call(&"bind_pbr_textures", "alpine_stone", dummy_tex, dummy_tex, dummy_tex, 0.35)
	alpine.call(&"bind_pbr_textures", "bark", dummy_tex, dummy_tex, dummy_tex, 1.0)
	alpine.call(&"bind_pbr_textures", "birch_bark", dummy_tex, dummy_tex, dummy_tex, 1.0)
	alpine.call(&"set_snow", 0.0)

	var terrain_mat: ShaderMaterial = alpine.get(&"_terrain_mat")
	var rock_mat: ShaderMaterial = alpine.get(&"_rock_mat")
	var bark_mat: StandardMaterial3D = alpine.get(&"_bark_mat")
	var snow_on: bool = terrain_mat.get_shader_parameter(&"use_snow_textures")
	var terrain_rock_on: bool = terrain_mat.get_shader_parameter(&"use_rock_textures")
	var boulder_rock_on: bool = rock_mat.get_shader_parameter(&"use_rock_textures")
	check(snow_on, "bind_pbr_textures('fresh_snow') activates snow textures on terrain")
	check(terrain_rock_on, "bind_pbr_textures('alpine_stone') activates rock textures on mountain/terrain")
	check(boulder_rock_on, "bind_pbr_textures('alpine_stone') activates rock textures on boulders/cliffs")
	check(bark_mat.albedo_color.is_equal_approx(Color.WHITE), "Textured bark modulates from Color.WHITE when snow=0")
	check(bark_mat.roughness_texture == dummy_tex and bark_mat.roughness_texture_channel == BaseMaterial3D.TEXTURE_CHANNEL_ALPHA,
		"Textured bark reads roughness from albedo alpha channel")
	check(bark_mat.ao_enabled and bark_mat.ao_texture == dummy_tex and bark_mat.ao_texture_channel == BaseMaterial3D.TEXTURE_CHANNEL_RED,
		"Textured bark binds AO red channel")

	# Verify static_material_for_key returns non-TIME pine_static.gdshader for sheltered indoor planters!
	var indoor_mat: Material = alpine.call(&"static_material_for_key", "indoor_needles")
	var indoor_shader_mat := indoor_mat as ShaderMaterial
	check(indoor_shader_mat != null and indoor_shader_mat.shader == PineStaticShader,
		"static_material_for_key('indoor_needles') returns pine_static.gdshader")
	var static_has_time := false
	for line: String in PineStaticShader.code.split("\n"):
		var code_part := line.split("//")[0]
		if code_part.contains("TIME"):
			static_has_time = true
			break
	check(not static_has_time, "pine_static.gdshader contains zero TIME references to protect interior shadow caches")

	_unmount(alpine)
	check(not is_instance_valid(alpine), "Clean teardown frees Alpine instance")
