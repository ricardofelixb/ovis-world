extends "res://tests/acceptance/desktop.gd"


func _key(code: Key, unicode := 0, shift := false, ctrl := false, pressed := true) -> void:
	var event := InputEventKey.new()
	event.physical_keycode = code
	event.keycode = code
	event.unicode = unicode
	event.shift_pressed = shift
	event.ctrl_pressed = ctrl
	event.pressed = pressed
	view.push_input(event, true)


func _tap(code: Key, unicode := 0, shift := false) -> void:
	_key(code, unicode, shift)
	_key(code, 0, false, false, false)


func _text() -> String:
	var result := ""
	for line in session.terminal_view._lines:
		for cell: Dictionary in line.cells:
			# The renderer folds default spaces into empty, one-column cells.
			result += " " if cell.width == 1 and cell.text == "" else str(cell.text)
		result += "\n"
	return result


var selected := "conv:local:orbit"


func _row() -> Dictionary:
	return session.mirror.agents.get(selected, {})


func _wait(label: String, condition: Callable, seconds := 10) -> void:
	var end := Time.get_ticks_msec() + seconds * 1000
	while not condition.call():
		if Time.get_ticks_msec() > end:
			print("TIMEOUT ", label)
			quit(1)
			await process_frame
		await process_frame
	print("STEP ", label)


func _photo(label: String) -> void:
	var out := OS.get_environment("SYNTHETIC_SHOTS")
	if not out or args[0] == "scratch":
		return
	await create_timer(0.45).timeout
	await RenderingServer.frame_post_draw
	assert(view.get_texture().get_image().save_png(out.path_join(label + ".png")) == OK)


func _choose(target: Desktop.Target) -> void:
	assert(target and controls.pointer.targets.has(target))
	controls.pointer.select(null)
	for i in controls.pointer.targets.size():
		_tap(KEY_TAB)
		if controls.pointer.current == target:
			return
	assert(false, "Tab could not reach the requested target")


func _seat() -> void:
	_choose(controls._people[selected])
	_tap(KEY_ENTER)
	# The far side of the Library is over twenty metres from the lift.
	assert(controls.walk.moving)
	await _wait("seated", func() -> bool: return controls.walk.seated, 30)
	await _wait("grant", func() -> bool: return controls.terminal._id != "")
	assert(session.focused_agent_key == selected and selected == session.desk_agent_key and session.terminal_view.grid_size != Vector2i.ZERO)


func _draft() -> void:
	for letter in "WASDv":
		_tap(letter.to_upper().unicode_at(0) as Key, letter.unicode_at(0), letter != "v")
	_tap(KEY_ENTER, 0, true)
	_key(KEY_SPACE, 0, true, true)
	var mic := controls.terminal.mic
	assert(mic.recording and not mic.stream)
	var pcm := FileAccess.get_file_as_bytes(OS.get_environment("QA_WAV"))
	assert(pcm.decode_u32(24) == 16000 and pcm.decode_u16(22) == 1)
	var samples := PackedVector2Array()
	for offset in range(44, pcm.size(), 2):
		samples.append(Vector2.ONE * (pcm.decode_s16(offset) / 32768.0))
	mic.feed(samples, 16000)
	_key(KEY_SPACE, 0, false, false, false)
	await _wait("insert", func() -> bool: return controls.terminal._take == 0, 30)
	assert(controls.terminal.notice.text.begins_with("Inserted"))
	await _wait("draft", func() -> bool: return "WASDv" in _text() and OS.get_environment("QA_TEXT") in _text())
	await create_timer(0.5).timeout


func _speaking() -> bool:
	var card := controls.caption
	return card.visible and card._framed and not card.speaker.queue.is_empty() and card.speaker.queue[0].cursor > 0


func _exercise() -> void:
	var scenario := args[0]
	var terminal := controls.terminal
	var board := loader.binder.board
	assert(board.visible and not board._keys.is_empty())
	if scenario == "unconfirmed-identity":
		selected = "term:local:p1"
	if scenario == "observer":
		assert(controls.walk.go(controls._people[selected].approach))
		while controls.walk.moving:
			await physics_frame
		session.focus(selected)
		await _wait("paint", func() -> bool: return "Observatory ready" in _text())
		assert(terminal._id == "")
		return
	if scenario == "night-shift":
		assert(loader.binder.needs_you == 1 and board._keys.size() == 3 and _row().needsYou)
		await _photo("arrival")
		controls.pointer.select(null)
		controls._aim = null
		controls.walk.eye.look_at(controls._rows.bounds.get_center())
		controls.advance(0.016)
		_tap(KEY_ENTER)
		await _wait("board", func() -> bool: return controls.pointer.active == controls._rows)
		await _photo("board")
		_tap(KEY_ENTER)
		assert(_row().needsYou and session.desk_agent_key.is_empty() and session.focused_agent_key.is_empty())
		_tap(KEY_ESCAPE)
	await _seat()
	await _wait("paint", func() -> bool: return "Observatory ready" in _text())
	match scenario:
		"runtime-move", "session-switch", "reconnect":
			await _wait("revoked", func() -> bool: return terminal._id.is_empty())
			_tap(KEY_V, 118)
			if scenario == "session-switch":
				selected = "conv:local:lunar"
			var recovering := scenario == "reconnect"
			await _wait("live", func() -> bool: return _row().get("freshness") == "live" and _row().get("attention") == ("done" if recovering else "working") and _row().get("paneId") == ("p2" if scenario == "runtime-move" else "p1"), 60)
			assert(not controls.walk.seated and session.focused_agent_key.is_empty() and _text().is_empty())
			# A replacement must be selected again. Watch without requesting drive.
			session.focus(selected)
			await _wait("recovered" if recovering else "replacement", func() -> bool: return "Observatory ready" in _text())
			assert(terminal._id.is_empty())
			_tap(KEY_W, 119)
		"unconfirmed-identity", "prompt-card":
			if scenario == "prompt-card":
				assert(_row().attention == "blocked" and loader.binder.needs_you == 1)
				_key(KEY_SPACE, 0, true, true)
				assert(not terminal.mic.recording)
			else:
				assert(not _row().target and not _row().capabilities.send)
			await create_timer(0.6).timeout
		"send-errors":
			_tap(KEY_V, 118)
			await _wait("denied", func() -> bool: return terminal._id.is_empty())
			_tap(KEY_W, 119)
		"blur":
			_key(KEY_SPACE, 0, true, true)
			assert(terminal.mic.recording)
			_tap(KEY_ESCAPE)
			assert(not terminal.mic.recording and terminal._id != "")
			_key(KEY_SPACE, 0, false, false, false)
			_key(KEY_SPACE, 0, true, true)
			assert(terminal.mic.recording)
			var original_id := terminal._id
			print("STEP blurring")
			root.propagate_notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_OUT)
			root.propagate_notification(MainLoop.NOTIFICATION_APPLICATION_FOCUS_OUT)
			_tap(KEY_V, 118)
			assert(controls.walk.seated and session.focused_agent_key == selected and terminal._id == original_id)
			assert(not terminal.mic.recording and terminal.seated_panel.visible)
			print("STEP blurred")
			await _wait("background-output", func() -> bool: return "Output while away" in _text())
			root.propagate_notification(MainLoop.NOTIFICATION_APPLICATION_FOCUS_IN)
			_tap(KEY_X, 120)
			root.propagate_notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_IN)
			assert(controls.walk.seated and terminal.seated_panel.visible and terminal._id == original_id)
			print("STEP returned")
			_tap(KEY_W, 119)
			await _wait("typed", func() -> bool: return "Output while awayw" in _text())
			_tap(KEY_ESCAPE)
			assert(not controls.walk.seated and terminal._id.is_empty())
		"night-shift", "privacy", "interrupt", "speech-drop":
			await _wait("outside", func() -> bool: return "Survey complete" in _text() and _row().attention == "idle" and not loader.binder.needs_you)
			await _photo("focused")
			_tap(KEY_F11)
			assert(terminal.screen.visible)
			await _photo("fullscreen")
			var wheel := InputEventMouseButton.new()
			wheel.button_index = MOUSE_BUTTON_WHEEL_UP
			wheel.pressed = true
			# All 24 rows fit, so the first notch requests history immediately.
			assert(terminal.screen.window == Rect2i(0, 0, 80, 24))
			view.push_input(wheel, true)
			await _wait("history", func() -> bool: return "Survey complete" not in _text())
			_tap(KEY_END, 0, true)
			await _wait("latest", func() -> bool: return "Survey complete" in _text())
			_tap(KEY_F11)
			await _draft()
			await _photo("draft")
			_tap(KEY_ENTER)
			await _wait("speaking", _speaking)
			assert(not terminal.notice.visible, "Do not prompt a second Enter after submission")
			await _photo("reply")
			if scenario == "interrupt":
				_tap(KEY_ESCAPE)
				assert(not controls.caption.visible and controls.walk.seated)
			elif scenario == "speech-drop":
				await _wait("quiet", func() -> bool: return terminal._id == "" and not controls.caption.visible)
			else:
				await _wait("working", func() -> bool: return _row().attention == "working")
				assert(_speaking())
		_: assert(false)
	await create_timer(0.15).timeout
