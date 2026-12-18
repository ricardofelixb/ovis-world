extends SceneTree

# Synthetic seat and F11 pixel check. No desktop companion or host needed.
const SessionState = preload("res://core/session.gd")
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


func _run() -> void:
	var session := root.get_node("Session") as SessionState
	var loader := preload("res://core/world_loader.gd").new()
	root.add_child(loader)
	loader.switch_to(&"meridian")
	session.mirror.apply({"type":"world.snapshot", "rev":1, "machines":{}, "agents":{"a":{"key":"a"}}})
	var station := loader.binder.desk_for_agent("a")
	(station.get_node("focus_camera") as Camera3D).make_current()
	session.focus("a")
	var view := session.terminal_view
	var screen := preload("res://core/terminal/fullscreen.gd").new()
	root.add_child(screen)
	screen.setup(view, 18)
	var cells := []
	for y in 45:
		var line := {18:"  Codex", 20:"  Compare tonight's readings with the last clear night.",
			22:"  The comparison is in reports/south.md.", 24:"  > "}.get(y, "") as String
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
		var caret := view.source(Rect2i(4, 24, 1, 1)).get_center()
		_pixel(texture.get_pixelv(Vector2i(caret)), frame.defaults.cursor, "block cursor")
		_pixel(texture.get_pixel(0, 0), frame.defaults.bg, "monitor margin")
		_pixel(image.get_pixel(1, 1), frame.defaults.bg, "F11 margin")
		if not screen.visible or screen.window != initial:
			failed = true
	quit(int(failed))
