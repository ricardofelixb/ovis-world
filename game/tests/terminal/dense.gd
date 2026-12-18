extends SceneTree

# Render the entire synchronized first paint, not just a sparse cursor update.
const SessionState = preload("res://core/session.gd")
var output := OS.get_environment("DESK_SHOTS")


func _initialize() -> void:
	_run.call_deferred()


func _grid(cols: int, rows: int) -> Dictionary:
	var cells: Array[Dictionary] = []
	for y in rows:
		var line := "%3d  Simulated output row   " % (y + 1)
		if y == 0:
			line = "Synthetic alternate screen   ·   %d × %d   " % [cols, rows]
		elif y == rows - 3:
			line = "> Ask a question here   "
		elif y == rows - 1:
			line = "Ready for input    ⠿   λ   café   "
		line = line.rpad(cols - 5, "·") + "   OK"
		for ch in line:
			cells.append({"text":ch, "width":1, "flags":0, "fg":0xffda92 if y == 0 or y >= rows - 3 else null, "bg":null})
	return {"v":1, "type":"desk.terminal.grid", "agent_key":"a", "seq":1, "cols":cols, "rows":rows,
		"cells":cells, "cursor":{"visible":true, "x":24, "y":rows - 3}}


func _run() -> void:
	var session := root.get_node("Session") as SessionState
	var loader := preload("res://core/world_loader.gd").new()
	root.add_child(loader)
	loader.switch_to(&"meridian")
	(loader.binder.desk.get_node("focus_camera") as Camera3D).make_current()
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
		root.get_texture().get_image().save_png(output.path_join("monitor.png"))
	var missing := PackedInt32Array()
	var origin := (view.size - view.grid_size * view.cell_size) / 2
	for row in 120:
		var start := origin + Vector2i(0, row * view.cell_size.y)
		var lit := 0
		for y in view.cell_size.y:
			for x in view.cell_size.x * 200:
				if image.get_pixelv(start + Vector2i(x, y)).r > 0.45:
					lit += 1
		if lit < 100 and str(frame.cells[row * 200 + 2].text).strip_edges() != "":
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
		if not output.is_empty():
			root.get_texture().get_image().save_png(output.path_join(OS.get_keycode_string(code) + ".png"))
		if desk.screen.visible != (code != KEY_ESCAPE):
			quit(1)
			return
	quit(int(not missing.is_empty()))
