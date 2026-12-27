extends SceneTree

# Rendered regression: compare the same ice with live reflections on and off.
const Shots = preload("res://core/shots/shot_runner.gd")
const SessionState = preload("res://core/session.gd")


func _initialize() -> void:
	await process_frame
	var view := SubViewport.new()
	view.size = Vector2i(1440, 810)
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(view)
	var session := root.get_node("Session") as SessionState
	if not Shots.prepare(view, session, {"world": "vinter", "camera": "shot_lake_vista",
			"fixture": "empty", "atmosphere": true, "time": 12.0, "weather": "clear", "seed": 42, "preset": "ultra"}):
		quit(2)
		return
	var frames := await _compare_ssr(view, session, "ssr")

	# Below the left ridge, beyond the reflected treetops but above the snowy bank.
	const ICE := Rect2i(520, 542, 120, 12)
	var changed := _changed_pixels(frames, ICE)
	print("Near ice reflecting the ridge: %d/%d pixels" % [changed, ICE.get_area()])
	# The near bank should retain relief in full sun. Sample below the ice
	# and inside the left pane so the window bars cannot supply contrast.
	const BANK := Rect2i(255, 636, 410, 54)
	var levels := PackedFloat32Array()
	for y in range(BANK.position.y, BANK.end.y, 2):
		for x in range(BANK.position.x, BANK.end.x, 2):
			levels.append(frames[0].get_pixel(x, y).get_luminance())
	levels.sort()
	var contrast := levels[int(0.90 * levels.size())] - levels[int(0.10 * levels.size())]
	print("Sunlit snow luminance spread: %.3f" % contrast)
	var camera := view.get_camera_3d()
	var world := camera.get_parent()
	var sheltered := _check_snow(world.get_node("Alpine"))
	camera.global_transform = (world.get_node("outdoor_seat_ember/View") as Marker3D).global_transform
	camera.fov = 72.0
	# Open ice below the left pines, clear of both the guard and the flames.
	const SEATED_ICE := Rect2i(280, 412, 200, 21)
	var seated := _changed_pixels(await _compare_ssr(view, session, "seated"), SEATED_ICE)
	print("Seated lake reflection: %d/%d pixels" % [seated, SEATED_ICE.get_area()])
	quit(int(changed < ICE.get_area() * 0.5 or contrast < 0.055 or not sheltered or seated < SEATED_ICE.get_area() * 0.5))


func _compare_ssr(view: SubViewport, session: SessionState, label: String) -> Array[Image]:
	var frames: Array[Image] = []
	for enabled: bool in [true, false]:
		session.graphics.overrides["ssr"] = enabled
		# Notify the lake without reapplying preset fog over the captured atmosphere.
		session.graphics.apply(view, null)
		for frame in Shots.WARMUP:
			await RenderingServer.frame_post_draw
		var image := view.get_texture().get_image()
		frames.append(image)
		var output := OS.get_environment("VINTER_SHOTS")
		if not output.is_empty():
			image.save_png(output.path_join("%s-%s.png" % [label, enabled]))
	return frames


func _changed_pixels(frames: Array[Image], area: Rect2i) -> int:
	var changed := 0
	for y in range(area.position.y, area.end.y):
		for x in range(area.position.x, area.end.x):
			if absf(frames[0].get_pixel(x, y).get_luminance() - frames[1].get_pixel(x, y).get_luminance()) > 0.02:
				changed += 1
	return changed


# The dummy headless renderer drops MultiMesh transforms and custom data.
# Sweep the full snow_fall.gdshader displacement and billboard radius here.
func _check_snow(alpine: Node) -> bool:
	var shelter := AABB(Vector3(-0.26, -0.1, -10.56), Vector3(6.52, 3.6, 4.15))
	var clear := true
	for layer: String in ["SnowfallNear", "SnowfallFar"]:
		var flakes := (alpine.get_node(layer) as MultiMeshInstance3D).multimesh
		if not flakes.instance_count or flakes.get_instance_custom_data(0).b <= 0:
			push_error("No drift data on %s" % layer)
			return false
		# Half the diagonal encloses even the discarded corners at maximum size.
		var radius := (flakes.mesh as QuadMesh).size.length() * 0.5 * (0.78 + 0.35)
		for i in flakes.instance_count:
			var pose := flakes.get_instance_transform(i)
			var drift := flakes.get_instance_custom_data(i).b
			var reach := Vector3(1.45 * drift, 40, 0.75 * drift) + Vector3.ONE * radius * pose.basis.x.length()
			if shelter.intersects(AABB(pose.origin - reach, 2.0 * reach)):
				push_error("%s flake %d can drift under porch: %s ± %s" % [layer, i, pose.origin, reach])
				clear = false
		print("Checked %d flakes on %s" % [flakes.instance_count, layer])
	return clear
