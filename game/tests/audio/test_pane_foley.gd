extends "res://tests/case.gd"

var keys := preload("res://core/audio/pane_foley.gd").new()
var seq := 1
var cols: int


func _cells(text: String) -> Array:
	var cells := []
	for glyph in text.rpad(cols):
		cells.append({"text":glyph})
	return cells


func _grid(width: int, lines: Array[String]) -> void:
	cols = width
	var cells := []
	for line in lines:
		cells.append_array(_cells(line))
	check(not keys.stroke({"type":"desk.terminal.grid", "seq":seq, "cols":cols, "cells":cells}), "attach")


func _rows(lines: Array[String], now := 0) -> bool:
	var rows := []
	for i in lines.size():
		rows.append({"index":i, "cells":_cells(lines[i])})
	seq += 1
	return keys.stroke({"type":"desk.terminal.rows", "seq":seq, "rows":rows}, now)


func test_spinner_is_not_typing() -> void:
	_grid(1, ["-"])
	for glyph in "|/-\\".repeat(4):
		check(not _rows([glyph]), "spinner stroke")


func test_clock_status_and_repaint_stay_silent() -> void:
	_grid(40, ["Working 00:01"])
	check(not _rows(["Working 00:02"]), "clock tick")
	check(not _rows(["Indexing the remaining files"]), "status replacement")
	check(not _rows([""]), "clear")
	check(not _rows(["Indexing the remaining files"], 250), "repaint")


func test_output_after_clear_can_sound_again() -> void:
	_grid(40, ["", ""])
	var output: Array[String] = ["$ ls", "alpha beta gamma delta epsilon"]
	check(_rows(output), "initial output")
	check(not _rows(["", ""], 3100), "clear")
	check(not _rows(["", ""], 3350), "blank refresh")
	check(_rows(output, 3500), "blank refresh must not extend the repaint window")
	check(not _rows(["", ""], 6600), "second clear")
	check(_rows(output, 9700), "fresh output in previously cleared cells")


func test_scroll_is_not_output() -> void:
	_grid(32, ["", "An existing line of output"])
	check(not _rows(["An existing line of output", ""]), "scroll up")
	check(not _rows(["", "An existing line of output"]), "scroll down")


func test_substantial_append_can_sound_once_per_burst() -> void:
	_grid(64, [">"])
	check(not _rows(["> "]), "space")
	check(not _rows(["> A"]), "single character")
	check(_rows(["> A substantial new result"]), "fresh output")
	check(not _rows(["> A substantial new result and more output"]), "no rapid repeats")


func test_compact_runs_match_cells_foley_behaviour() -> void:
	const Foley = preload("res://core/audio/pane_foley.gd")
	for prehash: bool in [false, true]:
		var foley := Foley.new()
		var grid := {"type":"desk.terminal.grid", "seq":1, "cols":40, "rows":2,
			"runs":[[[0, ">"]], []]}
		if prehash:
			Foley.hash_frame(grid)
			check(grid.has("_foley_grid"), "pre-hashes compact grid")
		check(not foley.stroke(grid, 0), "compact attach stays silent")
		var small := {"type":"desk.terminal.rows", "seq":2, "cols":40,
			"rows":[{"index":0, "runs":[[0, "> A"]]}]}
		if prehash:
			Foley.hash_frame(small)
		check(not foley.stroke(small, 10), "compact single char stays silent")
		var burst := {"type":"desk.terminal.rows", "seq":3, "cols":40,
			"rows":[{"index":0, "runs":[[0, "> A substantial "], [16, "星", null, null, 0, 2], [18, " result"]]}]}
		if prehash:
			Foley.hash_frame(burst)
			check(burst.has("_foley_rows"), "pre-hashes compact patch")
		check(foley.stroke(burst, 20), "compact append triggers foley")
		var cleared := {"type":"desk.terminal.rows", "seq":4, "cols":40,
			"rows":[{"index":0, "runs":[]}]}
		if prehash:
			Foley.hash_frame(cleared)
		check(not foley.stroke(cleared, 3100), "compact clear stays silent")
		var repaint := {"type":"desk.terminal.rows", "seq":5, "cols":40,
			"rows":[{"index":0, "runs":[[0, "> A substantial "], [16, "星", null, null, 0, 2], [18, " result"]]}]}
		if prehash:
			Foley.hash_frame(repaint)
		check(not foley.stroke(repaint, 3300), "compact repaint within deadline stays silent")
		var fresh := {"type":"desk.terminal.rows", "seq":6, "cols":40,
			"rows":[{"index":1, "runs":[[0, "alpha beta gamma delta"]]}]}
		if prehash:
			Foley.hash_frame(fresh)
		check(foley.stroke(fresh, 3500), "compact fresh output sounds again")
