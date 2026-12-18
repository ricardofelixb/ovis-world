extends "res://tests/case.gd"

const SessionState = preload("res://core/session.gd")


func test_reconnect_does_not_restore_a_distant_or_reassigned_desk() -> void:
	for distant: bool in [true, false]:
		var session := SessionState.new()
		(Engine.get_main_loop() as SceneTree).root.add_child(session)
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
