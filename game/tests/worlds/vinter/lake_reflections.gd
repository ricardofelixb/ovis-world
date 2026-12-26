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
			image.save_png(output.path_join("ssr-%s.png" % enabled))

	# Below the left ridge, beyond the reflected treetops but above the snowy bank.
	const ICE := Rect2i(520, 542, 120, 12)
	var changed := 0
	for y in range(ICE.position.y, ICE.end.y):
		for x in range(ICE.position.x, ICE.end.x):
			if absf(frames[0].get_pixel(x, y).get_luminance() - frames[1].get_pixel(x, y).get_luminance()) > 0.02:
				changed += 1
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
	quit(int(changed < ICE.get_area() * 0.5 or contrast < 0.055))
