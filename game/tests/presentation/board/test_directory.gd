extends "res://tests/case.gd"

const Board = preload("res://core/presentation/operations_board.gd")


func _update(board: Board, rows: Dictionary, machines := {}, stale := false, now := 0) -> void:
	var seating := preload("res://core/presentation/seating.gd").new()
	seating.reconcile(rows)
	board.update(rows, machines, seating, stale, now)


func _visible_text(board: Board) -> PackedStringArray:
	var text := PackedStringArray()
	for label: Label3D in board.find_children("*", "Label3D", true, false):
		if label.is_visible_in_tree():
			text.append(label.text)
	return text


func _press(view: Viewport, code: Key) -> void:
	var event := InputEventKey.new()
	event.keycode = code
	event.pressed = true
	view.push_input(event)


func _click(camera: Camera3D, point: Vector3) -> void:
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.position = camera.unproject_position(point)
	click.pressed = true
	camera.get_viewport().push_input(click, true)


func test_directory_and_gaze_use_only_safe_live_names() -> void:
	var board := Board.new()
	(Engine.get_main_loop() as SceneTree).root.add_child(board)
	var row := {"key":"term:m:p", "paneId":"p", "terminalId":"term-p", "workspaceId":"w", "machineId":"m",
		"agentKind":"agy", "label":"Terminal", "paneName":"Fix terminal and lighting pop", "attention":"idle"}
	_update(board, {row.key:row})
	check(Board.agent_label(row) == "Fix terminal and lighting pop" and "FIX TERMINAL AND LIGHTING POP" in _visible_text(board), "directory agrees with gaze without cutting medium pane names")
	check("MACHINE / WORKSPACE" in _visible_text(board), "missing machine name never falls back to its ID")
	row.workspaceLabel = row.workspaceId
	_update(board, {row.key:row}, {"m":{"name":"m"}})
	check("MACHINE / WORKSPACE" in _visible_text(board), "reject identity labels on both sides of the source")
	row.label = row.paneName
	_update(board, {row.key:row}, {}, true)
	check("AGY" in _visible_text(board), "a stale confirmed label cannot restore the pane name")
	for unsafe: Variant in [null, 42, "", "  ", "x\ny", "x\u202ey", "/private", "C:\\dir", "KEY=value", "term:m:p", "term-p", "p", "m", "w"]:
		row.paneName = unsafe
		row.label = unsafe
		check(Board.agent_label(row) == "agy", "validate both fields before fitting")
	board.free()


func test_directory_selects_rows_turns_pages_and_chooses_live_agents() -> void:
	var view := (Engine.get_main_loop() as SceneTree).root
	var board := Board.new()
	view.add_child(board)
	var camera := Camera3D.new()
	camera.position.z = 2
	view.add_child(camera)
	camera.make_current()
	var flips: Array[int] = []
	var chosen: Array[String] = []
	board.flipped.connect(func() -> void: flips.append(1))
	board.chosen.connect(func(key: String) -> void: chosen.append(key))
	var rows := {}
	var places := {}
	for i in 27:
		var key := "crew%02d" % i
		rows[key] = {"label":key, "attention":"idle"}
		places[key] = Vector2i(1 + floori(i / 12.0), 1 + i % 12)
	board.set_directory(places)
	_update(board, rows)
	check(not "CALL" in " ".join(_visible_text(board)), "no call prompt")
	for page in 7:
		var text := _visible_text(board)
		for i in 27:
			check(("CREW%02d" % i in text) == (floori(i / 4.0) == page), "each agent appears once")
		board.turn_page(1)
	check("CREW00" in _visible_text(board), "page turn wraps after a partial page")
	board.turn_page(-1)
	check("CREW26" in _visible_text(board), "reverse page turn wraps to last page")
	board.turn_page(1)
	board.set_focused(true)
	check(board.selected_key() == "crew00", "focus starts at top row of current page")
	_press(view, KEY_DOWN)
	check(board.selected_key() == "crew01", "Down moves selection to next row")
	_press(view, KEY_UP)
	check(board.selected_key() == "crew00", "Up moves selection to previous row")
	_press(view, KEY_UP)
	check(board.selected_key() == "crew26" and "CREW26" in _visible_text(board), "Up wraps to last row on last page")
	_press(view, KEY_PAGEDOWN)
	check(board.selected_key() == "crew00" and "CREW00" in _visible_text(board), "PageDown wraps back to first page")
	_press(view, KEY_RIGHT)
	check(board.selected_key() == "crew04" and "CREW04" in _visible_text(board), "Right turns to next page")
	_press(view, KEY_LEFT)
	check(board.selected_key() == "crew00" and "CREW00" in _visible_text(board), "Left turns to previous page")
	_press(view, KEY_ENTER)
	check(chosen == ["crew00"], "Enter chooses the selected seated agent")
	var echo_enter := InputEventKey.new()
	echo_enter.keycode = KEY_ENTER
	echo_enter.pressed = true
	echo_enter.echo = true
	view.push_input(echo_enter)
	check(chosen == ["crew00"], "held Enter echo does not trigger again")
	_click(camera, Vector3(0, board._leaves[1].position.y, 0))
	check(chosen == ["crew00", "crew01"] and board.selected_key() == "crew01", "row click selects and chooses that agent")
	_click(camera, Vector3(0.91, 0.44, 0))
	check("CREW04" in _visible_text(board) and chosen.size() == 2, "next page button turns page without choosing")
	_click(camera, Vector3(0.45, 0.44, 0))
	check("CREW00" in _visible_text(board) and chosen.size() == 2, "previous page button turns page without choosing")
	board.accepts_input = func(_event: InputEvent) -> bool: return false
	_click(camera, Vector3(0, board._leaves[0].position.y, 0))
	_press(view, KEY_ENTER)
	check(chosen.size() == 2, "respect desktop input ownership")
	board.accepts_input = Callable()
	var stale_events: Array[String] = []
	board.hovered.connect(func() -> void: stale_events.append("hover"))
	board.paged.connect(func() -> void: stale_events.append("page"))
	_update(board, rows, {}, true)
	var stale_cursor := board._cursor
	board.move(1)
	board.turn_page(1)
	check(board._cursor == stale_cursor and stale_events.is_empty(), "stale board ignores arrow movement and paging")
	board.set_directory({})
	_update(board, {"solo":rows.crew00})
	board.activate()
	check(chosen.size() == 2 and "CREW00" in _visible_text(board), "an empty location map refuses activation")
	_update(board, {})
	board.activate()
	check(not board.visible and not board.has_signal("called"), "empty board stays hidden without legacy called signal")
	check(flips.is_empty(), "browsing and choosing never trigger live split-flap audio")
	camera.free()
	board.free()


func test_directory_groups_helpers_and_keeps_off_page_activity() -> void:
	var board := Board.new()
	(Engine.get_main_loop() as SceneTree).root.add_child(board)
	var flips: Array[int] = []
	board.flipped.connect(func() -> void: flips.append(1))
	var machines := {"m":{"name":"Lunar"}, "r":{"name":"Remote"}}
	var rows := {
		"helper":{"label":"Atlas", "machineId":"m", "workspaceId":"opaque-1", "workspaceLabel":"lab", "parentKey":"lead", "attention":"working"},
		"lead":{"label":"Atlas Observatory Deep Sky Survey Operations Team 42", "machineId":"m", "workspaceId":"opaque-2", "workspaceLabel":"ops", "attention":"waiting"},
		"ask":{"label":"Beryl", "machineId":"r", "workspaceId":"opaque-3", "workspaceLabel":"sky", "attention":"idle", "pendingPrompt":true, "needsYou":true},
		"stop":{"label":"Luna", "machineId":"r", "workspaceId":"opaque-4", "workspaceLabel":"   ", "attention":"blocked", "needsYou":true},
	}
	var places := {"helper":Vector2i(1, 2), "lead":Vector2i(1, 2), "ask":Vector2i(1, 3), "stop":Vector2i(1, 4)}
	for n in 23:
		var key := "crew%d" % n
		rows[key] = {"label":key, "attention":"idle", "machineId":"r", "workspaceId":"opaque-5"}
		places[key] = Vector2i(2 + floori(n / 12.0), 1 + n % 12)
	rows.crew22.attention = "done"
	rows.crew22.changedAt = 1000
	board.set_directory(places)
	_update(board, rows, machines, false, 121000)
	var text := _visible_text(board)
	check(text.count("F01  D02") == 1 and "HELPERS 1/1" in text, "one address with working and total helpers")
	check("LUNAR / LAB" not in text and "LUNAR / OPS" in text and "REMOTE / SKY" in text, "only lead workspaces")
	check("REMOTE / WORKSPACE" in text and not "OPAQUE" in " ".join(text), "blank project labels never reveal workspace IDs")
	check("WAITING" in text and "APPROVAL" in text and "BLOCKED" in text, "distinct reasons for attention")
	check("NEED YOU 2" in text and "1 HELPER AT WORK" in text and "CREW22 SHIPPED 2M" in text, "global activity on the first page")
	check("ATLAS" in " ".join(text) and "…" in " ".join(text) and "42" in " ".join(text), "long names retain a distinguishing suffix")
	board.reduced = true
	rows.lead.attention = "working"
	for tick in 3:
		board.set_directory(places)
		_update(board, rows, machines, false, 121000 + tick * 60000)
	check(flips == [1], "only one real status change, not repeated flips for ages or elision")
	board.turn_page(-1)
	_update(board, rows, machines, false, 301000)
	text = _visible_text(board)
	check("F03  D11" in text and "CREW22" in text and "DONE" in text, "heartbeat preserves the partial last page")
	check("REMOTE / WORKSPACE" in text and not "OPAQUE" in " ".join(text), "missing project labels use the safe fallback")
	check("1 HELPER AT WORK" in text, "off-page helpers remain visible")
	rows.crew22.attention = "idle"
	_update(board, rows, machines, true, 306000)
	text = _visible_text(board)
	check("RECONNECTING" in text and "LAST KNOWN STATUS" in text and not "1 HELPER AT WORK" in text, "stale suppresses live activity")
	check(flips == [1], "stale changes are silent")
	board.free()


func test_live_teams_sort_by_request_then_work_then_address_and_key() -> void:
	var board := Board.new()
	(Engine.get_main_loop() as SceneTree).root.add_child(board)
	var rows := {
		"idle":{"label":"Fern", "attention":"idle"},
		"rest":{"label":"Ivy", "attention":"idle"},
		"done":{"label":"Luna", "attention":"done"},
		"busy":{"label":"Pearl", "attention":"working"},
		"ask":{"label":"Poppy", "attention":"blocked"},
		"away":{"label":"Fog", "freshness":"away", "attention":"working", "needsYou":true},
		"child":{"parentKey":"rest", "attention":"idle"},
		"nested":{"parentKey":"child", "attention":"working"},
		"worker":{"parentKey":"done", "attention":"working"},
		"prompt":{"parentKey":"done", "attention":"working", "pendingPrompt":true},
		"old":{"parentKey":"idle", "freshness":"stale", "attention":"working", "pendingPrompt":true},
		"lost":{"parentKey":"away", "attention":"working"},
	}
	board.set_directory({"away":Vector2i(1, 1), "idle":Vector2i(1, 2), "rest":Vector2i(1, 4),
		"busy":Vector2i(1, 4), "ask":Vector2i(2, 1), "done":Vector2i(2, 2)})
	_update(board, rows)
	var text := _visible_text(board)
	check(board._keys == ["ask", "done", "busy", "rest", "idle", "away"], "priority, location, then key, not insertion order")
	check("DONE" in text and "HELPERS 1/2 · APPROVAL" in text, "helper approval is distinct from the lead status")
	check("IDLE" in text and "HELPERS 1/2" in text, "nested work promotes a resting lead without changing its status")
	check("NEED YOU 2" in text and "2 HELPERS AT WORK" in text, "pending, unavailable and detached helpers are not working")
	board.turn_page(1)
	text = _visible_text(board)
	check("AWAY" in text and "FERN" in text and "HELPERS 1/1" not in text, "away and resting leads last")
	rows.prompt.pendingPrompt = false
	rows.prompt.attention = "idle"
	rows.child.parentKey = "idle"
	_update(board, rows)
	check(board._keys == ["ask", "idle", "busy", "done", "rest", "away"], "move the whole branch and demote the former team")
	check("IVY" in _visible_text(board) and "SOLO" in _visible_text(board), "reordering keeps the current page")
	rows.erase("rest")
	rows.erase("away")
	_update(board, rows)
	check("FERN" in _visible_text(board) and "‹    01  /  01    ›" in _visible_text(board), "clamp when the last lead page disappears")
	board.free()


func test_only_attached_helper_changes_flip_the_lead() -> void:
	var board := Board.new()
	(Engine.get_main_loop() as SceneTree).root.add_child(board)
	var flips: Array[int] = []
	board.flipped.connect(func() -> void: flips.append(1))
	var rows := {
		"lead":{"machineId":"m", "attention":"idle", "changedAt":1000},
		"child":{"machineId":"m", "parentKey":"lead", "attention":"working"},
		"orphan":{"machineId":"m", "helper":true, "needsYou":true},
		"detached":{"machineId":"m", "parentKey":"orphan", "attention":"working"},
		"missing":{"machineId":"m", "parentKey":"gone", "pendingPrompt":true},
		"remote":{"machineId":"r", "parentKey":"lead", "attention":"working"},
		"loop":{"parentKey":"cycle", "attention":"working"},
		"cycle":{"parentKey":"loop", "attention":"blocked"},
		"broken":{"parentKey":42, "helper":true, "attention":"working"},
	}
	_update(board, rows)
	check(board._keys == ["lead"] and board.header == "NEED YOU 0", "no helper roots or phantom requests")
	check("HELPERS 1/1" in _visible_text(board) and board.news == "1 HELPER AT WORK", "ignore disconnected branches")
	rows.child.attention = "blocked"
	_update(board, rows)
	check("HELPERS 0/1 · BLOCKED" in _visible_text(board) and board.header == "NEED YOU 1", "helper-only block")
	_update(board, rows, {}, false, 121000)
	check("2M" in _visible_text(board) and flips == [1], "age changes silently after the helper flip")
	_update(board, rows, {}, true, 121000)
	check("HELPERS 0/1 · BLOCKED" not in _visible_text(board) and board.news.is_empty(), "no team claims on reconnect")
	_update(board, rows, {}, false, 121000)
	check(flips == [1], "restoring the same snapshot does not announce a change")
	rows.child.attention = "working"
	rows.child.needsYou = true
	_update(board, rows)
	check("HELPERS 0/1 · NEED YOU" in _visible_text(board) and flips == [1, 1], "input requests stop work")
	rows.child.pendingPrompt = true
	rows.other = {"parentKey":"lead", "machineId":"m", "attention":"blocked", "needsYou":true}
	_update(board, rows)
	check(board.header == "NEED YOU 2" and "HELPERS 0/2 · APPROVAL" in _visible_text(board), "count each request once and keep approval visible")
	board.free()
