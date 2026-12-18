extends "res://tests/case.gd"

const Card = preload("res://core/cards/confirm_card.gd")
const SessionState = preload("res://core/session.gd")

class Peer extends "res://core/link/link.gd":
	var frames: Array[Dictionary] = []
	var clip_id := 0
	func clip(id: int, _wav: PackedByteArray) -> void:
		clip_id = id
	func send(frame: Dictionary) -> void:
		frames.append(frame)


func test_explicit_send_only_and_no_retargeting_or_retry() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var session := SessionState.new()
	tree.root.add_child(session)
	var peer := Peer.new()
	session.link = peer
	peer.state = Peer.State.READY
	var row := {"label": "Ada", "machineId": "m", "terminalId": "t", "paneId": "p", "freshness": "live",
		"target": {"binding": "one"}, "capabilities": {"send": true, "dictate": true}}
	session.mirror.apply({"type": "world.snapshot", "rev": 1, "agents": {"a": row}, "machines": {"m": {"name": "Sky"}}})
	var eye := Camera3D.new()
	session.add_child(eye)
	var card := Card.new()
	eye.add_child(card)
	card.setup(session)
	session.focus("a")
	peer.frames.clear()
	var state := {"type": "card.state", "agent_key": "a", "reason": "", "voice": "Voice input isn't set up", "pending": false}
	card.receive(state)
	_test_hint_and_blur(card, session, peer, state)
	card.compose()
	card.editor.text = "First draft"
	card.refresh()
	check(not card.send_button.disabled and card.title.text.contains("Sky"), "typing works without speech")
	row.target = {"binding": "two"}
	session.mirror.changed.emit()
	card.confirm()
	check(card.editor.text == "First draft" and not card.editor.editable and peer.frames.is_empty(), "changed session: copy only")
	card.discard()
	check(card.editor.text.is_empty() and not card.editor.has_undo(), "no retained draft")
	card.compose()
	card.editor.text = "Edited exactly."
	card.refresh()
	card.confirm()
	card.confirm()
	check(peer.frames.size() == 1 and str(peer.frames[0].target_binding) == "two" and str(peer.frames[0].text) == "Edited exactly.", "one targeted confirmation")
	peer.state = Peer.State.RECONNECTING
	card.confirm()
	check(card.notice.text == "Outcome unknown, look at the terminal" and peer.frames.size() == 1, "lost receipt")
	card.discard()
	peer.state = Peer.State.READY
	card.compose()
	card.editor.text = "Unsent draft"
	state = state.merged({"pending": true, "question": "Which star?", "options": ["Sun"], "reason": "Answer in Ovis"}, true)
	card.receive(state)
	check(card.editor.text.contains("Which star?") and card.editor.text.contains("Sun") and not card.editor.editable and card.send_button.disabled, "read-only prompt")
	card.receive(state.merged({"pending": false, "reason": ""}, true))
	check(card.editor.text == "Unsent draft" and card.editor.editable, "a prompt cannot destroy an unsent draft")
	card.discard()
	card.receive(state.merged({"pending": false, "voice": "", "reason": ""}, true))
	card.mic.stream = null
	var key := InputEventKey.new()
	key.keycode = KEY_V
	key.pressed = true
	card.handle(key)
	check(card.mic.recording, "lit while held")
	card.hide()
	check(not card.mic.recording, "the viewport glyph alone cannot authorize recording behind a hidden card")
	card.discard()
	card.handle(key)
	var audio := PackedVector2Array()
	audio.resize(4000)
	card.mic.feed(audio, 16000)
	key.pressed = false
	card.handle(key)
	card.receive({"type": "voice.transcript", "clip_id": peer.clip_id, "delta": "partial"})
	check(peer.clip_id > 0 and card.editor.text == "partial" and card.send_button.disabled, "a delta cannot be sent")
	card.discard()
	card.receive({"type": "voice.transcript", "clip_id": peer.clip_id, "final": "late"})
	check(str(peer.frames[-1].type) == "voice.cancel" and card.editor.text.is_empty(), "discard aborts pending speech")
	card.compose()
	card.editor.text = "Old draft"
	card.receive({"type": "desk.terminal.status", "agent_key": "a", "next_agent_key": "b"})
	card.confirm()
	check(card.editor.text == "Old draft" and card.notice.text == "Session changed. Not sent.", "terminal switch preserves copy only")
	check(str(peer.frames[-1].get("agent_key")) == "b" and str(peer.frames[-1].type) == "focus.set", "new selection needs its own prompt check")
	session.focus("")
	check(not card.visible and card.editor.text.is_empty(), "private on close")
	session.free()


func _test_hint_and_blur(card: Card, session: SessionState, peer: Peer, state: Dictionary) -> void:
	var key := InputEventKey.new()
	key.keycode = KEY_ENTER
	key.pressed = true
	card._process(0.5)
	check(card.visible, "show shortcuts on arrival")
	card._process(3.0)
	card.receive(state)
	session.mirror.changed.emit()
	check(not card.visible, "prompt polls and roster refreshes cannot cover the terminal again")
	card.handle(key)
	card._process(4.0)
	check(card.visible and card.expanded, "Enter still opens a persistent editor")
	card.editor.text = "Private draft"
	session.notification(MainLoop.NOTIFICATION_APPLICATION_FOCUS_OUT)
	check(not card.visible and not card.expanded and card.editor.text.is_empty() and not card.editor.has_undo(), "blur erases the draft")
	session.focus("a")
	card.receive(state.merged({"voice": ""}, true))
	card.mic.stream = null
	card._process(4.0)
	key.keycode = KEY_V
	card.handle(key)
	check(card.mic.recording and card.visible, "V reopens the lit card after the hint expires")
	var frames := PackedVector2Array()
	frames.resize(4000)
	card.mic.feed(frames, 16000)
	session.notification(MainLoop.NOTIFICATION_APPLICATION_FOCUS_OUT)
	session.notification(MainLoop.NOTIFICATION_APPLICATION_FOCUS_IN)
	key.pressed = false
	card.handle(key)
	check(not card.visible and not card.mic.recording and card.mic.samples == 0 and peer.clip_id == 0, "blur drops the take")
	for frame: Dictionary in peer.frames:
		check(str(frame.type) == "focus.set", "no automatic submission on blur or return")
	session.focus("a")
	card.receive(state)
	peer.frames.clear()
