extends "res://tests/terminal/theme.gd"

# Run with Forward+ at 2876x1714. Capture the seat camera, not the 2D source.
const SessionState = preload("res://core/session.gd")
const TEXT := "asdasdasdasdasdasdasdasd"


func _row(text: String) -> Array:
	var cells := []
	for ch in text.rpad(94):
		cells.append({"text":ch, "width":1, "fg":null, "bg":null})
	return cells


func _panel(name: String) -> Image:
	var image := _shot(name)
	var size := image.get_size()
	return image.get_region(Rect2i(size.x / 5, size.y / 5, size.x * 3 / 5, size.y * 7 / 10))


func _run() -> void:
	var session := root.get_node("Session") as SessionState
	var desk := preload("res://worlds/meridian/desk/hero_desk.tscn").instantiate() as Node3D
	root.add_child(desk)
	(desk.get_node("focus_camera") as Camera3D).make_current()
	session.desk_for_agent = func(_key: String) -> Node3D: return desk
	for preset: String in ["low", "ultra"]:
		session.graphics.select(preset)
		session.graphics.apply(root, null)
		session.focus("a")
		await _check_trails(session, preset)
		session.depart()
	quit(int(failed))


func _check_trails(session: SessionState, preset: String) -> void:
	var cells := []
	for y in 76:
		var line: String = {62:TEXT, 73:"> " + TEXT}.get(y, "")
		cells.append_array(_row(line))
	session.terminal_view.receive({"type":"desk.terminal.grid", "seq":1, "cols":94, "rows":76,
		"cells":cells, "defaults":Themes.LIGHT, "cursor":{"visible":true, "x":26, "y":73}})
	for i in 24:
		await RenderingServer.frame_post_draw
	var before := _panel(preset + "-typed")
	var patches := [
		[{"index":73, "cells":_row("> ")}],
		[{"index":61, "cells":_row(TEXT)}, {"index":62, "cells":_row("")}],
	]
	for i in patches.size():
		var label := preset + ("-erase" if i == 0 else "-scroll")
		await process_frame
		session.terminal_view.receive({"type":"desk.terminal.rows", "seq":i + 2, "rows":patches[i],
			"defaults":Themes.LIGHT, "cursor":{"visible":true, "x":2, "y":73}})
		await RenderingServer.frame_post_draw
		var first := _panel(label)
		for tick in 24:
			await RenderingServer.frame_post_draw
		var settled := _panel(label + "-settled")
		var change: float = before.compute_image_metrics(settled, true).max
		var trail: float = first.compute_image_metrics(settled, true).max
		print(label, " max luminance change: ", change, ", residual: ", trail)
		# Metrics are in 8-bit levels. Require visible ink to move, then allow only rounding noise.
		if change < 50 or trail > 5:
			failed = true
		before = settled
