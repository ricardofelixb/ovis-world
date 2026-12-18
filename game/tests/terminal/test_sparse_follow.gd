extends "res://tests/case.gd"

const BLANK := {"text":"", "width":1, "fg":null, "bg":null}
const INK := {"text":"x", "width":1, "fg":null, "bg":null}
const HOME := {"visible":true, "x":0, "y":0}
const HIDDEN := {"visible":false, "x":0, "y":0}

var view := preload("res://core/terminal/terminal_view.gd").new()
var screen := preload("res://core/terminal/fullscreen.gd").new()


func _open(cells: Array, cursor: Dictionary) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	tree.root.add_child(view)
	tree.root.add_child(screen)
	screen.setup(view, 18)
	view.receive({"type":"desk.terminal.grid", "seq":1, "cols":200, "rows":120, "cells":cells, "cursor":cursor})
	screen.toggle()


func _check_both(point: Vector2i, message: String) -> void:
	for window: Rect2i in [view.monitor.window, screen.window]:
		check(window.has_point(point), "%s: %s" % [message, window])


func test_parked_caret_does_not_hide_sparse_output_on_either_display() -> void:
	var cells := []
	cells.resize(200 * 120)
	cells.fill(BLANK)
	for y in range(93, 120):
		cells[y * 200 + 8] = INK
	_open(cells, HOME)
	_check_both(Vector2i(8, 93), "include the start of the sparse output on attach")
	_check_both(Vector2i(8, 119), "show the last row instead of the parked caret")
	view.receive({"type":"desk.terminal.rows", "seq":2, "rows":[], "cursor":HIDDEN})
	_check_both(Vector2i(8, 119), "hidden home follows retained output")
	view.receive({"type":"desk.terminal.rows", "seq":3, "rows":[], "cursor":HOME})
	_check_both(Vector2i(8, 119), "showing a parked caret must not blank retained output")

	var page := InputEventKey.new()
	page.pressed = true
	page.shift_pressed = true
	page.keycode = KEY_PAGEUP
	screen.toggle()
	screen.handle(page)
	screen.toggle()
	screen.handle(page)
	var panned := [view.monitor.window, screen.window]
	for window: Rect2i in panned:
		check(window.end.y <= 93, "pan above the output on each display")
	view.receive({"type":"desk.terminal.rows", "seq":4, "rows":[], "cursor":HIDDEN})
	check([view.monitor.window, screen.window] == panned, "manual pan may stay on blank rows")
	screen.follow()
	_check_both(Vector2i(8, 119), "resume follow before the keystroke is echoed")
	var prompt := cells.slice(0, 200)
	prompt[0] = INK
	view.receive({"type":"desk.terminal.rows", "seq":5, "rows":[{"index":0, "cells":prompt}],
		"cursor":{"visible":true, "x":1, "y":0}})
	_check_both(Vector2i(1, 0), "follow the real prompt as soon as typing appears")
	screen.free()
	view.free()


func test_zoom_keeps_a_blank_caret_row_when_prompt_text_crosses_the_left_edge() -> void:
	var cells := []
	cells.resize(200 * 120)
	cells.fill(BLANK)
	for i in 50:
		cells[i] = INK
	cells[-1] = INK
	_open(cells, {"visible":true, "x":199, "y":1})
	view.frame_monitor(1)
	screen.zoom(1)
	_check_both(Vector2i(199, 1), "keep a valid caret when part of the prompt is still visible")
	screen.free()
	view.free()


func test_sparse_patch_follows_actual_ink_even_when_zoom_clips_columns() -> void:
	var cells := []
	cells.resize(200 * 120)
	cells.fill(BLANK)
	cells[0] = {"text":"x", "width":1, "fg":null, "bg":null, "flags":32}
	_open(cells, HOME)
	_check_both(Vector2i.ZERO, "no substitute output on a blank grid")
	view.frame_monitor(1)
	screen.zoom(1)
	var zoom := screen.cell_width
	var blank := cells.slice(200, 400)
	var output := blank.duplicate()
	output[199] = INK
	var patch := {"type":"desk.terminal.rows", "seq":2, "rows":[{"index":96, "cells":output}], "cursor":HIDDEN}
	view.compile_frame(patch)
	view.receive(patch)
	_check_both(Vector2i(199, 96), "hidden caret must not leave the only glyph off the right edge")
	view.receive({"type":"desk.terminal.rows", "seq":3, "rows":[], "cursor":HOME})
	_check_both(Vector2i(199, 96), "ignore concealed cells when checking the caret crop")
	check(screen.cell_width == zoom and view.monitor.window.size.x < 200, "do not reset explicit zoom")
	view.receive({"type":"desk.terminal.rows", "seq":4, "rows":[{"index":96, "cells":blank}], "cursor":HOME})
	_check_both(Vector2i.ZERO, "erasing the only output removes the fallback")
	view.receive(patch)
	_check_both(Vector2i.ZERO, "a stale patch cannot restore erased output")
	screen.free()
	view.free()
