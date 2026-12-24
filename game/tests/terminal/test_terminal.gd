extends "res://tests/case.gd"

const SessionState = preload("res://core/session.gd")


func test_reconnect_does_not_restore_a_distant_or_reassigned_desk() -> void:
	for distant: bool in [true, false]:
		var session := SessionState.new()
		session.focus("selected")
		session.link.state = SessionState.Link.State.RECONNECTING
		if distant:
			session.desk_in_range = func(_key: String) -> bool: return false
		else:
			session.desk_agent_key = "replacement"
		# No transport is attached: a fresh welcome must not send any focus here.
		session.link.receive({"v": 1, "type": "welcome", "major": 1, "protocol": "ovis-world-ipc"})
		check(session.focused_agent_key.is_empty(), "do not restore stale focus on welcome")
		session.free()


func test_long_lines_fit_through_the_last_column_inside_the_bezel() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var view := preload("res://core/terminal/terminal_view.gd").new()
	tree.root.add_child(view)
	var surface := MeshInstance3D.new()
	view.mount(surface)
	var seq := 0
	for grid: Vector2i in [Vector2i(200, 120), Vector2i(94, 76), Vector2i(160, 45), Vector2i(220, 24),
			Vector2i(80, 24), Vector2i(80, 60), Vector2i(100, 36), Vector2i(268, 76), Vector2i(163, 48),
			Vector2i(94, 33), Vector2i(96, 34), Vector2i(120, 40), Vector2i(139, 50), Vector2i(140, 50),
			Vector2i(141, 50), Vector2i(142, 50), Vector2i(8, 3), Vector2i(80, 500)]:
		var cells := []
		cells.resize(grid.x * (grid.y - 1))
		cells.fill({"text":" ", "width":1, "flags":0, "fg":null, "bg":null})
		var sentence := "Read the full line. ".repeat(grid.x).left(grid.x - 4) + " NOW"
		for ch in sentence:
			cells.append({"text":ch, "width":1, "flags":3, "fg":null, "bg":null})
		seq += 1
		view.receive({"type":"desk.terminal.grid", "seq":seq, "cols":grid.x, "rows":grid.y, "cells":cells,
			"cursor":{"visible":true, "x":0, "y":grid.y - 1}})
		var glass := surface.material_override as StandardMaterial3D
		var extent := Vector2(glass.uv1_scale.x, glass.uv1_scale.y) * Vector2(view.size)
		var start := Vector2(glass.uv1_offset.x, glass.uv1_offset.y) * Vector2(view.size)
		var window := view.monitor.window
		var line := view.source(Rect2i(0, grid.y - 1, grid.x, 1))
		var left := (line.position.x - start.x) / extent.x
		var right := (start.x + extent.x - line.end.x) / extent.x
		check(window.size.x == grid.x and window.end == grid, "%s includes column one through the final W" % grid)
		check(left > 0.01 and right > 0.01 and absf(left - right) < 0.001, "%s centers the padded line: %s" % [grid, Vector2(left, right)])
		var pitch := view.cell_size.y / extent.y
		var coverage := line.size.x / extent.x
		if grid.x <= 141:
			var pixels := 2700 * view.cell_size.x / extent.x
			check(is_equal_approx(pitch, 1.0 / 41) and absf(pixels - 18.52) < 0.01,
				"%s uses a 41-row frame on the desk, got %.2f px per column at 2700px" % [grid, pixels])
			if grid.x == 94:
				check(coverage > 0.64 and coverage < 0.65, "%s fills about 64.5%% of the glass" % grid)
			elif grid.x == 80:
				check(coverage > 0.54 and coverage < 0.56, "%s fills about 55%% of the glass" % grid)
			elif grid.x == 120:
				check(coverage > 0.82 and coverage < 0.83, "120 columns fill about 82% of the glass")
		if grid.x >= 140:
			check(coverage > 0.93, "%s fills the glass without cutting off the last glyph" % grid)
		if grid.x == 142:
			check(is_equal_approx(pitch, 1.0 / 42), "first whole-row increase beyond 140 columns")
		if grid.x == 160:
			check(is_equal_approx(pitch, 1.0 / 47) and view.cell_size.x == 15, "retain 160-column pitch and raster")
		if grid.x == 200:
			check(is_equal_approx(pitch, 1.0 / 58) and view.cell_size.x == 11, "retain dense monitor pitch and raster")
		if grid == Vector2i(94, 76):
			check(view.cell_size.x >= 15 and view.size.x <= 4096, "resolve narrow glyphs within a 4K texture, got %s px" % view.cell_size)
		check(view.size.x <= 5120 and view.size.y <= 2880, "%s bounds the full retained texture: %s" % [grid, view.size])
		check(Rect2(Vector2.ZERO, view.size).grow(0.01).encloses(Rect2(start, extent)), "%s samples only retained pixels" % grid)
		check(is_equal_approx(extent.aspect(), 16.0 / 9) and view.cell_size.y == 2 * view.cell_size.x, "undistorted monospace")
		if grid.y * view.cell_size.y > extent.y + 0.01:
			var visible := view.source(window)
			check(is_equal_approx(start.y, visible.position.y) and is_equal_approx(extent.y, visible.size.y), "%s crops whole rows at the prompt" % grid)
		else:
			check(window.size == grid and is_equal_approx(start.y + extent.y / 2, view.source(window).get_center().y), "%s centers all rows" % grid)
	surface.free()
	view.free()


func test_seated_monitor_follows_prompt_in_whole_cells_without_resizing_host() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var view := preload("res://core/terminal/terminal_view.gd").new()
	tree.root.add_child(view)
	var surface := MeshInstance3D.new()
	view.mount(surface)
	var cells := []
	cells.resize(24000)
	cells.fill({"text":"x", "width":1, "flags":0, "fg":null, "bg":null})
	var grid := {"type":"desk.terminal.grid", "seq":1, "cols":200, "rows":120, "cells":cells,
		"cursor":{"visible":true, "x":8, "y":117}}
	view.receive(grid)
	var glass := surface.material_override as StandardMaterial3D
	var start := glass.uv1_offset
	var bottom := view.monitor.window
	check(bottom.end == view.grid_size and bottom.size.y in range(57, 61), "readable width fit at the last row")
	var patch := {"type":"desk.terminal.rows", "seq":2, "rows":[], "cursor":{"visible":true, "x":135, "y":48}}
	view.receive(patch)
	var offset := glass.uv1_offset
	check(offset.x == start.x and offset.y < start.y and view.monitor.window.has_point(Vector2i(135, 48)), "follow the prompt vertically only")
	patch.seq = 3
	patch.cursor.x = 136
	view.receive(patch)
	check(glass.uv1_offset == offset, "typing inside the margin does not jitter")
	patch.seq = 4
	patch.cursor = {"visible":false, "x":199, "y":0}
	view.receive(patch)
	check(glass.uv1_offset == start, "hidden cursor follows the tail from column one")
	view.frame_monitor(-1)
	check(view.monitor.window.size.y > bottom.size.y and view.monitor.window.end == bottom.end, "zoom out shows more history")
	view.frame_monitor(1)
	check(view.monitor.window == bottom and glass.uv1_offset == start, "return to default framing")
	patch.seq = 5
	var blank := []
	blank.resize(200)
	blank.fill({"text":" ", "width":1, "flags":0, "fg":null, "bg":null})
	var rows: Array = patch.rows
	for y in range(9, 120):
		rows.append({"index":y, "cells":blank})
	view.compile_frame(patch)
	view.receive(patch)
	check(view.monitor.window.has_point(Vector2i(199, 8)) and glass.uv1_offset.x == start.x, "follow last ink above patched blank rows")
	grid.merge({"seq":6, "cols":80, "rows":24}, true)
	view.receive(grid)
	check(view.grid_size == Vector2i(80, 24) and glass.albedo_texture == view.get_texture(), "same retained grid after resize")
	surface.free()
	view.free()


func test_focus_and_blur_own_the_monitor() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var session := tree.root.get_node("Session") as SessionState
	var view := session.terminal_view
	var desk := Node3D.new()
	desk.name = "HeroDesk"
	var surface := MeshInstance3D.new()
	surface.name = "monitor_surface"
	var idle := StandardMaterial3D.new()
	surface.material_override = idle
	desk.add_child(surface)
	tree.root.add_child(desk)
	view.mount(surface)
	var late := desk.duplicate()
	tree.root.add_child(late)
	var cell := {"text": "A", "width": 1, "fg": 0x123456, "bg": null, "flags": 275}
	var cells := []
	cells.resize(10000)
	cells.fill(cell)
	var grid := {"v": 1, "type": "desk.terminal.grid", "agent_key": "agent", "seq": 1,
		"cols": 200, "rows": 50, "cells": cells, "cursor": {"visible": true, "x": 2, "y": 1}}
	session.focus("agent")
	session.link.receive(grid)
	check(surface.material_override != idle, "bind focused viewport to HeroDesk")
	check(view.grid_size == Vector2i(200, 50) and view.cell_size.y >= 22, "adopt host geometry")
	check(view.cell_size.x * 200 <= view.size.x and view.cell_size.y * 50 <= view.size.y, "letterbox")
	var patch := {"v": 1, "type": "desk.terminal.rows", "agent_key": "agent", "seq": 2,
		"rows": [{"index": 2, "cells": cells.slice(0, 200)}], "cursor": {"x": 5, "y": 2}}
	session.link.receive(patch)
	check(str(view.cursor.x) == "5", "dirty rows carry cursor")
	session.link.receive(grid)
	check(str(view.cursor.x) == "5", "ignore older grid")
	var selections: Array[String] = []
	session.focus_changed.connect(func(key: String) -> void: selections.append(key), CONNECT_ONE_SHOT)
	session.link.receive({"v": 1, "type": "desk.terminal.status", "agent_key": "agent", "next_agent_key": "other", "message": "Session changed"})
	check(session.focused_agent_key.is_empty() and view.grid_size == Vector2i.ZERO, "clear on switch")
	check(selections == [""], "host rebind only revokes, never selects or shares seen")
	grid.agent_key = "other"
	session.link.receive(grid)
	check(view.grid_size == Vector2i.ZERO, "drop unselected grid")
	var second := late.get_node("monitor_surface") as MeshInstance3D
	late.name = "HeroDesk"
	view.mount(second)
	session.focus("other")
	session.link.receive(grid)
	check(surface.material_override == idle and second.material_override != idle, "only one monitor holds the live texture")
	session.notification(MainLoop.NOTIFICATION_APPLICATION_FOCUS_OUT)
	patch.agent_key = "other"
	session.link.receive(patch)
	check(session.focused_agent_key == "other" and surface.material_override == idle, "blur leaves the selected watch live")
	check(view.grid_size == Vector2i(200, 50) and str(view.cursor.get("x")) == "5", "paint an incremental frame while blurred")
	check(second.material_override != idle, "selected glass remains live")
	session.depart()
	check(second.material_override == idle and view.grid_size == Vector2i.ZERO, "explicit departure restores idle glass")
	late.free()
	desk.free()


func test_compact_runs_compile_and_render_identically_to_cells() -> void:
	const View = preload("res://core/terminal/terminal_view.gd")
	const Link = preload("res://core/link/link.gd")
	const DARK := {"fg":0xcdd6f4, "bg":0x1e1e2e, "cursor":0xcdd6f4}
	var cells := [
		{"text":"星", "width":2, "fg":0x123456, "bg":null, "flags":275},
		{"text":"", "width":0, "fg":null, "bg":null, "flags":0},
		{"text":"A", "width":1, "fg":0x123456, "bg":null, "flags":275},
		{"text":" ", "width":1, "fg":null, "bg":null, "flags":0},
		{"text":" ", "width":1, "fg":null, "bg":0x304050, "flags":0},
		{"text":"B", "width":1, "fg":null, "bg":0x304050, "flags":4},
		{"text":"e\u0301", "width":1, "fg":null, "bg":null, "flags":0},
		{"text":"─", "width":1, "fg":0xcdd6f4, "bg":0xe2e5eb, "flags":0},
		{"text":"H", "width":1, "fg":null, "bg":0xe2e5eb, "flags":32},
		{"text":" ", "width":1, "fg":null, "bg":null, "flags":0},
	]
	var runs := [
		[0, "星", 0x123456, null, 275, 2],
		[2, "A", 0x123456, null, 275],
		[4, " ", null, 0x304050],
		[5, "B", null, 0x304050, 4],
		[6, "e\u0301", null, null, 0, 1],
		[7, "─", 0xcdd6f4, 0xe2e5eb],
		[8, "H", null, 0xe2e5eb, 32],
	]
	var from_cells := View.compile_row(cells, Color("cdd6f4"), Color("1e1e2e"), View.Contrast.new())
	var from_runs := View.compile_row_runs(runs, 10, Color("cdd6f4"), Color("1e1e2e"), View.Contrast.new())
	check(from_runs.bg_x == from_cells.bg_x and from_runs.bg_w == from_cells.bg_w and from_runs.bg_c == from_cells.bg_c, "bg runs match")
	check(from_runs.tx_x == from_cells.tx_x and from_runs.tx_s == from_cells.tx_s and from_runs.tx_c == from_cells.tx_c, "tx runs match")
	check(from_runs.tx_f == from_cells.tx_f and from_runs.tx_ascii == from_cells.tx_ascii, "tx flags and ascii match")
	check(from_runs.ul_x == from_cells.ul_x and from_runs.ul_w == from_cells.ul_w and from_runs.ul_c == from_cells.ul_c, "ul runs match")
	check(from_runs.cell_text == from_cells.cell_text and from_runs.cell_width == from_cells.cell_width, "cell text and width match")
	check(from_runs.cell_flags == from_cells.cell_flags and from_runs.has_text == from_cells.has_text, "cell flags and has_text match")
	for x in 10:
		if from_cells.cell_width[x] != 0:
			check(from_runs.cell_fg[x] == from_cells.cell_fg[x] and from_runs.cell_bg[x] == from_cells.cell_bg[x],
				"cell color at col %d matches" % x)

	var tree := Engine.get_main_loop() as SceneTree
	var view := View.new()
	tree.root.add_child(view)
	var grid := {"v":1, "type":"desk.terminal.grid", "seq":1, "cols":10, "rows":2,
		"runs":[runs, []], "defaults":DARK, "cursor":{"visible":true, "x":0, "y":0, "style":"block"}}
	Link._prepare_frame(grid)
	check(grid.has("_compiled_grid") and grid.has("_foley_grid"), "fast path compiles and hashes compact grid")
	view.receive(grid)
	var c0: Dictionary = view._lines[0].cells[0]
	var c1: Dictionary = view._lines[0].cells[1]
	var c6: Dictionary = view._lines[0].cells[6]
	var r1c0: Dictionary = view._lines[1].cells[0]
	check(str(c0.text) == "星" and str(c0.width) == "2" and str(c1.width) == "0", "Line.cells preserves wide grapheme")
	check(str(c6.text) == "e\u0301" and str(r1c0.text) == "" and str(r1c0.width) == "1", "Line.cells preserves grapheme and blanks")
	var patch := {"v":1, "type":"desk.terminal.rows", "seq":2, "cols":10,
		"rows":[{"index":1, "runs":[[2, "hello"]]}], "defaults":DARK, "cursor":{"visible":true, "x":7, "y":1}}
	Link._prepare_frame(patch)
	check(patch.has("_compiled_rows") and patch.has("_foley_rows"), "fast path compiles and hashes compact patch")
	view.receive(patch)
	check(view._lines[1].data.tx_s == PackedStringArray(["hello"]) and view._lines[1].data.tx_x == PackedInt32Array([2]), "compact patch updates row")
	view.free()


func test_exact_mono_batched_alignment_across_all_cell_widths() -> void:
	const View = preload("res://core/terminal/terminal_view.gd")
	var tree := Engine.get_main_loop() as SceneTree
	var view := View.new()
	tree.root.add_child(view)
	var seq := 0
	for grid: Vector2i in [Vector2i(200, 120), Vector2i(160, 45), Vector2i(140, 50), Vector2i(94, 76), Vector2i(80, 24), Vector2i(268, 76)]:
		seq += 1
		var rows_runs: Array = []
		rows_runs.resize(grid.y)
		rows_runs.fill([])
		rows_runs[0] = [[0, "A".repeat(grid.x)]]
		view.receive({"v":1, "type":"desk.terminal.grid", "seq":seq, "cols":grid.x, "rows":grid.y,
			"runs":rows_runs, "cursor":{"visible":false}})
		check(view._pen.exact_mono, "%s (cell %dpx) uses batched ASCII run drawing" % [grid, view.cell_size.x])
		check(view._pen.mono_adv > 0.0 and absf(view._pen.mono_adv * view._pen.mono_scale - float(view.cell_size.x)) < 0.05,
			"%s scaled advance matches cell width %.2f" % [grid, float(view.cell_size.x)])
		check(is_equal_approx(view._fonts[1].variation_transform.y.x, -0.2), "%s keeps italic slant" % grid)
	view.free()


func test_stationary_cursor_does_not_trigger_extra_redraws() -> void:
	const View = preload("res://core/terminal/terminal_view.gd")
	var tree := Engine.get_main_loop() as SceneTree
	var view := View.new()
	tree.root.add_child(view)
	view.receive({"v":1, "type":"desk.terminal.grid", "seq":1, "cols":20, "rows":4,
		"runs":[[], [], [], [[0, "> "]]], "cursor":{"visible":true, "x":2, "y":3, "style":"block"}})
	var cursor_line := view._lines[3]
	var top_line := view._lines[0]
	var before_cursor := cursor_line.redraws
	var before_top := top_line.redraws
	# Patch row 0 while cursor stays stationary on row 3.
	view.receive({"v":1, "type":"desk.terminal.rows", "seq":2, "cols":20,
		"rows":[{"index":0, "runs":[[0, "status"]]}], "cursor":{"visible":true, "x":2, "y":3, "style":"block"}})
	check(top_line.redraws == before_top + 1, "patched row redraws once")
	check(cursor_line.redraws == before_cursor, "stationary cursor row does not redraw")
	# Move cursor horizontally on row 3 while also patching row 3 (typing echo).
	view.receive({"v":1, "type":"desk.terminal.rows", "seq":3, "cols":20,
		"rows":[{"index":3, "runs":[[0, "> a"]]}], "cursor":{"visible":true, "x":3, "y":3, "style":"block"}})
	check(cursor_line.redraws == before_cursor + 1, "typing row redraws once, not twice")
	# Move cursor vertically to row 2 without patching cells.
	var row2_before := view._lines[2].redraws
	view.receive({"v":1, "type":"desk.terminal.rows", "seq":4, "cols":20,
		"rows":[], "cursor":{"visible":true, "x":0, "y":2, "style":"block"}})
	check(cursor_line.redraws == before_cursor + 2 and cursor_line.caret.is_empty(), "old cursor row clears once")
	var row2_caret_y: int = view._lines[2].caret.get("y", -1)
	check(view._lines[2].redraws == row2_before + 1 and row2_caret_y == 2, "new cursor row draws once")
	# Hide cursor, then patch row 0 again.
	view.receive({"v":1, "type":"desk.terminal.rows", "seq":5, "cols":20,
		"rows":[], "cursor":{"visible":false, "x":0, "y":2, "style":"block"}})
	check(view._lines[2].redraws == row2_before + 2 and view._lines[2].caret.is_empty(), "hiding cursor clears once")
	view.receive({"v":1, "type":"desk.terminal.rows", "seq":6, "cols":20,
		"rows":[{"index":0, "runs":[[0, "done"]]}], "cursor":{"visible":false, "x":1, "y":1, "style":"block"}})
	check(view._lines[2].redraws == row2_before + 2, "hidden cursor stays quiet")
	view.free()


func _text_grid(seq: int, rows: int, text: String) -> Dictionary:
	var runs := []
	for y in rows:
		runs.append([[0, "%s %d" % [text, y]]])
	return {"v":1, "type":"desk.terminal.grid", "seq":seq, "cols":20, "rows":rows, "runs":runs,
		"cursor":{"visible":true, "x":0, "y":rows - 1}}


func test_image_cache_follows_placement_snapshots_and_status() -> void:
	var session := SessionState.new()
	var view := session.terminal_view
	var image := Image.create_empty(10, 20, false, Image.FORMAT_RGBA8)
	session.link.terminal_image.emit(42, image)
	session.link.terminal_image.emit(43, image)
	var grid := _text_grid(1, 5, "test")
	grid.images = [[42, 2, 0, 0, 0, 1, 1, 0, 0, 10, 20], [42], [42, 3, 0, 0, 0, 1, 1, 0, 0, 10, 20]]
	view.receive(grid)
	check(view._placements.size() == 1 and view._image_textures.keys() == [42], "grid retains only referenced uploads")
	view.receive({"type":"desk.terminal.rows", "seq":2, "rows":[]})
	check(view._placements.size() == 1, "omitted images keep placements")
	view.receive({"type":"desk.terminal.rows", "seq":3, "rows":[], "images":[]})
	check(view._placements.is_empty() and view._image_textures.is_empty(), "clear patch prunes textures")
	grid.seq = 4
	view.receive(grid)
	view.render_target_update_mode = SubViewport.UPDATE_DISABLED
	view.receive_image(42, image)
	check(view.render_target_update_mode == SubViewport.UPDATE_ONCE, "late pixels repaint a visible placement")
	view.receive(_text_grid(5, 5, "test"))
	check(view._placements.is_empty() and view._image_textures.is_empty(), "grid without images resets placements")
	view.receive_image(43, image)
	view.receive({"type":"desk.terminal.rows", "seq":6, "rows":[], "images":[[43, 1, -1, 0, 0, 1, 1, 0, 0, 10, 20]]})
	view.receive({"type":"desk.terminal.status", "message":"Disconnected"})
	check(view._placements.is_empty() and view._image_textures.is_empty(), "notice replaces image layers")
	session.free()


func test_grid_frames_reuse_line_nodes_and_free_only_excess_rows() -> void:
	const View = preload("res://core/terminal/terminal_view.gd")
	var tree := Engine.get_main_loop() as SceneTree
	var view := View.new()
	tree.root.add_child(view)
	view.receive(_text_grid(1, 6, "first"))
	var original: Array[View.Line] = view._lines.duplicate()
	view.receive(_text_grid(2, 6, "second"))
	var same := true
	for y in 6:
		if view._lines[y] != original[y]:
			same = false
	check(same, "same-size grid reuses every Line node")
	var caret_y: int = view._lines[5].caret.get("y", -1)
	check(view._lines[0].data.tx_s[0] == "second" and caret_y == 5,
		"reused rows take the new content and caret")
	check(view._lines[4].caret.is_empty(), "reused rows drop stale carets")
	view.receive(_text_grid(3, 9, "taller"))
	check(view._lines.size() == 9 and view._lines[0] == original[0] and view._lines[5] == original[5],
		"taller grid keeps existing rows and allocates only the extras")
	var last_y: int = view._lines[8].caret.get("y", -1)
	check(view._lines[5].caret.is_empty() and last_y == 8, "caret moves to the new last row")
	var extra: Node = view._lines[8]
	view.receive(_text_grid(4, 3, "shorter"))
	check(view._lines.size() == 3 and view._lines[2] == original[2], "shorter grid keeps leading rows")
	var freed_original: Node = original[5]
	check(not is_instance_valid(extra) and not is_instance_valid(freed_original), "shorter grid frees excess rows")
	var children := 0
	for child in view.get_children():
		if child is View.Line:
			children += 1
	check(children == 3, "only live rows stay in the viewport: %d" % children)
	view.clear()
	check(view._lines.is_empty(), "clear still frees all rows")
	view.free()


func test_file_links_carry_their_type_and_malformed_links_are_dropped() -> void:
	const View = preload("res://core/terminal/terminal_view.gd")
	for path: String in ["/a/b.png", "~/a b.png", "C:/a.png", "C:\\a.png", "a.png", "./a.png", "docs/a b.png", "[id]/a.ts"]:
		check(View.safe_path(path), "allows path: %s" % path)
	for bad: String in ["", "/", "~/", "~", "../a.png", "docs/../a.png", "docs/..", "~a.png", "a\\b.png", "//nas/a.png", "https://a.example/b.png",
			"file:///a.png", "/a\n.png", "a\n.png", "/a\u0085.png", "/" + "a".repeat(2048), "a".repeat(2049)]:
		check(not View.safe_path(bad), "rejects path: %s" % bad)
	var ok := "https://a.example"
	check(View._parse_row_links([[0, 2, ok], [2, 9, "/a.png", "file"]], 5)
		== [{"start":0, "end":2, "url":ok}, {"start":2, "end":5, "path":"/a.png"}], "a file target is never a URL")
	for bad: Variant in [null, "x", {}, 3, [null], [[]], [[0, 2]], [["0", 2, ok]], [[0, null, ok]], [[0, 2, 7]], [[-1, 2, ok]], [[2, 2, ok]],
			[[5, 6, ok]], [[0, 2, "/a.png"]], [[0, 2, ok, "file"]], [[0, 2, ok, "folder"]], [[0, 2, "/a.png", "folder"]],
			[[0, 2, "/a.png", 1]], [[0, 2, "/a.png", "file", 0]], [[0, 2, "/a.png", "file", "1"]], [[0, 2, "/a.png", "file", 1, 2]],
			[[0, 2, ok, "folder", 1]]]:
		check(View._parse_row_links(bad, 5).is_empty(), "drops malformed links: %s" % [bad])

	var tree := Engine.get_main_loop() as SceneTree
	var view := View.new()
	tree.root.add_child(view)
	var path := "/srv/garden/renders/dusk.png"
	view.receive({"v":1, "type":"desk.terminal.grid", "seq":1, "cols":8, "rows":5, "runs":[[], [], [], [], []], "links":[
		[[0, 8, path, "file"]], [[0, 8, path, "file"]], [[0, 8, path, "file"]], [[0, 4, path, "file"]], [[0, 8, ok]]],
		"cursor":{"visible":false}})
	for row in 4:
		var link := view.link_at(Vector2i(1, row))
		var spans: Array = link.get("spans", [])
		check(str(link.get("path")) == path and not link.has("url") and spans.size() == 4, "row %d finds the whole wrapped path" % row)
	var spans: Array = view.link_at(Vector2i(0, 4)).get("spans", [])
	check(spans.size() == 1, "a full row above with another target is not part of the link")
	check(View._parse_row_links([[0, 2, "a.ts", "file", 12.0]], 5) == [{"start":0, "end":2, "path":"a.ts", "line":12}], "a file keeps its line")
	view.receive({"v":1, "type":"desk.terminal.grid", "seq":2, "cols":8, "rows":3, "runs":[[], [], []], "links":[
		[[0, 8, path, "file", 3]], [[0, 8, path, "file", 3]], [[0, 8, path, "file", 4]]], "cursor":{"visible":false}})
	var first := view.link_at(Vector2i(0, 0))
	var joined: Array = first.get("spans", [])
	var line: int = first.get("line", 0)
	check(line == 3 and joined.size() == 2, "only the same path and line are one link: %s" % [first])
	line = view.link_at(Vector2i(0, 2)).get("line", 0)
	check(line == 4, "the other line is its own link")
	view.free()


func test_terminal_view_links_safe_url_wrapping_patches_and_clear() -> void:
	const View = preload("res://core/terminal/terminal_view.gd")
	const Link = preload("res://core/link/link.gd")
	check(View.safe_url("https://example.com/a?b=1#c"), "allows https URL")
	check(View.safe_url("http://localhost:8080/test"), "allows http URL")
	for bad: String in [
		"",
		"javascript:alert(1)",
		"file:///etc/passwd",
		"data:text/html,hi",
		"ftp://example.com",
		"https://",
		"https:///empty-host",
		"https://example.com/has space",
		"https://example.com/\nctrl",
		"https://example.com/\u007f",
		"https://example.com/" + "a".repeat(2040),
	]:
		check(not View.safe_url(bad), "rejects unsafe url: %s" % bad)

	var tree := Engine.get_main_loop() as SceneTree
	var view := View.new()
	tree.root.add_child(view)
	var wrapped_url := "https://example.com/wrapped/path"
	var grid := {"v":1, "type":"desk.terminal.grid", "seq":1, "cols":20, "rows":5,
		"runs":[
			[[4, "https://example."]],
			[[0, "com/wrapped/path"]],
			[[2, "same"]],
			[[2, "same"]],
			[[0, "bad"]],
		],
		"links":[
			[[4, 20, wrapped_url]],
			[[0, 16, wrapped_url]],
			[[2, 6, "https://dup.example"]],
			[[2, 6, "https://dup.example"]],
			[[0, 3, "javascript:alert(1)"]],
		],
		"cursor":{"visible":false}}
	Link._prepare_frame(grid)
	view.receive(grid)
	# Simulate async worker disposal clearing the original dictionary.
	grid.clear()

	check(view.link_at(Vector2i(-1, 0)).is_empty(), "negative col returns empty")
	check(view.link_at(Vector2i(0, 0)).is_empty(), "non-link cell returns empty")
	check(view.link_at(Vector2i(0, 4)).is_empty(), "unsafe scheme link filtered out")

	var hit_top := view.link_at(Vector2i(6, 0))
	var hit_bottom := view.link_at(Vector2i(4, 1))
	check(str(hit_top.get("url", "")) == wrapped_url, "top segment resolves wrapped URL")
	check(hit_top == hit_bottom, "hovering either wrapped segment returns identical grouped spans")
	var spans: Array = hit_top.get("spans", [])
	check(spans.size() == 2, "wrapped link spans two rows: %s" % [spans])
	var s0: Dictionary = spans[0]
	var s1: Dictionary = spans[1]
	check(s0 == {"row":0, "start":4, "end":20} and s1 == {"row":1, "start":0, "end":16},
		"wrapped spans cover both rows: %s" % [spans])

	var dup := view.link_at(Vector2i(3, 2))
	var dup_spans: Array = dup.get("spans", [])
	check(str(dup.get("url", "")) == "https://dup.example" and dup_spans.size() == 1,
		"non-wrapping identical URLs on adjacent rows are not merged")

	# Patch row 1 to remove link, patch row 4 to add safe link; row 2 untouched.
	var patch := {"v":1, "type":"desk.terminal.rows", "seq":2, "cols":20,
		"rows":[
			{"index":1, "runs":[[0, "cleared"]]},
			{"index":4, "runs":[[0, "ok"]], "links":[[0, 2, "https://added.example"]]},
		],
		"cursor":{"visible":false}}
	Link._prepare_frame(patch)
	view.receive(patch)
	patch.clear()
	check(view.link_at(Vector2i(4, 1)).is_empty(), "omitting links on patched row clears old links")
	var shortened := view.link_at(Vector2i(6, 0))
	var shortened_spans: Array = shortened.get("spans", [])
	check(shortened_spans.size() == 1, "row 0 no longer groups with cleared row 1")
	check(str(view.link_at(Vector2i(1, 4)).get("url", "")) == "https://added.example", "patched row adds safe link")
	check(str(view.link_at(Vector2i(3, 2)).get("url", "")) == "https://dup.example", "unpatched row keeps links")

	view.clear()
	check(view.link_at(Vector2i(6, 0)).is_empty() and view.link_at(Vector2i(1, 4)).is_empty(), "clear empties links")
	view.free()
