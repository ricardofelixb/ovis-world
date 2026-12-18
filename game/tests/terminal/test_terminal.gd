extends "res://tests/case.gd"

const SessionState = preload("res://core/session.gd")


func test_reconnect_does_not_restore_a_distant_or_reassigned_desk() -> void:
	for distant: bool in [true, false]:
		var session := SessionState.new()
		session.focus("selected")
		session.link.state = SessionState.Link.State.RECONNECTING
		if distant:
			session.desk_in_range = func() -> bool: return false
		else:
			session.desk_agent_key = "replacement"
		# No transport is attached: a fresh welcome must not send any focus here.
		session.link.receive({"v": 1, "type": "welcome", "major": 1, "protocol": "ovis-world-ipc"})
		check(session.focused_agent_key.is_empty(), "do not restore stale focus on welcome")
		session.free()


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
	var extent := Vector2(glass.uv1_scale.x, glass.uv1_scale.y) * Vector2(view.size)
	var start := Vector2(glass.uv1_offset.x, glass.uv1_offset.y) * Vector2(view.size)
	var origin := ((view.size - view.cell_size * view.grid_size) * 0.5).floor()
	check((extent / Vector2(view.cell_size)).is_equal_approx(Vector2(128, 36)), "readable physical monitor")
	check(((start - origin) / Vector2(view.cell_size)).is_equal_approx(Vector2(0, 84)), "prompt and last row")
	var patch := {"type":"desk.terminal.rows", "seq":2, "rows":[], "cursor":{"visible":true, "x":135, "y":48}}
	view.receive(patch)
	var offset := glass.uv1_offset
	check(offset.x > 0.3 and offset.y < 0.4, "follow the cursor across both axes")
	patch.seq = 3
	patch.cursor.x = 136
	view.receive(patch)
	check(glass.uv1_offset == offset, "typing inside the margin does not jitter")
	patch.seq = 4
	patch.cursor = {"visible":false, "x":199, "y":0}
	view.receive(patch)
	check((Vector2(glass.uv1_offset.x, glass.uv1_offset.y) * Vector2(view.size)).is_equal_approx(start), "hidden cursor follows the tail from column one")
	grid.merge({"seq":5, "cols":268, "rows":76, "cursor":{"visible":false}}, true)
	cells.fill({"text":" ", "width":1, "flags":0, "fg":null, "bg":null})
	cells[8 * 268] = {"text":">", "width":1, "flags":0, "fg":null, "bg":null}
	view.receive(grid)
	check(glass.uv1_offset.y < 0.1, "keep a hidden prompt above blank rows in view")
	grid.merge({"seq":6, "cols":80, "rows":24}, true)
	view.receive(grid)
	check(glass.uv1_scale.is_equal_approx(Vector3.ONE) and glass.uv1_offset == Vector3.ZERO, "fit a small grid without stretching")
	check(view.grid_size == Vector2i(80, 24) and glass.albedo_texture == view.get_texture(), "same retained grid after resize")
	surface.free()
	view.free()


func test_narrow_and_shallow_grids_fill_the_panel_with_whole_prompt_cells() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var view := preload("res://core/terminal/terminal_view.gd").new()
	tree.root.add_child(view)
	var surface := MeshInstance3D.new()
	view.mount(surface)
	var seq := 0
	for grid: Vector2i in [Vector2i(80, 60), Vector2i(100, 36), Vector2i(220, 24), Vector2i(80, 24)]:
		var cells := []
		cells.resize(grid.x * grid.y)
		cells.fill({"text":"x", "width":1, "flags":0, "fg":null, "bg":null})
		seq += 1
		view.receive({"type":"desk.terminal.grid", "seq":seq, "cols":grid.x, "rows":grid.y, "cells":cells,
			"cursor":{"visible":true, "x":grid.x - 1, "y":grid.y - 1}})
		var glass := surface.material_override as StandardMaterial3D
		var extent := Vector2(glass.uv1_scale.x, glass.uv1_scale.y) * Vector2(view.size)
		var start := Vector2(glass.uv1_offset.x, glass.uv1_offset.y) * Vector2(view.size)
		var window := view.monitor.window
		var visible := view.source(window)
		var fill := visible.size / extent
		check(fill.x > 0.93 and fill.y > 0.93, "%s fills both panel axes: %s" % [grid, fill])
		check(is_equal_approx(extent.aspect(), 16.0 / 9), "monospace aspect")
		check(window.end == grid and window.size.x <= 128 and window.size.y <= 36, "include the last prompt cell")
		for axis in 2:
			if window.size[axis] < grid[axis]:
				check(is_equal_approx(start[axis], visible.position[axis]) and is_equal_approx(extent[axis], visible.size[axis]), "crop only on whole cells")
		if grid == Vector2i(80, 24):
			check(window.size == grid, "keep an ordinary terminal intact")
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
	check(session.focused_agent_key == "other" and view.grid_size == Vector2i.ZERO, "clear on switch")
	check(selections.is_empty(), "host rebind is not explicit focus or permission to share seen")
	grid.agent_key = "other"
	session.link.receive(grid)
	var second := MeshInstance3D.new()
	view.mount(second)
	check(surface.material_override == idle and second.material_override != null, "only one monitor holds the live texture")
	session.notification(MainLoop.NOTIFICATION_APPLICATION_FOCUS_OUT)
	session.link.receive(grid)
	check(session.focused_agent_key == "" and surface.material_override == idle, "restore idle glass on blur")
	check(view.grid_size == Vector2i.ZERO and view.cursor.is_empty(), "drop late content")
	second.free()
	desk.free()
