extends "res://tests/case.gd"

const Link = preload("res://core/link/link.gd")
const View = preload("res://core/terminal/terminal_view.gd")
const LIGHT := {"fg":0x4c4f69, "bg":0xeff1f5, "cursor":0x303446}
const DARK := {"fg":0xe1e9ed, "bg":0x101820, "cursor":0xffffff}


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
			check(row.cell_fg == PackedColorArray([ink, paper, ink.lerp(paper, 0.5), ink, Color("123456")]), "ink, inverse, dim, blank and explicit foreground")
			check(row.cell_bg == PackedColorArray([Color("e2e5eb"), ink, paper, paper, paper]), "Codex RGB and default backgrounds")
			check(row.bg_w.size() == 2 and view._background.color == paper, "skip runs matching the monitor margins")
		view.receive(next)
		check(not foley.stroke(next), "an idle theme grid is not typing")
		view.receive(grid)
		check(view._background.color == View.PAPER and view._lines[0].data.cell_fg[0] == View.INK, "stale light grid ignored")
		view.receive(grid.merged({"seq":4}, true))
		var legacy := grid.merged({"seq":5}, true)
		legacy.erase("defaults")
		view.receive(legacy)
		check(view._background.color == View.PAPER and view._lines[0].data.cell_fg[0] == View.INK, "unthemed grid restores World colors")
		view.free()
