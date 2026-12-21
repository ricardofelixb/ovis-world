extends SceneTree

# Render the entire synchronized first paint, not just a sparse cursor update.
const SessionState = preload("res://core/session.gd")
const View = preload("res://core/terminal/terminal_view.gd")
var output := OS.get_environment("DESK_SHOTS")


func _initialize() -> void:
	_run.call_deferred()


func _grid(cols: int, rows: int, harness := "Pi", seq := 1) -> Dictionary:
	var grid_runs: Array = []
	var prompt := ("  ❯ " if harness == "Claude" else "  > ") + "Compare tonight's readings with the last clear night."
	var report := "  All exposures verified. I saved the comparison in reports/south.md."
	var footer := [report.rpad(cols - 11, ".") + " Review NOW",
		"─".repeat(cols), prompt, "─".repeat(cols), "  ~/survey (main)    ·    %s    ·    24%% context used" % harness]
	for y in rows:
		var line := "  %03d   south/field-%03d.fits    30 s   clear   ✓   calibrated" % [y + 1, y + 1]
		if y % 6 == 0:
			line = "  Reading exposure group %02d   ·   Meridian   /   Southern survey" % (y / 6 + 1)
		if y >= rows - footer.size():
			line = footer[y - rows]
		var fg: Variant = 0xffda92 if y >= rows - 5 else (0x88cfde if y % 6 == 0 else null)
		if y == rows - footer.size():
			# Isolate the first and last glyphs from the rest of the row.
			grid_runs.append([
				[0, "W", 0x00ff00, null, 3],
				[1, line.substr(1, cols - 2), fg],
				[cols - 1, line.right(1), 0x00ff00, null, 3],
			])
		else:
			grid_runs.append([[0, line] if fg == null else [0, line, fg]])
	return {"v":1, "type":"desk.terminal.grid", "agent_key":"a", "seq":seq, "cols":cols, "rows":rows,
		"runs":grid_runs, "cursor":{"visible":harness != "Gemini", "x":prompt.length(), "y":rows - 3}}


# Inspect the seat camera's image, not just the uncropped viewport texture.
func _check_monitor(surface: MeshInstance3D, view: View, filename: String) -> bool:
	var image := root.get_texture().get_image()
	if not output.is_empty() and image.save_png(output.path_join(filename)) != OK:
		return false
	var camera := root.get_camera_3d()
	var panel := surface.get_aabb()
	# Project the inset edge itself: the panel narrows towards the bottom.
	var glass := surface.material_override as StandardMaterial3D
	var coverage := float(view.grid_size.x * view.cell_size.x) / (view.size.x * glass.uv1_scale.x)
	var ok := true
	for side: int in [-1, 1]:
		var edge := panel.end
		edge.x *= side * coverage
		var top := camera.unproject_position(surface.to_global(edge))
		var bottom := camera.unproject_position(surface.to_global(edge - Vector3.UP * panel.size.y))
		var opposite := camera.unproject_position(surface.to_global(edge - Vector3.RIGHT * edge.x * 2))
		ok = _has_glyph(image, top, bottom, (opposite.x - top.x) / view.grid_size.x) and ok
	return ok


func _check_fullscreen(grid: Vector2i, pitch: float, filename: String) -> bool:
	var image := root.get_texture().get_image()
	if not output.is_empty() and image.save_png(output.path_join(filename)) != OK:
		return false
	var left := (image.get_width() - grid.x * pitch) / 2
	var right := image.get_width() - left
	return _has_glyph(image, Vector2(left, 0), Vector2(left, image.get_height()), pitch) and \
		_has_glyph(image, Vector2(right, 0), Vector2(right, image.get_height()), -pitch)


# A signed pitch points into the grid from either edge.
func _has_glyph(image: Image, top: Vector2, bottom: Vector2, pitch: float) -> bool:
	var ink := 0
	for y in range(maxi(0, ceili(top.y)), mini(image.get_height(), floori(bottom.y))):
		var center := lerpf(top.x, bottom.x, (y - top.y) / (bottom.y - top.y)) + pitch * 0.5
		for x in range(maxi(0, floori(center - absf(pitch))), mini(image.get_width(), ceili(center + absf(pitch)))):
			var pixel := image.get_pixel(x, y)
			if pixel.g > 0.45 and pixel.g > maxf(pixel.r, pixel.b) * 1.5:
				ink += 1
	print("First" if pitch > 0 else "Last", "-column W pixels inside frame: ", ink)
	return ink >= 4


func _run() -> void:
	var session := root.get_node("Session") as SessionState
	var loader := preload("res://core/world_loader.gd").new()
	root.add_child(loader)
	loader.switch_to(&"meridian")
	session.mirror.apply({"type":"world.snapshot", "rev":1, "machines":{}, "agents":{"a":{"key":"a"}}})
	var station := loader.binder.desk_for_agent("a")
	(station.get_node("focus_camera") as Camera3D).make_current()
	await RenderingServer.frame_post_draw
	session.focus("a")
	var view := session.terminal_view
	for tick in 10:
		await RenderingServer.frame_post_draw
	var grid := _grid(200, 120)
	var wire := JSON.stringify(grid)
	print("Synthetic frame bytes: ", wire.length())
	var frame: Dictionary = JSON.parse_string(wire)
	var paints: Array[int] = []
	view.painted.connect(func() -> void: paints.append(Engine.get_frames_drawn()))
	session.link.receive(frame)
	await RenderingServer.frame_post_draw
	await root.get_tree().create_timer(1.0).timeout
	print("Static first grid paints: ", paints)
	if paints.size() != 2 or paints[1] <= paints[0] or view.render_target_update_mode != SubViewport.UPDATE_ONCE:
		quit(1)
		return
	var image := view.get_texture().get_image()
	if not output.is_empty():
		image.save_png(output.path_join("dense.png"))
	var surface := station.get_node("monitor_surface") as MeshInstance3D
	var edges_ok := _check_monitor(surface, view, "monitor.png")
	var missing := PackedInt32Array()
	var origin := (view.size - view.grid_size * view.cell_size) / 2
	for row in 120:
		var start := origin + Vector2i(0, row * view.cell_size.y)
		var lit := 0
		for y in view.cell_size.y:
			for x in view.cell_size.x * 200:
				if image.get_pixelv(start + Vector2i(x, y)).r > 0.45:
					lit += 1
		if lit < 100 and view._lines[row].has_text:
			missing.append(row + 1)
	print("Missing rendered rows: ", missing)
	# Exercise the observe-only navigation path, with no transport attached.
	session.link = SessionState.Link.new()
	session.link.state = SessionState.Link.State.READY
	session.mirror.needs_snapshot = false
	var desk := preload("res://core/terminal/desk_input.gd").new()
	root.add_child(desk)
	desk.setup(session)
	var key := InputEventKey.new()
	key.pressed = true
	for code: Key in [KEY_F11, KEY_PAGEUP, KEY_0, KEY_ESCAPE]:
		key.keycode = code
		key.shift_pressed = code == KEY_PAGEUP
		key.ctrl_pressed = code == KEY_0
		desk.handle(key)
		for tick in 3:
			await RenderingServer.frame_post_draw
		if code == KEY_F11:
			edges_ok = _check_fullscreen(view.grid_size, desk.screen.cell_width, "F11.png") and edges_ok
		elif not output.is_empty():
			root.get_texture().get_image().save_png(output.path_join(OS.get_keycode_string(code) + ".png"))
		if not desk.screen.visible:
			quit(1)
			return
	key.keycode = KEY_F11
	desk.handle(key)
	assert(not desk.screen.visible)
	for sample: Dictionary in [_grid(268, 76, "Gemini", 2), _grid(80, 24, "Claude", 3),
		_grid(80, 60, "Pi", 4), _grid(100, 36, "Gemini", 5), _grid(220, 24, "Claude", 6),
		_grid(160, 45, "Gemini", 7), _grid(94, 76, "Gemini", 8)]:
		view.receive(sample)
		assert(view.grid_size.x == sample.cols and view.grid_size.y == sample.rows)
		await create_timer(0.6).timeout
		await RenderingServer.frame_post_draw
		var suffix := "-%dx%d.png" % [sample.cols, sample.rows]
		edges_ok = _check_monitor(surface, view, "monitor" + suffix) and edges_ok
		desk.screen.toggle()
		await RenderingServer.frame_post_draw
		edges_ok = _check_fullscreen(view.grid_size, desk.screen.cell_width, "F11" + suffix) and edges_ok
		desk.screen.toggle()
	quit(int(not missing.is_empty() or not edges_ok))
