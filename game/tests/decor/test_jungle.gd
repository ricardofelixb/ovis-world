extends "res://tests/case.gd"

const JUNGLE_SCENE := preload("res://decor/jungle/jungle.tscn")
const Jungle = preload("res://decor/jungle/jungle.gd")


func _mount() -> Jungle:
	var inst := JUNGLE_SCENE.instantiate() as Jungle
	(Engine.get_main_loop() as SceneTree).root.add_child(inst)
	return inst


func test_deterministic_seeded_build() -> void:
	var first := _mount()
	var second := _mount()

	var trees_a := first.tree_positions()
	var trees_b := second.tree_positions()
	check(trees_a.size() > 100, "Jungle populates tropical trees and palms")
	check(trees_a == trees_b, "Two builds produce identical tree positions")

	var rocks_a := first.rock_positions()
	var rocks_b := second.rock_positions()
	check(rocks_a.size() > 50, "Jungle populates cliffs, boulders, and stepping stones")
	check(rocks_a == rocks_b, "Two builds produce identical rock positions")

	var flies_a := first.firefly_positions()
	var flies_b := second.firefly_positions()
	check(flies_a.size() > 50, "Jungle populates night fireflies")
	check(flies_a == flies_b, "Two builds produce identical firefly positions")

	var bounds_a := first.obstacle_bounds()
	var bounds_b := second.obstacle_bounds()
	check(bounds_a.size() == bounds_b.size(), "Two builds produce identical obstacle bound counts")
	var bounds_match := true
	for i: int in mini(bounds_a.size(), bounds_b.size()):
		if not bounds_a[i].is_equal_approx(bounds_b[i]):
			bounds_match = false
			break
	check(bounds_match, "Two builds produce identical obstacle bounds")

	var counts := first.batch_counts()
	check(counts == second.batch_counts(), "Two builds produce identical batch counts")
	for key: String in ["trees", "palms", "ferns", "undergrowth", "rocks", "cliffs", "stepping_stones", "mist", "fireflies"]:
		var count: int = counts.get(key, 0)
		check(count > 0, "Batch %s is populated" % key)

	var geo_count := 0
	for child: Node in first.get_children():
		if child is GeometryInstance3D:
			var geo := child as GeometryInstance3D
			geo_count += 1
			check(geo.layers == Jungle.JUNGLE_LAYER, "%s uses JUNGLE_LAYER" % geo.name)
			check(geo.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF, "%s disables shadow casting" % geo.name)
			check(geo.gi_mode == GeometryInstance3D.GI_MODE_DISABLED, "%s disables GI" % geo.name)
	check(geo_count >= 12, "All procedural valley, river, waterfall, canopy, mist, and firefly batches exist")

	first.free()
	second.free()


func test_pavilion_clearance_has_zero_overlaps() -> void:
	var jungle := _mount()
	var box := jungle.clearance_aabb()
	check(box.position.is_equal_approx(Vector3(-30.0, -1.0, -8.5)), "Clearance min matches pavilion footprint")
	check(box.end.is_equal_approx(Vector3(18.0, 12.0, 8.5)), "Clearance max matches pavilion footprint")
	check(is_equal_approx(jungle.river_level(), -2.2), "River water sits at Y = -2.2m")

	var wf := jungle.waterfall_origin()
	check(wf.z <= -28.0 and wf.z >= -32.0 and wf.x >= -6.0 and wf.x <= 4.0, "Waterfall sits in pavilion north sightline")

	# Dense grid check over the entire pavilion clearance XZ footprint.
	var max_sampled_y := -999.0
	for ix: int in range(-30, 19):
		for iz: int in range(-17, 18):
			var z := float(iz) * 0.5
			max_sampled_y = maxf(max_sampled_y, jungle.terrain_height_at(float(ix), z))
	check(max_sampled_y < -1.0, "Continuous terrain stays strictly below Y = -1.0 inside pavilion clearance (max=%.3f)" % max_sampled_y)
	check(jungle.terrain_max_y_in_clearance() < -1.0, "Generated terrain vertices stay strictly below Y = -1.0 inside pavilion clearance")

	# Every recorded trunk, canopy crown, palm frond crown, cliff, rock, stepping stone, and fern AABB must stay out of clearance.
	var counts := jungle.batch_counts()
	var crowns := jungle.crown_bounds()
	var expected_crowns: int = counts.get("trees", 0) + counts.get("palms", 0)
	check(crowns.size() == expected_crowns, "Crown bounds recorded for every canopy tree and palm")
	var crown_overlaps := 0
	for crown_box: AABB in crowns:
		if box.intersects(crown_box):
			crown_overlaps += 1
	check(crown_overlaps == 0, "Zero canopy or palm frond crowns intersect pavilion clearance (found %d)" % crown_overlaps)

	var ferns := jungle.fern_bounds()
	var expected_ferns: int = counts.get("ferns", 0) + counts.get("undergrowth", 0)
	check(ferns.size() == expected_ferns, "Fern bounds recorded for all riverbank ferns and undergrowth")
	var fern_overlaps := 0
	for fern_box: AABB in ferns:
		if box.intersects(fern_box):
			fern_overlaps += 1
	check(fern_overlaps == 0, "Zero fern fronds intersect pavilion clearance (found %d)" % fern_overlaps)

	var overlap_count := 0
	for obstacle: AABB in jungle.obstacle_bounds():
		if box.intersects(obstacle):
			overlap_count += 1
	check(overlap_count == 0, "Zero obstacle AABBs intersect pavilion clearance (found %d)" % overlap_count)

	var point_overlaps := 0
	for pt: Vector3 in jungle.obstacle_positions():
		if box.has_point(pt):
			point_overlaps += 1
	var firefly_drift_overlaps := 0
	for pt: Vector3 in jungle.firefly_positions():
		if box.intersects(AABB(pt - Vector3.ONE * 1.5, Vector3.ONE * 3.0)):
			firefly_drift_overlaps += 1
	check(point_overlaps == 0, "Zero tree or rock anchors fall inside pavilion clearance")
	check(firefly_drift_overlaps == 0, "Zero fireflies drift into pavilion clearance (found %d)" % firefly_drift_overlaps)

	# Verify terrain mesh uses indexed shared grid vertices rather than duplicated unindexed triangles.
	var terrain := jungle.get_node_or_null("ValleyTerrain") as MeshInstance3D
	check(terrain != null and terrain.mesh != null, "ValleyTerrain mesh exists")
	if terrain and terrain.mesh:
		var arr := terrain.mesh.surface_get_arrays(0)
		var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var idx_var: Variant = arr[Mesh.ARRAY_INDEX]
		check(verts.size() == 97 * 97, "ValleyTerrain shares 97x97 grid vertices (got %d)" % verts.size())
		check(idx_var != null, "ValleyTerrain uses indexed triangles")

	jungle.free()


func test_atmosphere_and_detail_api_edge_cases() -> void:
	# Exercise pre-_ready configuration before entering the scene tree.
	var jungle := JUNGLE_SCENE.instantiate() as Jungle
	jungle.set_low_detail(true)
	jungle.set_reduced_motion(true)
	jungle.set_hour(22.5)
	jungle.set_rain(0.75)
	jungle.set_sky(Vector3.ZERO, 0.4, true)
	(Engine.get_main_loop() as SceneTree).root.add_child(jungle)

	var snap := jungle.state_snapshot()
	var low_detail: bool = snap["low_detail"]
	var undergrowth_visible: bool = snap["undergrowth_visible"]
	var reduced_motion: bool = snap["reduced_motion"]
	var fireflies_visible: bool = snap["fireflies_visible"]
	var sun: Vector3 = snap["sun"]
	check(low_detail, "Pre-ready low_detail persists")
	check(not undergrowth_visible, "Low detail hides dense undergrowth batch")
	check(reduced_motion, "Pre-ready reduced_motion persists")
	check(not fireflies_visible, "Reduced motion hides night fireflies even at night")
	check(sun == Vector3.ZERO, "Zero sun vector handled safely without NaN")

	# Full day (noon) -> fireflies hidden even when reduced_motion is false.
	jungle.set_reduced_motion(false)
	jungle.set_low_detail(false)
	jungle.set_hour(12.5)
	jungle.set_rain(0.0)
	jungle.set_sky(Vector3(0.2, 0.9, -0.4), 0.1, false)
	snap = jungle.state_snapshot()
	undergrowth_visible = snap["undergrowth_visible"]
	var daylight: float = snap["daylight"]
	var firefly_glow: float = snap["firefly_glow"]
	fireflies_visible = snap["fireflies_visible"]
	check(undergrowth_visible, "Normal detail shows undergrowth batch")
	check(daylight > 0.95, "Noon yields full daylight")
	check(firefly_glow < 0.01 and not fireflies_visible, "Daytime hides fireflies")

	# Golden hour / dusk -> dusk warmth active and fireflies begin fading in.
	jungle.set_hour(18.5)
	snap = jungle.state_snapshot()
	var dusk: float = snap["dusk"]
	firefly_glow = snap["firefly_glow"]
	fireflies_visible = snap["fireflies_visible"]
	check(dusk > 0.5, "Golden hour activates dusk shading")
	check(firefly_glow > 0.15 and fireflies_visible, "Fireflies fade in at dusk")

	# Deep night with rain -> fireflies active, rain clamped cleanly.
	jungle.set_hour(23.0)
	jungle.set_rain(1.4)
	snap = jungle.state_snapshot()
	var rain: float = snap["rain"]
	firefly_glow = snap["firefly_glow"]
	fireflies_visible = snap["fireflies_visible"]
	check(is_equal_approx(rain, 1.0), "Rain clamps above 1.0")
	check(firefly_glow > 0.95 and fireflies_visible, "Night enables full firefly glow")

	# Negative / wrap-around hours and negative rain/cloud values clamp safely.
	jungle.set_hour(-2.0)
	jungle.set_rain(-0.5)
	jungle.set_sky(Vector3(-1.0, -0.3, -0.5), -0.4, false)
	snap = jungle.state_snapshot()
	var hour_val: float = snap["hour"]
	rain = snap["rain"]
	var cloud: float = snap["cloud"]
	check(is_equal_approx(hour_val, 22.0), "Negative hour wraps into [0, 24)")
	check(is_equal_approx(rain, 0.0), "Negative rain clamps to 0.0")
	check(is_equal_approx(cloud, 0.0), "Negative cloud clamps to 0.0")

	jungle.set_hour(26.5)
	snap = jungle.state_snapshot()
	hour_val = snap["hour"]
	check(is_equal_approx(hour_val, 2.5), "Hour >= 24 wraps into [0, 24)")

	# Toggle reduced_motion back on at night -> fireflies hide immediately.
	jungle.set_reduced_motion(true)
	snap = jungle.state_snapshot()
	fireflies_visible = snap["fireflies_visible"]
	check(not fireflies_visible, "Reduced motion hides fireflies at night")

	jungle.free()
