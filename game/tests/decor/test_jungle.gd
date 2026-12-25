extends "res://tests/case.gd"

const JungleScene := preload("res://decor/jungle/jungle.tscn")
const JungleKit := preload("res://decor/jungle/jungle_kit.scn")
const JungleScript := preload("res://decor/jungle/jungle.gd")

const EXPECTED_MESHES := [
	"BambooClump",
	"BananaPalm",
	"BoulderA",
	"BoulderB",
	"CliffButtress",
	"CliffMain",
	"HangingVine",
	"JunglePalm",
	"RainforestTree",
	"RiverStone",
	"TreeFern",
	"WaterfallLedgeA",
	"WaterfallLedgeB",
]


func _mount_jungle() -> Node3D:
	var tree := Engine.get_main_loop() as SceneTree
	var inst := JungleScene.instantiate() as Node3D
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
	var kit := JungleKit.instantiate() as Node3D
	check(kit != null, "jungle_kit.scn should instantiate cleanly")
	var found: Dictionary[String, MeshInstance3D] = {}
	for child: Node in kit.find_children("*", "MeshInstance3D", true, false):
		var mi := child as MeshInstance3D
		found[str(mi.name)] = mi
		check(mi.mesh != null, "%s has mesh" % mi.name)
		check(mi.mesh.get_surface_count() >= 1, "%s has at least 1 surface" % mi.name)
		check(mi.mesh.get_aabb().has_volume(), "%s has non-zero AABB volume" % mi.name)
		check(mi.layers == JungleScript.JUNGLE_LAYER, "%s assigned JUNGLE_LAYER" % mi.name)
		for s: int in mi.mesh.get_surface_count():
			var mat := mi.mesh.surface_get_material(s)
			check(mat != null and not mat.resource_name.is_empty(), "%s surface %d has named material" % [mi.name, s])
	for expected: String in EXPECTED_MESHES:
		check(found.has(expected), "jungle_kit.scn contains %s" % expected)
	kit.free()


func test_determinism_and_batches() -> void:
	var first := _mount_jungle()
	var second := _mount_jungle()
	var bounds_a: Array[Dictionary] = first.call(&"get_placed_aabbs")
	var bounds_b: Array[Dictionary] = second.call(&"get_placed_aabbs")
	check(bounds_a.size() > 150, "Jungle places rich multi-layered rocks, flora, mist, and fireflies")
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

	# Verify required scene layers and key visual batches exist.
	for node_name: String in ["ValleyTerrain", "RiverWater", "MountainRidges", "CliffMainBatch",
			"WaterfallMainCore", "WaterfallSideStream", "RainforestTrees", "JunglePalms",
			"BananaPalms", "TreeFerns", "BambooClumps", "HangingVines", "WaterfallMist", "RiverFireflies"]:
		var child := first.get_node_or_null(node_name) as VisualInstance3D
		check(child != null, "Jungle has child %s" % node_name)
		if child != null:
			check(child.layers == JungleScript.JUNGLE_LAYER, "%s uses JUNGLE_LAYER" % node_name)

	_unmount(first)
	_unmount(second)


func test_pavilion_clearance_box_zero_encroachment() -> void:
	var jungle := _mount_jungle()
	var violations: Array[Dictionary] = jungle.call(&"get_clearance_violations")
	check(violations.is_empty(), "Zero cliffs/rocks/trunks/crowns/fronds/ferns/vines/mist/fireflies encroach on pavilion clearance box (found %d)" % violations.size())

	# Dense terrain height sweep across X in [-30.0, 18.0], Z in [-8.5, 8.5] must sit strictly below Y = -1.0m.
	var max_terrain_y := -1e9
	for ix: int in 49:
		var x := lerpf(-30.0, 18.0, float(ix) / 48.0)
		for iz: int in 19:
			var z := lerpf(-8.5, 8.5, float(iz) / 18.0)
			var y: float = jungle.call(&"terrain_height", x, z)
			if y > max_terrain_y:
				max_terrain_y = y
	check(max_terrain_y < -1.0, "Terrain inside clearance box sits strictly below Y=-1.0m (max=%.3f)" % max_terrain_y)

	# Confirm CPU-side placed AABB list accounts for every MultiMesh instance + waterfall ribbon,
	# and verify every single recorded AABB clears CLEARANCE_BOX independently.
	# (In --headless Dummy RenderingServer, MultiMesh.get_instance_transform() returns identity,
	# so CPU-side transformed AABBs are the authoritative headless check.)
	var clearance := JungleScript.CLEARANCE_BOX
	var bounds: Array[Dictionary] = jungle.call(&"get_placed_aabbs")
	var total_mm_instances := 0
	var waterfall_meshes := 0
	for child: Node in jungle.get_children():
		if child is MultiMeshInstance3D:
			var mmi := child as MultiMeshInstance3D
			if mmi.multimesh != null:
				total_mm_instances += mmi.multimesh.instance_count
		elif child is MeshInstance3D and str(child.name).begins_with("Waterfall"):
			waterfall_meshes += 1
	check(bounds.size() == total_mm_instances + waterfall_meshes,
		"Every MultiMesh instance (%d) + waterfall mesh (%d) has a CPU-tracked AABB (%d)" % [total_mm_instances, waterfall_meshes, bounds.size()])

	var direct_hits := 0
	for entry: Dictionary in bounds:
		var wb: AABB = entry["aabb"]
		if wb.intersects(clearance):
			direct_hits += 1
	check(direct_hits == 0, "Zero CPU-tracked transformed AABBs intersect pavilion clearance box (hits=%d)" % direct_hits)
	_unmount(jungle)


func test_district_parity_api_and_teardown() -> void:
	var jungle := _mount_jungle()
	check(JungleScript.JUNGLE_LAYER == (1 << 5), "JUNGLE_LAYER matches District.DISTRICT_LAYER (1 << 5)")
	jungle.call(&"set_hour", 6.5)
	jungle.call(&"set_hour", 14.0)
	jungle.call(&"set_hour", 23.2)
	jungle.call(&"set_rain", 0.0)
	jungle.call(&"set_rain", 0.85)
	jungle.call(&"set_sky", Vector3(0.4, 0.7, -0.5).normalized(), 0.4, true)
	jungle.call(&"set_sky", Vector3(-0.3, 0.2, 0.9).normalized(), 0.1, false)
	jungle.call(&"set_reduced_motion", true)
	jungle.call(&"set_reduced_motion", false)
	jungle.call(&"set_low_detail", true)
	var fireflies := jungle.get_node_or_null("RiverFireflies") as Node3D
	check(fireflies != null and not fireflies.visible, "set_low_detail(true) hides low-detail accent nodes")
	jungle.call(&"set_low_detail", false)
	check(fireflies != null and fireflies.visible, "set_low_detail(false) restores accent nodes")
	_unmount(jungle)
	check(not is_instance_valid(jungle), "Clean teardown frees Jungle instance")
