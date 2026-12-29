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


func _tap(code: Key, unicode := 0, shift := false, ctrl := false) -> void:
	_key(code, unicode, shift, ctrl)
	_key(code, 0, false, false, false)


func _text() -> String:
	var result := ""
	for line in session.terminal_view._lines:
		for cell: Dictionary in line.cells:
			# The renderer folds default spaces into empty, one-column cells.
			result += " " if cell.width == 1 and cell.text == "" else str(cell.text)
		result += "\n"
	return result


var selected := "conv:local:p1"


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
	await _wait("seated", func() -> bool: return controls.walk.seated, 30)
	await _wait("grant", func() -> bool: return controls.terminal._id != "")
	# The input grant and first screen paint arrive on separate paths.
	assert(session.focused_agent_key == selected and selected == session.desk_agent_key)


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


func _exercise() -> void:
	var scenario := args[0]
	var terminal := controls.terminal
	var board := loader.binder.board
	assert(board.visible and not board._keys.is_empty())
	if scenario == "observer":
		assert(controls.walk.go(controls._people[selected].approach))
		while controls.walk.moving:
			await physics_frame
		session.focus(selected)
		await _wait("paint", func() -> bool: return "Observatory ready" in _text())
		assert(terminal._id == "")
		return
	await _photo("arrival")
	await _seat()
	await _wait("paint", func() -> bool: return "Observatory ready" in _text())
	match scenario:
		"night-shift", "privacy", "interrupt":
			await _photo("focused")
			_tap(KEY_F11)
			assert(terminal.screen.visible)
			await _photo("fullscreen")
			_tap(KEY_F11)
			await _draft()
			await _photo("draft")
			_tap(KEY_ENTER)
			await _wait("reply", func() -> bool: return "Reply received" in _text())
			assert(controls.gaze_voice.speaker.queue.is_empty())
			assert(not terminal.notice.visible, "Do not prompt a second Enter after submission")
			await _photo("reply")
			if scenario == "interrupt":
				_tap(KEY_Q, 0, true, true)
				assert(not controls.walk.seated and terminal._id.is_empty())
			else:
				await _wait("working", func() -> bool: return _row().attention == "working")
				assert(controls.walk.seated and not terminal._id.is_empty())
		_: assert(false)
	await create_timer(0.15).timeout
