extends SceneTree

# Synthetic seat and F11 pixel check. No desktop companion or host needed.
const View = preload("res://core/terminal/terminal_view.gd")
const Themes = preload("test_theme.gd")
var failed := false


func _initialize() -> void:
	_run.call_deferred()


func _shot(name: String) -> Image:
	var image := root.get_texture().get_image()
	var output := OS.get_environment("DESK_SHOTS")
	if not output.is_empty() and image.save_png(output.path_join(name + ".png")) != OK:
		failed = true
	return image


func _pixel(actual: Color, expected: int, label: String) -> void:
	var wanted := Color.hex(expected << 8 | 255)
	if actual.to_rgba32() != wanted.to_rgba32():
		printerr(label, ": expected ", wanted, " got ", actual)
		failed = true


# The margins and cursor can match even when retained Codex lines disappear.
func _check_text(texture: Image, view: View) -> void:
	for y: int in [20, 22]:
		var region := Rect2i(view.source(Rect2i(2, y, 8, 1)))
		var darkest := 1.0
		for py in range(region.position.y, region.end.y):
			for px in range(region.position.x, region.end.x):
				darkest = minf(darkest, texture.get_pixel(px, py).srgb_to_linear().get_luminance())
		var bg := texture.get_pixelv(Vector2i(view.source(Rect2i(0, y, 1, 1)).get_center()))
		_pixel(bg, 0xe2e5eb if y == 20 else 0xdadada, "retained Codex background")
		var ratio := (bg.srgb_to_linear().get_luminance() + 0.05) / (darkest + 0.05)
		if ratio < 4.5:
			printerr("Codex row ", y, " contrast: ", ratio)
			failed = true


func _run() -> void:
	var camera := Camera3D.new()
	camera.set_orthogonal(10, 0.1, 10)
	camera.position.z = 2
	root.add_child(camera)
	var monitor := MeshInstance3D.new()
	var panel := QuadMesh.new()
	panel.size = Vector2(16, 9)
	monitor.mesh = panel
	root.add_child(monitor)
	var view := View.new()
	root.add_child(view)
	view.mount(monitor)
	var screen := preload("res://core/terminal/fullscreen.gd").new()
	root.add_child(screen)
	screen.setup(view, 18)
	var cells := []
	for y in 45:
		var line: String = {18:"  Codex", 20:"  Compare tonight's readings with the last clear night.",
			22:"  The comparison is in reports/south.md.", 24:"  > "}.get(y, "")
		for ch in line.rpad(128):
			cells.append({"text":ch, "width":1, "fg":null, "bg":{20:0xe2e5eb, 22:0xdadada}.get(y)})
	var frame := {"type":"desk.terminal.grid", "seq":1, "cols":128, "rows":45, "cells":cells,
		"cursor":{"visible":true, "x":4, "y":24}, "defaults":Themes.LIGHT}
	view.receive(frame)
	for i in 10:
		await RenderingServer.frame_post_draw
	_shot("monitor-light")
	screen.toggle()
	var initial := screen.window
	for name: String in ["light", "dark", "light-again"]:
		if name != "light":
			frame.seq += 1
			frame.defaults = Themes.DARK if name == "dark" else Themes.LIGHT
			view.receive(frame)
		for i in 5:
			await RenderingServer.frame_post_draw
		var image := _shot("F11-" + name)
		var texture := view.get_texture().get_image()
		_check_text(texture, view)
		var caret := view.source(Rect2i(4, 24, 1, 1)).get_center()
		var cursor: int = frame.defaults.cursor
		var paper: int = frame.defaults.bg
		_pixel(texture.get_pixelv(Vector2i(caret)), cursor, "block cursor")
		_pixel(texture.get_pixel(0, 0), paper, "monitor margin")
		_pixel(image.get_pixel(1, 1), paper, "F11 margin")
		if not screen.visible or screen.window != initial:
			failed = true
	screen.toggle()
	frame.seq += 1
	frame.defaults = Themes.DARK
	view.receive(frame)
	for i in 5:
		await RenderingServer.frame_post_draw
	_shot("monitor-dark")
	quit(int(failed))
