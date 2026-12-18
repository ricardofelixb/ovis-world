extends "res://tests/case.gd"

const Link = preload("res://core/link/link.gd")
const View = preload("res://core/terminal/terminal_view.gd")
const LIGHT := {"fg":0x4c4f69, "bg":0xeff1f5, "cursor":0x303446}
const DARK := {"fg":0xcdd6f4, "bg":0x1e1e2e, "cursor":0xcdd6f4}


func _worker(frame: Dictionary) -> Dictionary:
	var job := Link._ParseJob.new()
	job.raw = JSON.stringify(frame).to_utf8_buffer()
	var task := WorkerThreadPool.add_task(Link._parse_worker.bind(job))
	check(WorkerThreadPool.wait_for_task_completion(task) == OK, "terminal worker completes")
	return job.parsed


func test_worker_and_direct_paints_use_frame_defaults_before_inverse_and_dim() -> void:
	var cells := [{"text":"A", "width":1, "fg":null, "bg":0xe2e5eb},
		{"text":"B", "width":1, "fg":null, "bg":null, "flags":16},
		{"text":"C", "width":1, "fg":null, "bg":null, "flags":4},
		{"text":" ", "width":1, "fg":null, "bg":null},
		{"text":"D", "width":1, "fg":0x123456, "bg":0xeff1f5}]
	var grid := {"v":1, "type":"desk.terminal.grid", "seq":1, "cols":5, "rows":1, "cells":cells,
		"defaults":LIGHT, "cursor":{"visible":true, "x":3, "y":0}}
	var patch := {"v":1, "type":"desk.terminal.rows", "seq":2, "rows":[{"index":0, "cells":cells}], "defaults":LIGHT}
	var swap := grid.merged({"defaults":DARK, "seq":3}, true)
	var ink := Color("4c4f69")
	var paper := Color("eff1f5")
	var tree := Engine.get_main_loop() as SceneTree
	for worker: bool in [true, false]:
		var view := View.new()
		tree.root.add_child(view)
		var foley := Link.PaneFoley.new()
		var next := _worker(swap) if worker else swap
		for frame: Dictionary in [grid, patch]:
			var message := _worker(frame) if worker else frame
			view.receive(message)
			check(not foley.stroke(message), "repainting existing cells stays silent")
			var row := view._lines[0].data
			check(row.cell_fg == PackedColorArray([ink, paper, Color("5f6069"), ink, Color("123456")]), "ink, inverse, dim, blank and explicit foreground")
			check(row.cell_bg == PackedColorArray([Color("e2e5eb"), ink, paper, paper, paper]), "Codex RGB and default backgrounds")
			check(row.bg_w.size() == 2 and view._background.color == paper, "skip runs matching the monitor margins")
		view.receive(next)
		check(not foley.stroke(next), "an idle theme grid is not typing")
		view.receive(grid)
		check(view.paper == Color("1e1e2e") and view._lines[0].data.cell_fg[0] == Color("525662"), "stale light grid ignored; existing Codex text stays readable on dark swap")
		view.receive(grid.merged({"seq":4}, true))
		var legacy := grid.merged({"seq":5}, true)
		legacy.erase("defaults")
		view.receive(legacy)
		check(view._background.color == View.PAPER and view._lines[0].data.cell_fg[0] == View.INK, "unthemed grid restores World colors")
		view.free()


func test_dark_patch_matches_ovis_contrast_without_changing_backgrounds_or_drawings() -> void:
	var cells := [{"text":"A", "width":1, "fg":null, "bg":0xe2e5eb},
		{"text":"B", "width":1, "fg":null, "bg":0xdadada},
		{"text":"C", "width":1, "fg":null, "bg":0xe2e5eb, "flags":16},
		{"text":"D", "width":1, "fg":null, "bg":0xdadada, "flags":4},
		{"text":"E", "width":1, "fg":0x123456, "bg":0xdadada},
		{"text":"F", "width":1, "fg":0x334455, "bg":null},
		{"text":"G", "width":1, "fg":0x979797, "bg":0x808080},
		{"text":"H", "width":1, "fg":null, "bg":0xe2e5eb, "flags":32}]
	for glyph: String in ["─", "█", "\ue0b0"]:
		cells.append({"text":glyph, "width":1, "fg":0xcdd6f4, "bg":0xe2e5eb})
	var patch := _worker({"v":1, "type":"desk.terminal.rows", "seq":2,
		"rows":[{"index":0, "cells":cells}], "defaults":DARK})
	var row: View.CompiledRow = patch._compiled_rows[0]
	# Expected sRGB bytes from the fork's cellPaint at minimumContrastRatio 4.5.
	var expected: Array[String] = ["525662", "525662", "5a5c5e", "5a5b5f", "123456", "858f99", "0f0f0f"]
	for i in expected.size():
		check(row.cell_fg[i].to_html(false) == expected[i], "readable paint at column %d: %s" % [i, row.cell_fg[i]])
	check(row.cell_bg[0] == Color("e2e5eb") and row.cell_bg[1] == Color("dadada") and row.cell_bg[2] == Color("cdd6f4"), "keep backgrounds after inverse")
	check(not "H" in "".join(row.tx_s), "invisible stays invisible")
	for i in range(8, 11):
		check(row.cell_fg[i] == Color("cdd6f4"), "box, block and Powerline colors preserved")
