extends "res://tests/acceptance/scenario.gd"

# The driver passes only a one-run digest of the owned selection. Never print
# row values, terminal content, paths or authorization data, even on timeout.
func _owned(row: Dictionary) -> bool:
	if row.get("freshness") != "live" or row.get("agentKind") != "pi" or not row.get("target"):
		return false
	var selected := [row.machineId, row.workspaceId, row.paneId, row.terminalId, row.target.binding]
	return (OS.get_environment("RUN_SALT") + "\n".join(selected)).sha256_text() == OS.get_environment("QA_OWNER")


func _permit(name: String) -> void:
	var path := OS.get_environment("STOP_FILE") + name
	await _wait(name, func() -> bool: return FileAccess.file_exists(path), 80)
	assert(_owned(_row()) and _row().capabilities.send and _row().attention in ["idle", "done"])


func _key(code: Key, unicode := 0, shift := false, ctrl := false, pressed := true) -> void:
	if not _owned(_row()) or not _row().capabilities.send or _row().attention not in ["idle", "done"]:
		quit(1)
		return
	super(code, unicode, shift, ctrl, pressed)


func _exercise() -> void:
	session.comfort.change("speak_replies", false)
	assert(not session.comfort.enabled("speak_replies") and not controls.terminal.mic.stream)
	await _wait("roster", func() -> bool: return session.mirror.agents.values().any(_owned), 30)
	var board := loader.binder.board
	for key: String in session.mirror.agents:
		var candidate: Dictionary = session.mirror.agents[key]
		if _owned(candidate):
			selected = key
			loader.binder.travel(loader.binder.seating.location(key).x)
			break
	assert(_owned(_row()))
	# If the row vanishes during the walk, never focus (or mark seen) the
	# replacement. Keep the normal proximity gate too.
	var near := session.desk_in_range
	session.desk_in_range = func(key: String) -> bool: return key == selected and _owned(_row()) and near.call(key)
	session.link.received.connect(_diagnose)
	await _permit("seat")
	await _seat()
	await _wait("boot", func() -> bool: return "zenith" in _text().to_lower())
	await _wait("outside", func() -> bool: return _owned(_row()) and "orbitcheck" in _text().to_lower() and board._agents[session.desk_agent_key].attention == "working", 40)
	await _wait("reply", func() -> bool: return "starlit" in _text().to_lower() and _row().attention in ["done", "idle"], 60)
	await _permit("type")
	assert(_row().capabilities.dictate and not controls.terminal._id.is_empty() and "WASDv" not in _text())
	await _draft()
	await _permit("enter")
	var lines := _text().split("\n")
	var visible := false
	for i in lines.size() - 1:
		if "WASDv" in lines[i] and OS.get_environment("QA_TEXT") in lines[i + 1]:
			visible = true
	if not visible or controls.terminal._id.is_empty():
		print("STEP draft-refused")
		quit(1)
		return
	print("STEP multiline")
	_tap(KEY_ENTER)
	print("STEP submitted")
	await _wait("working", func() -> bool: return _owned(_row()) and _row().attention == "working", 30)


func _diagnose(frame: Dictionary) -> void:
	if frame.type == "terminal.state" and not frame.ready and frame.message:
		if frame.message in ["Terminal input unavailable", "Terminal is read-only", "Session changed", "Key not delivered", "Input delivery unknown"]:
			print("REFUSED ", frame.message)
	elif frame.type == "voice.end" and frame.error:
		print("REFUSED voice insertion")
